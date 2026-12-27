from __future__ import annotations

import asyncio
import logging
from datetime import timedelta, timezone

from sqlalchemy import select

from bot.config import Settings
from bot.db import Subscription, User, utcnow
from bot.provisioning import ProvisioningClient
from bot.rich_ui import RichButton, RichCard, RichUIRenderer
from bot.views import build_connect_card

logger = logging.getLogger(__name__)


async def run_scheduler_tick(
    session_factory,
    provisioning: ProvisioningClient,
    ui: RichUIRenderer,
    settings: Settings,
) -> None:
    now = utcnow()
    async with session_factory() as session:
        # 1. Check provisioning Pro servers -> notify/update card once active
        prov_rows = (
            await session.execute(
                select(Subscription).where(Subscription.status == "provisioning")
            )
        ).scalars().all()
        for sub in prov_rows:
            try:
                remote = await provisioning.get_subscription(sub.telegram_id)
                if remote and remote.status == "active":
                    sub.status = "active"
                    sub.node_id = remote.node_id
                    sub.node_location_ru = remote.node_location_ru
                    sub.verge_uri = remote.verge_uri
                    sub.vless_sub_url = remote.vless_sub_url
                    sub.vless_uri = remote.vless_uri
                    sub.expires_at = remote.expires_at
                    await session.commit()
                    card = build_connect_card(settings, sub, os_type="overview")
                    if sub.provisioning_chat_id and sub.provisioning_message_id:
                        await ui.edit_card(sub.provisioning_chat_id, sub.provisioning_message_id, card)
                    else:
                        await ui.send_card(sub.telegram_id, card)
            except Exception as exc:
                logger.warning("Provisioning poll failed for %s: %s", sub.telegram_id, exc)

        # 2. Reminders (3d and 24h) + auto-revoke expired (+ grace period for Pro)
        active_rows = (
            await session.execute(
                select(Subscription).where(Subscription.status == "active")
            )
        ).scalars().all()
        for sub in active_rows:
            if not sub.expires_at:
                continue
            exp = sub.expires_at if sub.expires_at.tzinfo else sub.expires_at.replace(tzinfo=timezone.utc)
            delta = exp - now

            grace = timedelta(hours=settings.pro_grace_hours) if sub.plan == "pro_personal" else timedelta(0)
            if now >= exp + grace:
                try:
                    await provisioning.revoke_subscription(sub.telegram_id)
                    sub.status = "revoked"
                    sub.revoked_at = now
                    await session.commit()
                except Exception as exc:
                    logger.warning("Revoke failed for %s: %s", sub.telegram_id, exc)
                continue

            if timedelta(hours=24) < delta <= timedelta(days=3) and not sub.reminded_3d:
                sub.reminded_3d = True
                await session.commit()
                await ui.send_card(
                    sub.telegram_id,
                    RichCard(
                        heading="Подписка закончится через 3 дня",
                        paragraphs=["Продли сейчас, чтобы сохранить текущую скорость и локацию без пауз."],
                        table_rows=[("Действует до", exp.strftime("%d.%m.%Y"))],
                        primary_buttons=[
                            [RichButton(text="Продлить в 1 клик", callback_data="menu:tariffs", style="success")]
                        ],
                    ),
                )
            elif timedelta(0) < delta <= timedelta(hours=24) and not sub.reminded_24h:
                sub.reminded_24h = True
                await session.commit()
                await ui.send_card(
                    sub.telegram_id,
                    RichCard(
                        heading="Подписка закончится завтра",
                        paragraphs=["Осталось меньше 24 часов. Нажми кнопку ниже, чтобы продлить доступ."],
                        table_rows=[("Действует до", exp.strftime("%d.%m.%Y %H:%M UTC"))],
                        primary_buttons=[
                            [RichButton(text="Продлить в 1 клик", callback_data="menu:tariffs", style="success")]
                        ],
                    ),
                )


async def scheduler_loop(
    session_factory,
    provisioning: ProvisioningClient,
    ui: RichUIRenderer,
    settings: Settings,
    stop_event: asyncio.Event,
) -> None:
    while not stop_event.is_set():
        try:
            await run_scheduler_tick(session_factory, provisioning, ui, settings)
        except Exception as exc:
            logger.exception("Scheduler loop error: %s", exc)
        try:
            await asyncio.wait_for(stop_event.wait(), timeout=max(30, settings.scheduler_interval_seconds))
        except asyncio.TimeoutError:
            pass
