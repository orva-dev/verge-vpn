"""Verge Provisioning API v1. One durable queue and pool per controller."""
import asyncio
import base64
import json
import logging
import os
import secrets
import ssl
import time
from contextlib import asynccontextmanager
from datetime import datetime, timezone
from typing import Literal
from urllib.parse import quote
from uuid import uuid4

import httpx
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey
from fastapi import APIRouter, Depends, FastAPI, Header, HTTPException
from fastapi.responses import PlainTextResponse
from pydantic import BaseModel, Field
from ipaddress import IPv4Address
from sqlalchemy import text
from sqlalchemy.ext.asyncio import create_async_engine

from . import providers

Region = Literal["nl", "de", "us"]
COUNTRY = {"nl": ("Нидерланды", "Netherlands"), "de": ("Германия", "Germany"), "us": ("США", "USA")}
HEX = "^[a-f0-9]{64}$"
HOST = "^[a-zA-Z0-9.-]{1,200}$"
log = logging.getLogger("verge.provisioning")


class Order(BaseModel):
    telegram_id: int = Field(gt=0)
    plan: Literal["trial", "standard", "pro_personal"]
    duration_days: int = Field(gt=0, le=3650)
    device_limit: int = Field(ge=1, le=32)
    location: Literal["auto", "nl", "de", "us"]
    idempotency_key: str = Field(min_length=1, max_length=256)


class Registration(BaseModel):
    node_id: str = Field(pattern="^[a-z0-9-]{1,64}$")
    region: Region
    server_ip: IPv4Address
    srv_pub: str = Field(pattern=HEX)
    psk: str = Field(pattern=HEX)
    reality_pub: str = Field(pattern="^[a-zA-Z0-9_-]{43}$")
    reality_sid: str = Field(pattern="^[a-f0-9]{16}$")
    agent_token: str = Field(min_length=32, max_length=128)
    agent_ca: str
    verge_sni: str = Field(pattern=HOST)
    reality_sni: str = Field(pattern=HOST)


def check(header, token):
    if not token or len(token) < 32 or not secrets.compare_digest(header.encode(), ("Bearer "+token).encode()):
        raise HTTPException(401)


def auth(authorization: str = Header("")):
    check(authorization, os.environ["PROVISIONING_API_TOKEN"])


def now():
    return int(time.time())


def cloud():
    return os.getenv("CLOUD_PROVIDER", "manual")


def limit():
    return int(os.getenv("MAX_USERS_PER_NODE", "25"))


@asynccontextmanager
async def transaction(write=True):
    # Serialize allocations across processes, including empty-pool reservations.
    async with app.state.engine.begin() as conn:
        sqlite = conn.dialect.name == "sqlite"
        if write and sqlite:
            await conn.exec_driver_sql("BEGIN IMMEDIATE")
        suffix = " FOR UPDATE" if write and not sqlite else ""
        data = json.loads(await conn.scalar(text("SELECT body FROM pool WHERE id=1"+suffix)))
        yield data
        if write:
            await conn.execute(text("UPDATE pool SET body=:body WHERE id=1"), {"body": json.dumps(data)})


@asynccontextmanager
async def lifespan(application):
    if len(os.environ["PROVISIONING_API_TOKEN"]) < 32 or not os.environ["SUB_DOMAIN"]:
        raise RuntimeError("Configure a strong provisioning token and SUB_DOMAIN")
    if not 1 <= limit() <= 30:
        raise RuntimeError("Invalid node capacity")
    if os.getenv("DEFAULT_REGION", "nl") not in COUNTRY:
        raise RuntimeError("Invalid default region")
    providers.provider(cloud())
    engine = application.state.engine = create_async_engine(os.getenv(
        "POOL_DATABASE_URL", "sqlite+aiosqlite:////etc/kestrel/pool.db"))
    async with engine.begin() as c:
        await c.execute(text("CREATE TABLE IF NOT EXISTS pool(id INTEGER PRIMARY KEY, body TEXT NOT NULL)"))
        await c.execute(text("INSERT INTO pool VALUES(1,:b) ON CONFLICT(id) DO NOTHING"),
                        {"b": json.dumps(dict(nodes={}, subs={}, orders={}, cleanup=[]))})
    task = asyncio.create_task(maintenance())
    try:
        yield
    finally:
        task.cancel()
        await asyncio.gather(task, return_exceptions=True)
        await engine.dispose()


