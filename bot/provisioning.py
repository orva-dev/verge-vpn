from __future__ import annotations

import hashlib
import secrets
import time
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional

import httpx

from bot.catalog import LOCATION_LABEL_BY_CODE


@dataclass
class ProvisionedSubscription:
    subscription_id: str
    status: str  # "active" | "provisioning"
    expires_at: datetime
    device_limit: int
    devices_used: int
    node_id: str
    node_location_ru: str
    verge_uri: str
    vless_sub_url: str
    vless_uri: str

    @classmethod
    def from_dict(cls, data: Dict[str, Any]) -> "ProvisionedSubscription":
        raw_exp = data["expires_at"]
        if isinstance(raw_exp, str):
            raw_exp = raw_exp.replace("Z", "+00:00")
            expires_at = datetime.fromisoformat(raw_exp)
        else:
            expires_at = raw_exp
        if expires_at.tzinfo is None:
            expires_at = expires_at.replace(tzinfo=timezone.utc)
        return cls(
            subscription_id=str(data["subscription_id"]),
            status=str(data["status"]),
            expires_at=expires_at,
            device_limit=int(data["device_limit"]),
            devices_used=int(data.get("devices_used", 0)),
            node_id=str(data.get("node_id", "auto")),
            node_location_ru=str(data.get("node_location_ru", "Авто")),
            verge_uri=str(data.get("verge_uri", "")),
            vless_sub_url=str(data.get("vless_sub_url", "")),
            vless_uri=str(data.get("vless_uri", "")),
        )


def _utc_now() -> datetime:
    return datetime.now(timezone.utc)


def _make_mock_keys(telegram_id: int, location: str, seed: str) -> Dict[str, str]:
    digest = hashlib.sha256(f"{telegram_id}:{location}:{seed}".encode("utf-8")).hexdigest()
    token = digest[:32]
    node_host = {
        "nl": "nl-01.verge-edge.net",
        "de": "de-01.verge-edge.net",
        "us": "us-01.verge-edge.net",
        "auto": "nl-01.verge-edge.net",
    }.get(location, "nl-01.verge-edge.net")
    short_id = digest[32:40]
    uuid_str = f"{digest[:8]}-{digest[8:12]}-4{digest[13:16]}-a{digest[17:20]}-{digest[20:32]}"
    verge_uri = f"verge://import?node={node_host}&proto=sable1&key={token}&loc={location}"
    vless_sub_url = f"https://sub.verge-edge.net/v1/{token}"
    vless_uri = (
        f"vless://{uuid_str}@{node_host}:443?encryption=none&security=reality"
        f"&sni=cdn.cloudflare.com&fp=chrome&sid={short_id}&type=tcp#Verge-{location.upper()}"
    )
    return {
        "verge_uri": verge_uri,
        "vless_sub_url": vless_sub_url,
        "vless_uri": vless_uri,
        "node_host": node_host,
    }


