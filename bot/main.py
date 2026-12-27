from __future__ import annotations

import asyncio
import logging

from aiogram import Bot, Dispatcher
from aiogram.client.default import DefaultBotProperties
from aiogram.enums import ParseMode
from aiogram.types import MenuButtonWebApp, WebAppInfo

from bot.config import get_settings
from bot.db import create_engine_and_session, init_db
from bot.handlers.admin import create_admin_router
from bot.handlers.user import create_user_router
from bot.payments.registry import PaymentRegistry
from bot.provisioning import ProvisioningClient
from bot.rich_ui import RichUIRenderer
from bot.scheduler import scheduler_loop

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")
logging.getLogger("httpx").setLevel(logging.WARNING)
logger = logging.getLogger(__name__)


async def configure_menu_button(bot: Bot, webapp_url: str) -> None:
    try:
        await bot.set_chat_menu_button(
            menu_button=MenuButtonWebApp(
                text="Verge VPN",
                web_app=WebAppInfo(url=webapp_url),
            )
        )
        logger.info("Menu button configured -> %s", webapp_url)
    except Exception as exc:
        logger.warning("Could not configure menu button (likely non-HTTPS URL): %s", exc)


async def run_bot() -> None:
    settings = get_settings()
    engine, session_factory = create_engine_and_session(settings.database_url)
    await init_db(engine)

    provisioning = ProvisioningClient(
        base_url=settings.provisioning_api_url,
        token=settings.provisioning_api_token,
        mock_mode=settings.mock_provisioning,
    )
    ui = RichUIRenderer(settings=settings, session_factory=session_factory)
    payments = PaymentRegistry(settings=settings)

    bot = Bot(
        token=settings.bot_token,
        default=DefaultBotProperties(parse_mode=ParseMode.HTML),
    )
    dp = Dispatcher()
    dp.include_router(create_admin_router(settings, session_factory, provisioning, ui))
    dp.include_router(create_user_router(settings, session_factory, provisioning, ui, payments))

    await configure_menu_button(bot, settings.webapp_url)

    stop_event = asyncio.Event()
    sched_task = asyncio.create_task(
        scheduler_loop(session_factory, provisioning, ui, settings, stop_event)
    )
    try:
        logger.info("Starting Verge VPN bot polling (mock_provisioning=%s)", settings.mock_provisioning)
        await dp.start_polling(bot)
    finally:
        stop_event.set()
        sched_task.cancel()
        await bot.session.close()
        await engine.dispose()


if __name__ == "__main__":
    asyncio.run(run_bot())