app = FastAPI(title="Verge Provisioning API v1", lifespan=lifespan, docs_url=None, openapi_url=None)
api = APIRouter(prefix="/v1", dependencies=[Depends(auth)])


async def agent(node, method, path, body=None):
    cfg = node["config"]
    try:
        context = ssl.create_default_context(cadata=cfg["agent_ca"])
        host = os.getenv("LOCAL_AGENT_HOST") if node.get("local") else cfg["server_ip"]
        async with httpx.AsyncClient(verify=context, timeout=10, trust_env=False) as client:
            res = await client.request(method, f"https://{host}:9443"+path,
                                       headers={"Authorization": "Bearer "+cfg["agent_token"]},
                                       json=body)
            res.raise_for_status()
            return res.json()
    except (httpx.HTTPError, ValueError, ssl.SSLError):
        raise HTTPException(503, "Node unavailable") from None


def generate(s):
    key = X25519PrivateKey.generate()
    s.update(private=key.private_bytes_raw().hex(), public=key.public_key().public_bytes_raw().hex(),
             uuid=str(uuid4()), token=secrets.token_urlsafe(32))


def live(s):
    return not s.get("revoked") and s["exp"] > now()


def count(db, nid):
    return sum(1 for s in db["subs"].values() if live(s) and s["node"] == nid)


def reserve(db, region, owner=None):
    if cloud() == "manual":
        raise HTTPException(503, "Register a node or enable cloud provisioning")
    if cloud() == "hetzner" and not os.getenv("HC_LOCATION_"+region.upper()):
        raise HTTPException(503, "Hetzner location not configured")
    if cloud() == "timeweb" and not os.getenv("TW_PRESET_"+region.upper()):
        raise HTTPException(503, "Timeweb preset not configured")
    nid = "verge-"+region+"-"+secrets.token_hex(6)
    db["nodes"][nid] = dict(region=region, owner=owner, provider=cloud(), state="queued",
                            ticket=secrets.token_urlsafe(32), created=now())
    return nid


def allocate(db, order, uid):
    pro = order.plan == "pro_personal"
    region = order.location
    if region == "auto":
        region = os.getenv("DEFAULT_REGION", "nl")
    if pro:
        for nid, node in db["nodes"].items():
            if node["owner"] == uid and node["state"] not in ("failed", "deleting"):
                node.pop("remove_at", None)
                return nid
        return reserve(db, region, uid)
    candidates = [(count(db, nid), nid) for nid, n in db["nodes"].items()
                  if not n["owner"] and n["state"] in ("ready", "queued", "ordering", "booting")
                  and (order.location == "auto" or region == n["region"]) and count(db, nid) < limit()]
    if candidates:
        return min(candidates, key=lambda pair: (db["nodes"][pair[1]]["state"] != "ready", pair))[1]
    if not autoscale():
        raise HTTPException(503, "No free slots")
    return reserve(db, region)


def autoscale():
    return cloud() != "manual" and os.getenv("AUTO_SCALE_ENABLED", "").lower() == "true"


def scale(db, region):
    pool = [nid for nid, n in db["nodes"].items() if n["region"] == region and not n["owner"]]
    if not autoscale() or any(db["nodes"][nid]["state"] != "ready" for nid in pool):
        return
    if pool and sum(count(db, nid) for nid in pool) * 100 >= len(pool)*limit()*85:
        try:
            reserve(db, region)
        except HTTPException:
            log.error("No scaling provider configured for %s", region)


def subscription(db, uid):
    if uid not in db["subs"]:
        raise HTTPException(404)
    return db["subs"][uid]


