import base64
import importlib.util
import json
import subprocess
from pathlib import Path
from uuid import uuid4

import pytest
from fastapi.testclient import TestClient
from infra.orchestrator import app as api

spec = importlib.util.spec_from_file_location("agent", Path(__file__).parents[1]/"infra/node/node-agent/agent.py")
agent = importlib.util.module_from_spec(spec)
spec.loader.exec_module(agent)
TOKEN = "test"*10
AUTH = {"Authorization": "Bearer "+TOKEN}
NODE = dict(node_id="local", region="nl", server_ip="192.0.2.1", srv_pub="1"*64, psk="2"*64,
            reality_pub="a"*43, reality_sid="a"*16, agent_token=TOKEN, agent_ca="test",
            verge_sni="edge.example.org", reality_sni="target.example.org")
ORDER = dict(telegram_id=1, plan="trial", duration_days=1, device_limit=2, location="auto",
             idempotency_key="one")
BASE = "/v1/subscriptions"


@pytest.fixture
def client(monkeypatch, tmp_path):
    for k, v in dict(PROVISIONING_API_TOKEN=TOKEN, REGISTER_TOKEN=TOKEN, SUB_DOMAIN="test.invalid",
                     POOL_DATABASE_URL=f"sqlite+aiosqlite:///{tmp_path}/db", CLOUD_PROVIDER="manual",
                     AUTO_SCALE_ENABLED="false", MAX_USERS_PER_NODE="25", PRO_GRACE_HOURS="24").items():
        monkeypatch.setenv(k, v)
    calls = []

    async def fake(node, method, path, body=None):
        calls.append((method, path, body))
        return {"services": {"xray": True}, "active_users": 1}

    monkeypatch.setattr(api, "agent", fake)
    with TestClient(api.app) as c:
        c.calls = calls
        assert c.get(BASE+"/1").status_code == 401
        c.headers.update(AUTH)
        assert c.post("/internal/nodes/register", json=NODE).is_success
        yield c


def test_lifecycle(client, monkeypatch):
    from bot.provisioning import ProvisionedSubscription
    def create(**params):
        r = client.post(BASE, json={**ORDER, **params})
        r.raise_for_status()
        return r.json()
    first = create()
    assert first == create() and len(client.calls) == 1
    assert client.post(BASE, json=dict(ORDER, telegram_id=2)).status_code == 409
    cfg = json.loads(base64.urlsafe_b64decode(first["verge_uri"][8:]+"==="))
    assert cfg["srv_pub"] == NODE["srv_pub"] and len(cfg["cli_priv"]) == 64
    second = create(plan="standard", idempotency_key="two")
    assert second["verge_uri"] == first["verge_uri"]
    parse = ProvisionedSubscription.from_dict
    assert (parse(second).expires_at-parse(first).expires_at).days == 1
    assert client.get(BASE+"/1").json() == second
    assert client.get("/v1/nodes/health").json()[0]["status"] == "online"
    profile = client.get(first["vless_sub_url"])
    assert base64.b64decode(profile.content).decode() == first["vless_uri"]
    assert profile.headers["Profile-Title"] == "base64:VmVyZ2UgVlBO"
    assert profile.headers["Profile-Update-Interval"] == "12"
    assert "expire=" in profile.headers["Subscription-Userinfo"]
    assert "verge.txt" in profile.headers["Content-Disposition"]
    rotated = client.post(BASE+"/1/rotate").json()
    assert all(rotated[k] != second[k] for k in ["verge_uri", "vless_sub_url", "vless_uri"])
    assert client.get(second["vless_sub_url"]).status_code == 403
    assert client.post(BASE+"/1/revoke").json()["status"] == "revoked"
    assert client.calls[-1][:2] == ("DELETE", "/users/1")
    assert client.get(rotated["vless_sub_url"]).status_code == 403
    third = create(idempotency_key="new")
    monkeypatch.setattr(api, "now", lambda: int(parse(third).expires_at.timestamp()))
    assert client.get(third["vless_sub_url"]).status_code == 403


