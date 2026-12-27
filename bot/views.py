from __future__ import annotations

from datetime import datetime, timezone
from typing import List, Optional

from bot.catalog import PLAN_LABEL_BY_CODE, TARIFF_PLANS, format_rub
from bot.config import Settings
from bot.db import Subscription, User
from bot.rich_ui import RichButton, RichCard


def _is_sub_active(sub: Optional[Subscription]) -> bool:
    if not sub or sub.status not in ("active", "provisioning"):
        return False
    if not sub.expires_at:
        return True
    exp = sub.expires_at if sub.expires_at.tzinfo else sub.expires_at.replace(tzinfo=timezone.utc)
    return exp > datetime.now(timezone.utc)


def _format_expiry(sub: Optional[Subscription]) -> str:
    if not sub or not sub.expires_at:
        return "-"
    exp = sub.expires_at if sub.expires_at.tzinfo else sub.expires_at.replace(tzinfo=timezone.utc)
    return exp.strftime("%d.%m.%Y")


def build_main_card(
    settings: Settings,
    user: User,
    sub: Optional[Subscription],
) -> RichCard:
    active = _is_sub_active(sub)
    if active and sub:
        if sub.status == "provisioning":
            sub_status = "⏳ Готовим подключение"
        else:
            sub_status = f"🟢 Активна до {_format_expiry(sub)}"
        plan_label = PLAN_LABEL_BY_CODE.get(sub.plan, sub.plan)
        devices_label = f"{sub.devices_used} из {sub.device_limit}"
        pay_label = "Продлить подписку"
    else:
        sub_status = "⚪ Не активна · Триал 24 ч" if not user.trial_used else "⚪ Не активна"
        plan_label = "-"
        devices_label = "0 из 0"
        pay_label = "Оформить подписку"

    return RichCard(
        heading="Verge VPN",
        heading_custom_emoji_id=settings.emoji_brand_id,
        banner_filename="verge_welcome_banner.png",
        paragraphs=[
            "Выбери устройство в разделе «Подключить»." if active else "Выбери тариф, затем подключи телефон или компьютер."
        ],
        table_rows=[
            ("Подписка", sub_status),
            ("Тариф", plan_label),
            ("Устройства", devices_label),
        ],
        primary_buttons=[
            [
                RichButton(
                    text="Открыть приложение Verge",
                    web_app_url=settings.webapp_url,
                    style="primary",
                    icon_custom_emoji_id=settings.emoji_app_id,
                )
            ],
            [
                RichButton(
                    text=pay_label,
                    callback_data="menu:tariffs",
                    style="success",
                    icon_custom_emoji_id=settings.emoji_pay_id,
                )
            ],
            [
                RichButton(
                    text="Подключить",
                    callback_data="menu:connect",
                    style="success",
                    icon_custom_emoji_id=settings.emoji_connect_id,
                )
            ],
        ],
        secondary_buttons=[
            [
                RichButton(
                    text="Подарить",
                    callback_data="menu:gift",
                    icon_custom_emoji_id=settings.emoji_gift_id,
                ),
                RichButton(
                    text="Пригласить друга",
                    callback_data="menu:referral",
                    icon_custom_emoji_id=settings.emoji_invite_id,
                ),
            ],
            [
                RichButton(
                    text="Поддержка",
                    url=settings.support_url,
                    icon_custom_emoji_id=settings.emoji_support_id,
                )
            ],
        ],
    )


