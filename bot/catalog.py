from __future__ import annotations

import os
from dataclasses import dataclass
from typing import Dict, List, Optional


@dataclass(frozen=True)
class TariffPlan:
    code: str
    plan: str  # "trial" | "standard" | "pro_personal"
    title: str
    duration_label: str
    duration_days: int
    price_rub: int
    device_limit: int
    discount_pct: int = 0
    is_best: bool = False
    subtitle: str = ""


TARIFF_PLANS: List[TariffPlan] = [
    TariffPlan(
        code="trial_24h",
        plan="trial",
        title="Триал 24 часа",
        duration_label="24 часа",
        duration_days=1,
        price_rub=0,
        device_limit=2,
        discount_pct=0,
        is_best=False,
        subtitle="1 раз на аккаунт, проверка скорости без привязки карты",
    ),
    TariffPlan(
        code="std_1m",
        plan="standard",
        title="Standard · 1 мес",
        duration_label="1 месяц",
        duration_days=30,
        price_rub=290,
        device_limit=2,
        discount_pct=0,
        is_best=False,
        subtitle="Быстрый пул, до 25-30 человек на сервер, до 2 устройств",
    ),
    TariffPlan(
        code="std_3m",
        plan="standard",
        title="Standard · 3 мес",
        duration_label="3 месяца",
        duration_days=90,
        price_rub=790,
        device_limit=2,
        discount_pct=10,
        is_best=False,
        subtitle="Выгода 10%, до 2 устройств",
    ),
    TariffPlan(
        code="std_6m",
        plan="standard",
        title="Standard · 6 мес",
        duration_label="6 месяцев",
        duration_days=180,
        price_rub=1490,
        device_limit=2,
        discount_pct=15,
        is_best=True,
        subtitle="Выгода 15%, оптимальный выбор",
    ),
    TariffPlan(
        code="std_12m",
        plan="standard",
        title="Standard · 12 мес",
        duration_label="12 месяцев",
        duration_days=365,
        price_rub=2690,
        device_limit=2,
        discount_pct=23,
        is_best=False,
        subtitle="Выгода 23%, максимальная экономия",
    ),
    TariffPlan(
        code="pro_1m",
        plan="pro_personal",
        title="Pro · 1 мес",
        duration_label="1 месяц",
        duration_days=30,
        price_rub=990,
        device_limit=5,
        discount_pct=0,
        is_best=False,
        subtitle="Выделенный VPS только под тебя, до 5 устройств",
    ),
    TariffPlan(
        code="pro_3m",
        plan="pro_personal",
        title="Pro · 3 мес",
        duration_label="3 месяца",
        duration_days=90,
        price_rub=2690,
        device_limit=5,
        discount_pct=10,
        is_best=True,
        subtitle="Личный сервер и чистый IP для ИИ без капч, выгода 10%",
    ),
]

TARIFF_BY_CODE: Dict[str, TariffPlan] = {t.code: t for t in TARIFF_PLANS}

LOCATIONS: List[Dict[str, str]] = [
    {"code": "auto", "label": "Авто (быстрее)", "short": "Авто"},
    {"code": "nl", "label": "Нидерланды", "short": "NL"},
    {"code": "de", "label": "Германия", "short": "DE"},
    {"code": "us", "label": "США", "short": "US"},
]

if os.getenv("VERGE_REGIONS"):
    LOCATIONS = [loc for loc in LOCATIONS if loc["code"] in ["auto", *os.environ["VERGE_REGIONS"].split(",")]]

LOCATION_LABEL_BY_CODE: Dict[str, str] = {item["code"]: item["label"] for item in LOCATIONS}

PLAN_LABEL_BY_CODE: Dict[str, str] = {
    "trial": "Триал 24 ч",
    "standard": "Standard",
    "pro_personal": "Pro · Личный сервер",
}


def get_tariff(code: str) -> Optional[TariffPlan]:
    return TARIFF_BY_CODE.get(code)


def format_rub(amount: int) -> str:
    return f"{amount:,}".replace(",", " ") + " ₽"


def calculate_discount_price(base_rub: int, discount_pct: int) -> int:
    if discount_pct <= 0:
        return base_rub
    discounted = int(round(base_rub * (100 - discount_pct) / 100.0))
    return max(1, discounted)