def result(db, s):
    country, english = COUNTRY[s["region"]]
    status = ("revoked" if s.get("revoked") else "expired" if not live(s) else
              "active" if s["installed"] else "provisioning")
    out = dict(subscription_id=s["id"], status=status, device_limit=s["limit"], devices_used=0,
               expires_at=datetime.fromtimestamp(s["exp"], timezone.utc).isoformat(),
               node_id=s["node"], node_location_ru=country, verge_uri="", vless_uri="", vless_sub_url="")
    if status == "active":
        c = db["nodes"][s["node"]]["config"]
        payload = dict(psk=c["psk"], srv_pub=c["srv_pub"], cli_priv=s["private"],
                       server_ip=c["server_ip"], server_port=443, sni=c["verge_sni"],
                       country_ru=country, country_en=english, city_ru="", city_en="")
        encoded = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode()
        out.update(verge_uri="verge://"+base64.urlsafe_b64encode(encoded).decode().rstrip("="),
                   vless_sub_url=f"https://{os.environ['SUB_DOMAIN']}/s/{s['token']}",
                   vless_uri=f"vless://{s['uuid']}@{c['server_ip']}:443?encryption=none"
                             f"&flow=xtls-rprx-vision&security=reality&sni={c['reality_sni']}"
                             f"&fp=chrome&pbk={c['reality_pub']}&sid={c['reality_sid']}&type=tcp"
                             f"#{quote('Verge - '+country)}")
    return out


async def install(db, uid, s):
    node = db["nodes"][s["node"]]
    if node["state"] != "ready":
        return
    await agent(node, "POST", "/users", dict(user_id=int(uid), cli_pub=s["public"], uuid=s["uuid"],
                expires_unix=s["exp"], max_conns=s["limit"]*16))
    s["installed"] = True


def retire(db, uid, s, when):
    node = db["nodes"].get(s["node"])
    if node and node["owner"] and "remove_at" not in node:
        node["remove_at"] = when + int(os.getenv("PRO_GRACE_HOURS", "24"))*3600
    if s["installed"]:
        db["cleanup"].append([s["node"], uid])
        s["installed"] = False


@api.post("/subscriptions")
async def upsert(order: Order):
    uid = str(order.telegram_id)
    async with transaction() as db:
        old = db["orders"].get(order.idempotency_key)
        if old:
            if old != order.model_dump():
                raise HTTPException(409, "Idempotency key reused")
            return result(db, subscription(db, uid))
        s = db["subs"].get(uid)
        exp = (s["exp"] if s and live(s) else now()) + 86400*order.duration_days
        pro = order.plan == "pro_personal"
        if not s or not live(s) or s["pro"] != pro:
            if s:
                retire(db, uid, s, now())
            nid = allocate(db, order, uid)
            s = db["subs"][uid] = dict(id=str(uuid4()), node=nid, pro=pro, installed=False,
                                        region=db["nodes"][nid]["region"])
            generate(s)
        s.update(exp=exp, limit=order.device_limit)
        await install(db, uid, s)
        db["orders"][order.idempotency_key] = order.model_dump()
        if not pro:
            scale(db, s["region"])
        return result(db, s)


@api.get("/subscriptions/{telegram_id}")
async def get(telegram_id: int):
    async with transaction(False) as db:
        return result(db, subscription(db, str(telegram_id)))


@api.post("/subscriptions/{telegram_id}/rotate")
async def rotate(telegram_id: int):
    uid = str(telegram_id)
    async with transaction() as db:
        s = subscription(db, uid)
        if not live(s) or not s["installed"]:
            raise HTTPException(409)
        generate(s)
        await install(db, uid, s)
        return result(db, s)


@api.post("/subscriptions/{telegram_id}/revoke")
async def revoke(telegram_id: int):
    uid = str(telegram_id)
    async with transaction() as db:
        s = subscription(db, uid)
        if s["installed"]:
            await agent(db["nodes"][s["node"]], "DELETE", "/users/"+uid)
            s["installed"] = False
        s["revoked"] = True
        retire(db, uid, s, now())
        return result(db, s)