def build_tariffs_card(
    settings: Settings,
    user: User,
    plan_group: str = "standard",
    is_gift: bool = False,
) -> RichCard:
    title = "Подарочный сертификат Verge" if is_gift else "Тарифы Verge VPN"
    prefix = "gift_buy:" if is_gift else "buy:"

    if not settings.pro_enabled:
        plan_group = "standard"
    personal = plan_group == "pro_personal"
    desc = ("Личный сервер только для тебя. Подключи до пяти устройств." if personal else
            "Общий сервер для телефона и компьютера. Подключи до двух устройств.")
    tariffs = [t for t in TARIFF_PLANS if t.plan == plan_group]
    rows = [(t.duration_label, format_rub(t.price_rub)) for t in tariffs]

    primary: List[List[RichButton]] = [
        [
            RichButton(
                text="• Standard" if plan_group == "standard" else "Standard",
                callback_data=f"{'gift_tab' if is_gift else 'tariffs'}:standard",
                style="primary" if plan_group == "standard" else None,
            ),
            RichButton(
                text="• Pro · Личный" if plan_group == "pro_personal" else "Pro · Личный",
                callback_data=f"{'gift_tab' if is_gift else 'tariffs'}:pro_personal",
                style="primary" if plan_group == "pro_personal" else None,
            ),
        ]
    ]

    if not settings.pro_enabled:
        primary.clear()
    if not is_gift and not user.trial_used and not personal:
        primary.append(
            [
                RichButton(
                    text="Попробовать бесплатно · 24 ч", icon_custom_emoji_id=settings.emoji_gift_id,
                    callback_data="trial:activate",
                    style="success",
                )
            ]
        )

    for t in tariffs:
        label = f"{t.duration_label} · {format_rub(t.price_rub)}"
        if t.discount_pct:
            label += f" (-{t.discount_pct}%)"
        primary.append(
            [
                RichButton(
                    text=label,
                    callback_data=f"{prefix}{t.code}",
                    style="success" if t.is_best else None,
                    icon_custom_emoji_id=settings.emoji_pay_id if t.is_best else None,
                )
            ]
        )

    secondary = [
        [
            RichButton(text="Ввести промокод", callback_data="promo:prompt"),
            RichButton(text="Назад", callback_data="menu:home"),
        ]
    ]

    return RichCard(
        heading=title,
        banner_filename="verge_tariffs_banner.png",
        paragraphs=[desc],
        table_rows=rows,
        primary_buttons=primary,
        secondary_buttons=secondary,
    )


def build_payment_methods_card(
    tariff_code: str,
    tariff_title: str,
    price_rub: int,
    enabled_providers: List[dict],
    is_gift: bool = False,
) -> RichCard:
    provider_buttons: List[List[RichButton]] = []
    prefix = "gift_pay" if is_gift else "pay"
    for p in enabled_providers:
        provider_buttons.append(
            [
                RichButton(
                    text=f"Оплатить: {p['label']}",
                    callback_data=f"{prefix}:{p['id']}:{tariff_code}",
                    style="success" if p["id"] in ("stars", "card_sbp") else "primary",
                )
            ]
        )

    if not provider_buttons:
        provider_buttons.append(
            [RichButton(text="Платёжные шлюзы не настроены", callback_data="menu:home")]
        )

    return RichCard(
        heading="Выбор оплаты",
        banner_filename="verge_tariffs_banner.png",
        paragraphs=[
            f"Тариф: {tariff_title}. После подтверждения оплаты доступ активируется автоматически."
        ],
        table_rows=[
            ("Сумма", format_rub(price_rub)),
            ("Формат", "Подарочный сертификат" if is_gift else "Подписка на твой аккаунт"),
        ],
        primary_buttons=provider_buttons,
        secondary_buttons=[[RichButton(text="Назад к тарифам", callback_data="menu:tariffs")]],
    )


