"""Single-worker node agent. The durable user list is the recovery source."""
import json
import os
import secrets
import subprocess
import tempfile
import threading
import time
from contextlib import asynccontextmanager
from pathlib import Path
from uuid import UUID

from fastapi import Depends, FastAPI, Header, HTTPException
from pydantic import BaseModel, Field

ROOT = Path(os.getenv("KESTREL_DIR", "/etc/kestrel"))
lock = threading.Lock()


class User(BaseModel):
    user_id: int = Field(gt=0)
    cli_pub: str = Field(pattern="^[a-f0-9]{64}$")
    uuid: UUID
    expires_unix: int = Field(ge=0)
    max_conns: int = Field(ge=1, le=512)


def auth(authorization: str = Header("")):
    token = os.environ.get("AGENT_TOKEN", "")
    if not token or not secrets.compare_digest(authorization.encode(), ("Bearer " + token).encode()):
        raise HTTPException(401)


def atomic(path, content):
    with tempfile.NamedTemporaryFile(dir=ROOT, delete=False) as tmp:
        tmp.write(content.encode())
        tmp.flush()
        os.fsync(tmp.fileno())
    os.replace(tmp.name, path)


def read():
    path = ROOT / "users.json"
    return json.loads(path.read_text()) if path.exists() else {}


def apply(users):
    cfg = json.loads((ROOT / "xray-base.json").read_text())
    clients = list(cfg["inbounds"][0]["settings"].get("clients", []))
    lines = (ROOT / "reserved.conf").read_text().splitlines(keepends=True) if (ROOT / "reserved.conf").exists() else []
    for uid, u in users.items():
        lines.append(f"{uid} {u['cli_pub']} {u['expires_unix']} {u['max_conns']}\n")
        clients.append(dict(id=u["uuid"], flow="xtls-rprx-vision", email=uid+"@verge.local"))
    cfg["inbounds"][0]["settings"]["clients"] = clients
    atomic(ROOT / "xray.json", json.dumps(cfg))
    atomic(ROOT / "clients.conf", "".join(lines))
    subprocess.run(["systemctl", "restart", "xray"], check=True, timeout=10)
    subprocess.run(["systemctl", "kill", "--kill-who=main", "--signal=HUP", "kestrel-proxy"],
                   check=True, timeout=5)


def update(user=None, delete=None, force=False):
    with lock:
        old = read()
        users = {k: v for k, v in old.items()
                 if k != str(delete) and (not v["expires_unix"] or v["expires_unix"] > time.time())}
        if user:
            if user.expires_unix and user.expires_unix <= time.time():
                raise HTTPException(422, "Expired")
            users[str(user.user_id)] = user.model_dump(mode="json")
            for field in ("cli_pub", "uuid"):
                if len({v[field] for v in users.values()}) < len(users):
                    raise HTTPException(409)
        if force or old != users:
            try:
                apply(users)
                atomic(ROOT / "users.json", json.dumps(users))
            except (OSError, subprocess.SubprocessError):
                apply(old)
                raise HTTPException(503, "Node reload failed")
        return {"active_users": len(users)}


@asynccontextmanager
async def lifespan(app):
    update(force=True)
    stop = threading.Event()

    def expire():
        while not stop.wait(15):
            try:
                update()
            except Exception:
                import logging
                logging.exception("Expiration failed")

    worker = threading.Thread(target=expire, daemon=True)
    worker.start()
    yield
    stop.set()
    worker.join()


app = FastAPI(dependencies=[Depends(auth)], lifespan=lifespan, docs_url=None, openapi_url=None)


@app.post("/users")
def put(user: User):
    return update(user)


@app.delete("/users/{user_id}")
def remove(user_id: int):
    return update(delete=user_id)


@app.get("/health")
def health():
    ram = {s.split(":")[0]: int(s.split()[1]) for s in Path("/proc/meminfo").read_text().splitlines()}
    return dict(active_users=len(read()), cpu_load_1m=os.getloadavg()[0],
                ram_used_kib=ram["MemTotal"]-ram["MemAvailable"],
                uptime=int(float(Path("/proc/uptime").read_text().split()[0])),
                services={name: subprocess.call(["systemctl", "is-active", "--quiet", name]) == 0
                          for name in ["kestrel-proxy", "xray"]})