def test_cloud(client, monkeypatch):
    monkeypatch.setenv("CLOUD_PROVIDER", "hetzner")
    monkeypatch.setenv("HC_LOCATION_NL", "test")
    monkeypatch.setenv("AUTO_SCALE_ENABLED", "true")
    created, deleted = {}, []

    class Cloud:
        async def create_server(self, name, region, cloud_init):
            assert name not in created
            created[name] = cloud_init
            return name

        async def delete_server(self, sid):
            deleted.append(sid)

    monkeypatch.setattr(api.providers, "provider", lambda name: Cloud())
    monkeypatch.setattr(api.providers, "bootstrap", lambda nid, n: n["ticket"])
    for i in range(1, 23):
        assert client.post(BASE, json=dict(ORDER, telegram_id=i, idempotency_key=str(i))).is_success
        assert len(client.get("/v1/nodes/health").json()) == (1 if i < 22 else 2)
    order = dict(ORDER, telegram_id=90, plan="pro_personal", idempotency_key="pro")
    pending = client.post(BASE, json=order).json()
    assert pending["status"] == "provisioning"
    nid = pending["node_id"]
    client.portal.call(api.tick)
    client.portal.call(api.tick)
    assert len(created) == 2
    body = dict(NODE, node_id=nid)
    assert client.post("/internal/nodes/register", json=body).status_code == 401
    assert client.post("/internal/nodes/register", json=body,
                       headers={"Authorization": "Bearer "+created[nid]}).is_success
    assert client.get(BASE+"/90").json()["status"] == "active"
    assert client.post(BASE, json=dict(order, idempotency_key="renew")).json()["node_id"] == nid
    assert client.post(BASE+"/90/revoke").is_success
    client.portal.call(api.tick)
    assert not deleted
    future = api.now()+86401
    monkeypatch.setattr(api, "now", lambda: future)
    client.portal.call(api.tick)
    assert deleted == [nid]


def test_node_agent(monkeypatch, tmp_path):
    monkeypatch.setenv("AGENT_TOKEN", TOKEN)
    monkeypatch.setattr(agent, "ROOT", tmp_path)
    (tmp_path/"xray-base.json").write_text('{"inbounds":[{"settings":{}}]}')
    calls = []
    monkeypatch.setattr(subprocess, "run", lambda args, **kw: calls.append(args))
    user = dict(user_id=5, cli_pub="a"*64, uuid=str(uuid4()), expires_unix=0, max_conns=32)
    with TestClient(agent.app) as c:
        assert c.post("/users", json=user).status_code == 401
        c.headers.update(AUTH)
        assert c.post("/users", json=user).is_success
        conf = tmp_path/"clients.conf"
        assert conf.read_text() == "5 "+"a"*64+" 0 32\n"
        assert conf.stat().st_mode & 0o777 == 0o600
        assert "--signal=HUP" in calls[-1]
        assert user["uuid"] in (tmp_path/"xray.json").read_text()
        assert c.post("/users", json=dict(user, user_id=6)).status_code == 409
        assert c.delete("/users/5").is_success
        assert not conf.read_text() and not agent.read()


def test_concurrent_retries(client):
    from concurrent.futures import ThreadPoolExecutor
    with ThreadPoolExecutor(max_workers=4) as pool:
        replies = list(pool.map(lambda _: client.post(BASE, json=ORDER), range(4)))
    assert all(r.status_code == 200 and r.json() == replies[0].json() for r in replies)
    assert len(client.calls) == 1


@pytest.mark.parametrize("name", ["hetzner", "timeweb"])
async def test_provider_payload(monkeypatch, name):
    provider = api.providers.provider(name)
    calls = []
    for key in ("HC_LOCATION_DE", "HC_TYPE", "TW_OS_ID", "TW_PRESET_DE"):
        monkeypatch.setenv(key, "42")

    async def request(method, path="", **kwargs):
        calls.append((method, path, kwargs))
        return {"id": 17}

    monkeypatch.setattr(provider, "request", request)
    assert await provider.create_server("test", "de", "#cloud-config") == "17"
    payload = calls[0][2]["json"]
    assert payload["cloud_init" if name == "timeweb" else "user_data"] == "#cloud-config"
    assert await provider.get_server("17") == {"id": 17}
    await provider.delete_server("17")
    assert calls[2][:2] == ("DELETE", "/17")