def build_connect_card(
    settings: Settings,
    sub: Optional[Subscription],
    os_type: str = "overview",
) -> RichCard:
    active = _is_sub_active(sub)
    if not active or not sub:
        return RichCard(
            heading="Подключение Verge",
            banner_filename="verge_connect_banner.png",
            paragraphs=[
                "Сначала активируй бесплатный триал 24 часа или оформи подписку, чтобы получить личные ключи доступа."
            ],
            primary_buttons=[
                [RichButton(text="Выбрать тариф", callback_data="menu:tariffs", style="success")],
                [RichButton(text="Назад", callback_data="menu:home")],
            ],
        )

    if sub.status == "provisioning":
        return RichCard(
            heading="Готовим сервер",
            banner_filename="verge_connect_banner.png",
            paragraphs=[
                "Когда сервер будет готов, здесь появятся ссылки для подключения."
            ],
            table_rows=[
                ("Статус", "Разворачивается"),
                ("Тариф", PLAN_LABEL_BY_CODE.get(sub.plan, sub.plan)),
                ("Локация", sub.node_location_ru or "Авто"),
            ],
            primary_buttons=[
                [RichButton(text="Проверить готовность", callback_data="menu:connect", style="primary")],
                [RichButton(text="Назад", callback_data="menu:home")],
            ],
        )

    sub_url = sub.vless_sub_url or ""
    verge_uri = sub.verge_uri or ""
    # Keep credentials out of HTTP access logs and referrers.
    from urllib.parse import quote, urljoin
    def link(uri):
        return urljoin(settings.webapp_url, "/import") + "#" + quote(uri, safe="")
    happ_link = f"happ://add/{sub_url}" if sub_url else settings.happ_appstore_url
    v2raytun_link = f"v2raytun://import/{sub_url}" if sub_url else settings.v2raytun_android_url
    hiddify_link = f"hiddify://import/{sub_url}" if sub_url else settings.hiddify_windows_url

    if os_type == "macos":
        paragraphs = [
            "1. Скачай и установи Verge.dmg.\n2. Нажми «Подключить Verge» или открой ссылку в приложении."
        ]
        buttons: List[List[RichButton]] = [
            [RichButton(text="1. Скачать Verge.dmg", url=settings.macos_dmg_url, style="primary")],
            [RichButton(text="2. Подключить Verge", url=link(verge_uri) if verge_uri else settings.webapp_url, style="success")],
        ]
    elif os_type == "ios":
        paragraphs = [
            "1. Установи Happ из App Store.\n2. Нажми «Подключить Verge».\nНужен нативный Verge.ipa? Доступен VIP Early Access."
        ]
        buttons = [
            [RichButton(text="1. Установить Happ (App Store)", url=settings.happ_appstore_url, style="primary")],
            [RichButton(text="2. Подключить Verge", url=link(happ_link) if sub_url else happ_link, style="success")],
            [RichButton(text="VIP Early Access: Verge.ipa", url=settings.ios_early_access_url)],
        ]
    elif os_type == "android":
        paragraphs = [
            "1. Установи v2RayTun из Google Play.\n2. Нажми кнопку импорта ниже или скопируй URL подписки в Mini App."
        ]
        buttons = [
            [RichButton(text="1. Установить v2RayTun", url=settings.v2raytun_android_url, style="primary")],
            [RichButton(text="2. Импортировать ключ", url=link(v2raytun_link) if sub_url else v2raytun_link, style="success")],
        ]
    elif os_type == "windows":
        paragraphs = [
            "1. Установи Hiddify для Windows.\n2. Нажми кнопку импорта ниже или вставь URL подписки из Mini App."
        ]
        buttons = [
            [RichButton(text="1. Скачать Hiddify (Windows)", url=settings.hiddify_windows_url, style="primary")],
            [RichButton(text="2. Импортировать ключ", url=link(hiddify_link) if sub_url else hiddify_link, style="success")],
        ]
    else:
        paragraphs = [
            "Выбери устройство, чтобы получить приложение и ссылку для подключения."
        ]
        buttons = [
            [
                RichButton(text="macOS", callback_data="connect:macos", style="success"),
                RichButton(text="iPhone / iPad", callback_data="connect:ios", style="success"),
            ],
            [
                RichButton(text="Android", callback_data="connect:android", style="primary"),
                RichButton(text="Windows", callback_data="connect:windows", style="primary"),
            ],
            [
                RichButton(
                    text="Открыть приложение Verge", style="primary", icon_custom_emoji_id=settings.emoji_app_id,
                    web_app_url=settings.webapp_url,
                )
            ],
        ]

    return RichCard(
        heading="Подключение устройств",
        banner_filename="verge_connect_banner.png",
        paragraphs=paragraphs,
        table_rows=[
            ("Локация", sub.node_location_ru or "Авто"),
            ("Устройства", f"{sub.devices_used} из {sub.device_limit}"),
            ("Действует до", _format_expiry(sub)),
        ],
        primary_buttons=buttons,
        secondary_buttons=[
            [
                RichButton(text="Перевыпустить ключи", callback_data="keys:rotate", style="danger"),
                RichButton(text="Назад", callback_data="menu:home" if os_type == "overview" else "menu:connect"),
            ]
        ],
    )


def build_referral_card(
    settings: Settings,
    telegram_id: int,
    invited_count: int,
    rewarded_count: int,
) -> RichCard:
    ref_link = f"https://t.me/{settings.bot_username}?start=ref_{telegram_id}"
    return RichCard(
        heading="Пригласи друга",
        banner_filename="verge_welcome_banner.png",
        paragraphs=[
            f"Делись ссылкой с друзьями. После первой оплаты друга тебе автоматически начисляется +{settings.referral_bonus_days} дней подписки.",
            f"Твоя ссылка: {ref_link}",
        ],
        table_rows=[
            ("Приглашено друзей", str(invited_count)),
            ("Оплатили", str(rewarded_count)),
            ("Начислено дней", str(rewarded_count * settings.referral_bonus_days)),
        ],
        primary_buttons=[
            [
                RichButton(
                    text="Поделиться ссылкой",
                    url=f"https://t.me/share/url?url={ref_link}&text=Verge%20VPN%20на%20собственном%20протоколе%20SABLE",
                    style="success",
                )
            ],
            [RichButton(text="Назад", callback_data="menu:home")],
        ],
    )
