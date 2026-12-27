from __future__ import annotations

import hashlib
import hmac
from typing import Dict, Optional

import httpx

from bot.config import Settings
from bot.db import Order
from bot.payments.base import InvoiceResult, PaymentProvider


class CardSbpProvider(PaymentProvider):
    """Adapter template for Russian cards / SBP providers (Platega, Heleket, Lava, YooKassa)."""

    name = "card_sbp"

    def __init__(self, settings: Settings) -> None:
        self.settings = settings

    @property
    def is_enabled(self) -> bool:
        return bool(
            self.settings.card_sbp_enabled
            and self.settings.card_sbp_api_url
            and self.settings.card_sbp_api_key
        )

    async def create_invoice(self, order: Order, description: str) -> InvoiceResult:
        if not self.is_enabled:
            raise RuntimeError("Card/SBP provider is disabled")

        # Generic payload compatible with Platega / Heleket / Lava / YooKassa-style adapters.
        # Customize field names in this method for the chosen acquirer.
        payload = {
            "merchant_id": self.settings.card_sbp_merchant_id,
            "order_id": order.order_id,
            "amount": order.amount_rub,
            "currency": "RUB",
            "description": description[:255],
            "return_url": self.settings.webapp_url,
            "callback_url": (
                f"{self.settings.webhook_base_url.rstrip('/')}/webhooks/card-sbp"
                if self.settings.webhook_base_url
                else ""
            ),
        }
        headers = {
            "Authorization": f"Bearer {self.settings.card_sbp_api_key}",
            "Content-Type": "application/json",
            "X-Provider": self.settings.card_sbp_provider_name,
        }
        async with httpx.AsyncClient(timeout=15.0) as client:
            resp = await client.post(
                f"{self.settings.card_sbp_api_url.rstrip('/')}/payments",
                json=payload,
                headers=headers,
            )
            resp.raise_for_status()
            data = resp.json()

        pay_url = data.get("payment_url") or data.get("url") or data.get("confirmation_url")
        ext_id = str(data.get("payment_id") or data.get("id") or order.order_id)
        return InvoiceResult(
            provider=self.name,
            order_id=order.order_id,
            currency_amount=f"{order.amount_rub} ₽",
            pay_url=pay_url,
            external_id=ext_id,
        )

    async def check_status(self, order: Order) -> Optional[str]:
        if not self.is_enabled or not order.external_id:
            return None
        headers = {"Authorization": f"Bearer {self.settings.card_sbp_api_key}"}
        async with httpx.AsyncClient(timeout=15.0) as client:
            resp = await client.get(
                f"{self.settings.card_sbp_api_url.rstrip('/')}/payments/{order.external_id}",
                headers=headers,
            )
            if resp.status_code != 200:
                return None
            data = resp.json()
        status = str(data.get("status", "")).lower()
        if status in ("paid", "succeeded", "completed", "success"):
            return "paid"
        if status in ("failed", "canceled", "cancelled", "expired"):
            return "failed"
        return "pending"

    def verify_webhook(self, raw_body: bytes, headers: Dict[str, str]) -> bool:
        secret = self.settings.card_sbp_webhook_secret
        sig = (
            headers.get("x-signature")
            or headers.get("X-Signature")
            or headers.get("x-webhook-signature")
            or ""
        )
        if not secret or not sig:
            return False
        expected = hmac.new(secret.encode("utf-8"), raw_body, hashlib.sha256).hexdigest()
        return hmac.compare_digest(expected, sig)