@app.get("/s/{sub_token}")
async def profile(sub_token: str):
    async with transaction(False) as db:
        for s in db["subs"].values():
            if secrets.compare_digest(sub_token.encode(), s["token"].encode()) and live(s) and s["installed"]:
                uri = result(db, s)["vless_uri"]
                return PlainTextResponse(base64.b64encode(uri.encode()), headers={
                    "Profile-Title": "base64:VmVyZ2UgVlBO", "Profile-Update-Interval": "12",
                    "Subscription-Userinfo": f"upload=0; download=0; total=0; expire={s['exp']}",
                    "Content-Disposition": 'attachment; filename="verge.txt"', "Cache-Control": "no-store"})
    raise HTTPException(403, "Подписка недоступна")


@api.get("/nodes/health")
async def health():
    async with transaction(False) as db:
        nodes = db["nodes"]

    async def probe(nid, node):
        row = dict(node_id=nid, location_ru=COUNTRY[node["region"]][0],
                   plan="pro_personal" if node["owner"] else "standard", status=node["state"],
                   max_users=1 if node["owner"] else limit(), active_users=count(db, nid))
        if node["state"] == "ready":
            try:
                info = await agent(node, "GET", "/health")
                row["status"] = "online" if all(info["services"].values()) else "offline"
                row["active_users"] = info["active_users"]
            except HTTPException:
                row["status"] = "offline"
        return row
    return await asyncio.gather(*(probe(k, v) for k, v in nodes.items()))


@app.post("/internal/nodes/register")
async def register(cfg: Registration, authorization: str = Header("")):
    async with transaction() as db:
        n = db["nodes"].get(cfg.node_id)
        if n:
            check(authorization, n.get("ticket"))
            if n["region"] != cfg.region or n["state"] not in ("ordering", "booting"):
                raise HTTPException(409)
        else:
            check(authorization, os.getenv("REGISTER_TOKEN"))
            n = db["nodes"][cfg.node_id] = dict(region=cfg.region, owner=None, provider="manual",
                                                local=cfg.node_id == os.getenv("LOCAL_AGENT_NODE"))
        n.update(config=cfg.model_dump(mode="json"), state="ready")
        n.pop("ticket", None)
        for uid, s in db["subs"].items():
            if s["node"] == cfg.node_id and live(s):
                await install(db, uid, s)
        if not n["owner"]:
            scale(db, cfg.region)
        return {"node_id": cfg.node_id}


app.include_router(api)


async def tick():
    jobs = []
    async with transaction() as db:
        for uid, s in db["subs"].items():
            if not live(s):
                retire(db, uid, s, s["exp"])
        for nid, uid in db["cleanup"][:]:
            current = db["subs"][uid]
            if current["node"] != nid or not live(current):
                try:
                    await agent(db["nodes"][nid], "DELETE", "/users/"+uid)
                except HTTPException:
                    continue
            db["cleanup"].remove([nid, uid])
        for nid, n in list(db["nodes"].items()):
            if n.get("remove_at", now()+1) <= now():
                if n.get("server_id"):
                    n["state"] = "deleting"
                    jobs.append((nid, n.copy()))
                elif n["state"] == "queued":
                    del db["nodes"][nid]
            elif n["state"] == "queued":
                n["state"] = "ordering"
                jobs.append((nid, n.copy()))

    # Never repeat a charge after an ambiguous HTTP timeout. Failed orders
    # require provider-side reconciliation before an operator requeues them.
    for nid, n in jobs:
        cloud_api = providers.provider(n["provider"])
        deleting = n["state"] == "deleting"
        try:
            if deleting:
                await cloud_api.delete_server(n["server_id"])
            else:
                server_id = await cloud_api.create_server(nid, n["region"], providers.bootstrap(nid, n))
        except Exception as exc:
            log.error("Cloud operation %s failed (%s)", nid, type(exc).__name__)
            if not deleting:
                async with transaction() as db:
                    db["nodes"][nid]["state"] = "failed"
            continue
        async with transaction() as db:
            node = db["nodes"].get(nid)
            if deleting:
                db["nodes"].pop(nid, None)
                db["cleanup"] = [item for item in db["cleanup"] if item[0] != nid]
            elif node:
                node["server_id"] = server_id
                if node["state"] == "ordering":
                    node["state"] = "booting"


async def maintenance():
    while True:
        await asyncio.sleep(5)
        try:
            await tick()
        except Exception as exc:
            log.error("Pool maintenance failed (%s)", type(exc).__name__)
