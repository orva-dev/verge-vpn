from __future__ import annotations

from typing import Dict, List

from bot.config import Settings
from bot.payments.base import PaymentProvider
from bot.payments.card_sbp import CardSbpProvider
from bot.payments.cryptobot import CryptoBotProvider
from bot.payments.stars import StarsProvider


class PaymentRegistry:
    def __init__(self, settings: Settings) -> None:
        self.stars = StarsProvider(settings)
        self.cryptobot = CryptoBotProvider(settings)
        self.card_sbp = CardSbpProvider(settings)
        self._by_name: Dict[str, PaymentProvider] = {
            self.stars.name: self.stars,
            self.cryptobot.name: self.cryptobot,
            self.card_sbp.name: self.card_sbp,
        }

    def get(self, name: str) -> PaymentProvider:
        if name not in self._by_name:
            raise KeyError(f"Unknown payment provider: {name}")
        return self._by_name[name]

    def enabled_list(self) -> List[PaymentProvider]:
        return [p for p in self._by_name.values() if p.is_enabled]

    def enabled_meta(self) -> List[Dict[str, str]]:
        labels = {
            "stars": "Telegram Stars",
            "cryptobot": "CryptoBot (USDT / TON)",
            "card_sbp": "СБП / Карты РФ",
        }
        return [
            {"id": p.name, "label": labels.get(p.name, p.name)}
            for p in self.enabled_list()
        ]
