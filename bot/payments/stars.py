from __future__ import annotations

import math

from bot.config import Settings
from bot.db import Order
from bot.payments.base import InvoiceResult, PaymentProvider


class StarsProvider(PaymentProvider):
    name = "stars"

    def __init__(self, settings: Settings) -> None:
        self.settings = settings

    @property
    def is_enabled(self) -> bool:
        return self.settings.stars_enabled

    def rub_to_stars(self, amount_rub: int) -> int:
        rate = max(0.1, float(self.settings.rub_per_star))
        return max(1, int(math.ceil(amount_rub / rate)))

    async def create_invoice(self, order: Order, description: str) -> InvoiceResult:
        stars = self.rub_to_stars(order.amount_rub)
        return InvoiceResult(
            provider=self.name,
            order_id=order.order_id,
            currency_amount=f"{stars} XTR",
            stars_amount=stars,
            pay_url=None,
            external_id=f"xtr:{order.order_id}",
            meta={"description": description},
        )