class ProvisioningClient:
    def __init__(
        self,
        base_url: str,
        token: str,
        mock_mode: bool = True,
        timeout: float = 15.0,
    ) -> None:
        self.base_url = base_url.rstrip("/")
        self.token = token
        self.mock_mode = mock_mode
        self.timeout = timeout
        # In-memory store for mock mode so lifecycle (provisioning -> active, rotate, revoke) works
        self._mock_store: Dict[int, Dict[str, Any]] = {}
        self._mock_idempotency: Dict[str, Dict[str, Any]] = {}
        self._mock_ready_at: Dict[int, float] = {}

    def _headers(self) -> Dict[str, str]:
        return {
            "Authorization": f"Bearer {self.token}",
            "Content-Type": "application/json",
        }

    async def upsert_subscription(
        self,
        telegram_id: int,
        plan: str,
        duration_days: int,
        device_limit: int,
        location: str,
        idempotency_key: str,
    ) -> ProvisionedSubscription:
        if self.mock_mode:
            if idempotency_key in self._mock_idempotency:
                return ProvisionedSubscription.from_dict(self._mock_idempotency[idempotency_key])

            existing = self._mock_store.get(telegram_id)
            now = _utc_now()
            base_exp = now
            if existing and existing.get("status") in ("active", "provisioning"):
                prev_exp = datetime.fromisoformat(existing["expires_at"])
                if prev_exp > now:
                    base_exp = prev_exp

            expires_at = base_exp + timedelta(days=duration_days)
            resolved_loc = location if location in ("nl", "de", "us", "auto") else "auto"
            node_id = (
                f"pro-{resolved_loc}-{telegram_id % 1000}"
                if plan == "pro_personal"
                else f"pool-{resolved_loc}-01"
            )
            keys = _make_mock_keys(telegram_id, resolved_loc, secrets.token_hex(4))
            # Pro personal simulates short provisioning window (3 sec locally so UI can show state & complete)
            status = "provisioning" if plan == "pro_personal" else "active"
            if plan == "pro_personal":
                self._mock_ready_at[telegram_id] = time.monotonic() + 3.0

            payload = {
                "subscription_id": existing["subscription_id"] if existing else f"sub_{telegram_id}_{secrets.token_hex(3)}",
                "status": status,
                "expires_at": expires_at.isoformat(),
                "device_limit": max(device_limit, int(existing["device_limit"]) if existing else device_limit),
                "devices_used": int(existing.get("devices_used", 0)) if existing else 0,
                "node_id": node_id,
                "node_location_ru": LOCATION_LABEL_BY_CODE.get(resolved_loc, "Авто"),
                "verge_uri": keys["verge_uri"],
                "vless_sub_url": keys["vless_sub_url"],
                "vless_uri": keys["vless_uri"],
            }
            self._mock_store[telegram_id] = payload
            self._mock_idempotency[idempotency_key] = payload
            return ProvisionedSubscription.from_dict(payload)

        body = {
            "telegram_id": telegram_id,
            "plan": plan,
            "duration_days": duration_days,
            "device_limit": device_limit,
            "location": location,
            "idempotency_key": idempotency_key,
        }
        async with httpx.AsyncClient(timeout=self.timeout) as client:
            resp = await client.post(
                f"{self.base_url}/v1/subscriptions",
                json=body,
                headers=self._headers(),
            )
            resp.raise_for_status()
            return ProvisionedSubscription.from_dict(resp.json())

    async def get_subscription(self, telegram_id: int) -> Optional[ProvisionedSubscription]:
        if self.mock_mode:
            data = self._mock_store.get(telegram_id)
            if not data:
                return None
            if data.get("status") == "provisioning":
                ready_at = self._mock_ready_at.get(telegram_id, 0.0)
                if time.monotonic() >= ready_at:
                    data["status"] = "active"
            return ProvisionedSubscription.from_dict(data)

        async with httpx.AsyncClient(timeout=self.timeout) as client:
            resp = await client.get(
                f"{self.base_url}/v1/subscriptions/{telegram_id}",
                headers=self._headers(),
            )
            if resp.status_code == 404:
                return None
            resp.raise_for_status()
            return ProvisionedSubscription.from_dict(resp.json())

    async def rotate_subscription(self, telegram_id: int) -> ProvisionedSubscription:
        if self.mock_mode:
            data = self._mock_store.get(telegram_id)
            if not data:
                raise LookupError("Subscription not found")
            loc = "auto"
            for code in ("nl", "de", "us"):
                if f"-{code}-" in str(data.get("node_id", "")):
                    loc = code
                    break
            keys = _make_mock_keys(telegram_id, loc, f"rot-{time.time_ns()}")
            data["verge_uri"] = keys["verge_uri"]
            data["vless_sub_url"] = keys["vless_sub_url"]
            data["vless_uri"] = keys["vless_uri"]
            return ProvisionedSubscription.from_dict(data)

        async with httpx.AsyncClient(timeout=self.timeout) as client:
            resp = await client.post(
                f"{self.base_url}/v1/subscriptions/{telegram_id}/rotate",
                headers=self._headers(),
            )
            resp.raise_for_status()
            return ProvisionedSubscription.from_dict(resp.json())

    async def revoke_subscription(self, telegram_id: int) -> bool:
        if self.mock_mode:
            if telegram_id in self._mock_store:
                self._mock_store[telegram_id]["status"] = "revoked"
            return True

        async with httpx.AsyncClient(timeout=self.timeout) as client:
            resp = await client.post(
                f"{self.base_url}/v1/subscriptions/{telegram_id}/revoke",
                headers=self._headers(),
            )
            return resp.status_code in (200, 204, 404)

    async def get_nodes_health(self) -> List[Dict[str, Any]]:
        if self.mock_mode:
            return [
                {
                    "node_id": "pool-nl-01",
                    "location_ru": "Нидерланды",
                    "plan": "standard",
                    "active_users": 18,
                    "max_users": 30,
                    "status": "online",
                },
                {
                    "node_id": "pool-de-01",
                    "location_ru": "Германия",
                    "plan": "standard",
                    "active_users": 12,
                    "max_users": 30,
                    "status": "online",
                },
                {
                    "node_id": "pool-us-01",
                    "location_ru": "США",
                    "plan": "standard",
                    "active_users": 9,
                    "max_users": 30,
                    "status": "online",
                },
                {
                    "node_id": "pro-nl-dedicated",
                    "location_ru": "Нидерланды · Pro",
                    "plan": "pro_personal",
                    "active_users": 4,
                    "max_users": 20,
                    "status": "online",
                },
            ]

        async with httpx.AsyncClient(timeout=self.timeout) as client:
            resp = await client.get(
                f"{self.base_url}/v1/nodes/health",
                headers=self._headers(),
            )
            resp.raise_for_status()
            return list(resp.json())
