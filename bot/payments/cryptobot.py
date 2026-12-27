from __future__ import annotations

import hashlib
import hmac
from typing import Any, Dict, Optional

import httpx

from bot.config import Settings
from bot.db import Order
from bot.payments.base import InvoiceResult, PaymentProvider


class CryptoBotProvider(PaymentProvider):
    name = "cryptobot"

    def __init__(self, settings: Settings) -> None:
        self.settings = settings

    @property
    def is_enabled(self) -> bool:
        return bool(self.settings.cryptobot_enabled and self.settings.cryptobot_token)

    def _headers(self) -> Dict[str, str]:
        return {"Crypto-Pay-API-Token": self.settings.cryptobot_token}

    def rub_to_usdt(self, amount_rub: int) -> str:
        rate = max(1.0, float(self.settings.rub_per_usd))
        val = round(amount_rub / rate, 2)
        return f"{max(0.1, val):.2f}"

    async def create_invoice(self, order: Order, description: str) -> InvoiceResult:
        if not self.is_enabled:
            raise RuntimeError("CryptoBot provider is disabled")
        amount = self.rub_to_usdt(order.amount_rub)
        payload = {
            "asset": self.settings.cryptobot_asset,
            "amount": amount,
            "description": description[:1024],
            "payload": order.order_id,
            "allow_comments": False,
            "allow_anonymous": True,
        }
        async with httpx.AsyncClient(timeout=15.0) as client:
            resp = await client.post(
                f"{self.settings.cryptobot_base_url}/createInvoice",
                json=payload,
                headers=self._headers(),
            )
            resp.raise_for_status()
            data = resp.json()
        if not data.get("ok"):
            raise RuntimeError(f"CryptoBot error: {data}")
        inv: Dict[str, Any] = data["result"]
        return InvoiceResult(
            provider=self.name,
            order_id=order.order_id,
            currency_amount=f"{amount} {self.settings.cryptobot_asset}",
            pay_url=inv.get("bot_invoice_url") or inv.get("pay_url"),
            external_id=str(inv["invoice_id"]),
        )

    async def check_status(self, order: Order) -> Optional[str]:
        if not self.is_enabled or not order.external_id:
            return None
        async with httpx.AsyncClient(timeout=15.0) as client:
            resp = await client.get(
                f"{self.settings.cryptobot_base_url}/getInvoices",
                params={"invoice_ids": order.external_id},
                headers=self._headers(),
            )
            resp.raise_for_status()
            data = resp.json()
        if not data.get("ok"):
            return None
        items = data.get("result", {}).get("items", [])
        if not items:
            return None
        status = items[0].get("status")
        if status == "paid":
            return "paid"
        if status == "expired":
            return "failed"
        return "pending"

    def verify_webhook(self, raw_body: bytes, headers: Dict[str, str]) -> bool:
        sig = headers.get("crypto-pay-api-signature") or headers.get("Crypto-Pay-API-Signature")
        if not sig or not self.settings.cryptobot_token:
            return False
        secret = hashlib.sha256(self.settings.cryptobot_token.encode("utf-8")).digest()
        expected = hmac.new(secret, raw_body, hashlib.sha256).hexdigest()
        return hmac.compare_digest(expected, sig)
