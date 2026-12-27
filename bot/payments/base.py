from __future__ import annotations

from abc import ABC, abstractmethod
from dataclasses import dataclass
from typing import Any, Dict, Optional

from bot.db import Order


@dataclass
class InvoiceResult:
    provider: str
    order_id: str
    currency_amount: str
    pay_url: Optional[str] = None
    external_id: Optional[str] = None
    stars_amount: Optional[int] = None
    meta: Optional[Dict[str, Any]] = None


class PaymentProvider(ABC):
    name: str

    @property
    @abstractmethod
    def is_enabled(self) -> bool:
        raise NotImplementedError

    @abstractmethod
    async def create_invoice(self, order: Order, description: str) -> InvoiceResult:
        raise NotImplementedError

    async def check_status(self, order: Order) -> Optional[str]:
        """Optional fallback polling: returns 'paid', 'pending', or 'failed'."""
        return None

    def verify_webhook(self, raw_body: bytes, headers: Dict[str, str]) -> bool:
        return False
