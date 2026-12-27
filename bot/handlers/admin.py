from __future__ import annotations

import asyncio
import logging

from aiogram import F, Router
from aiogram.filters import Command
from aiogram.fsm.context import FSMContext
from aiogram.fsm.state import State, StatesGroup
from aiogram.types import CallbackQuery, Message
from sqlalchemy import select

from bot.catalog import format_rub
from bot.config import Settings
from bot.db import PromoCode, User
from bot.provisioning import ProvisioningClient
from bot.rich_ui import RichButton, RichCard, RichUIRenderer
from bot.services import (
    find_user_by_query,
    get_admin_stats,
    get_subscription_row,
    grant_manual_days,
    rotate_user_keys,
)

logger = logging.getLogger(__name__)


class AdminStates(StatesGroup):
    waiting_user_query = State()
    waiting_promo_spec = State()
    waiting_broadcast = State()
    confirm_broadcast = State()


def create_admin_router(
    settings: Settings,
    session_factory,
    provisioning: ProvisioningClient,
    ui: RichUIRenderer,
) -> Router:
    r = Router(name="verge_admin")
    r.message.filter(F.chat.type == "private")
    r.callback_query.filter(F.message.chat.type == "private")

    def _is_admin(tg_id: int) -> bool:
        return tg_id in settings.admin_id_list

    def _admin_home_card(stats: dict, nodes: list) -> RichCard:
        node_lines = []
        for n in nodes[:6]:
            node_lines.append(
                f"• {n['node_id']} ({n['location_ru']}): {n['active_users']}/{n['max_users']} [{n['status']}]"
            )
        return RichCard(
            heading="Админ-панель Verge",
            paragraphs=["Загрузка нод:\n" + ("\n".join(node_lines) if node_lines else "нет данных")],
            table_rows=[
                ("Выручка сегодня", format_rub(stats["revenue_today_rub"])),
                ("Выручка 7 дн / 30 дн", f"{format_rub(stats['revenue_7d_rub'])} / {format_rub(stats['revenue_30d_rub'])}"),
                ("Trial / Standard / Pro", f"{stats['active_trial']} / {stats['active_standard']} / {stats['active_pro']}"),
                ("Всего пользователей", str(stats["total_users"])),
            ],
            primary_buttons=[
                [RichButton(text="Найти пользователя", callback_data="adm:find", style="primary")],
                [
                    RichButton(text="Создать промокод", callback_data="adm:promo"),
                    RichButton(text="Рассылка", callback_data="adm:broadcast"),
                ],
                [RichButton(text="Обновить", callback_data="adm:home", style="success")],
            ],
        )

    @r.message(Command("admin"))
    async def cmd_admin(message: Message, state: FSMContext) -> None:
        if not message.from_user or not _is_admin(message.from_user.id):
            return
        await state.clear()
        async with session_factory() as session:
            stats = await get_admin_stats(session)
        nodes = await provisioning.get_nodes_health()
        await ui.send_card(message.chat.id, _admin_home_card(stats, nodes))

    @r.callback_query(F.data == "adm:home")
    async def cb_admin_home(call: CallbackQuery, state: FSMContext) -> None:
        if not call.from_user or not _is_admin(call.from_user.id):
            await call.answer("Нет доступа.", show_alert=True)
            return
        await state.clear()
        await call.answer()
        async with session_factory() as session:
            stats = await get_admin_stats(session)
        nodes = await provisioning.get_nodes_health()
        if call.message:
            await ui.edit_card(call.message.chat.id, call.message.message_id, _admin_home_card(stats, nodes))

    @r.callback_query(F.data == "adm:find")
    async def cb_admin_find(call: CallbackQuery, state: FSMContext) -> None:
        if not call.from_user or not _is_admin(call.from_user.id):
            return
        await call.answer()
        await state.set_state(AdminStates.waiting_user_query)
        if call.message:
            await call.message.answer("Отправь telegram_id или @username пользователя:")

    @r.message(AdminStates.waiting_user_query)
    async def msg_admin_find(message: Message, state: FSMContext) -> None:
        if not message.from_user or not _is_admin(message.from_user.id) or not message.text:
            return
        await state.clear()
        async with session_factory() as session:
            user = await find_user_by_query(session, message.text)
            if not user:
                await message.answer("Пользователь не найден.")
                return
            sub = await get_subscription_row(session, user.telegram_id)

        status_text = f"{sub.status} ({sub.plan})" if sub else "нет подписки"
        card = RichCard(
            heading=f"Пользователь {user.telegram_id}",
            table_rows=[
                ("Username", f"@{user.username}" if user.username else "-"),
                ("Подписка", status_text),
                ("Статус аккаунта", "Заблокирован" if user.is_banned else "Активен"),
            ],
            primary_buttons=[
                [
                    RichButton(text="+7 дн Standard", callback_data=f"adm_grant:{user.telegram_id}:7", style="success"),
                    RichButton(text="+30 дн Standard", callback_data=f"adm_grant:{user.telegram_id}:30", style="success"),
                ],
                [
                    RichButton(text="Перевыпустить ключ", callback_data=f"adm_rot:{user.telegram_id}", style="danger"),
                    RichButton(
                        text="Разблокировать" if user.is_banned else "Заблокировать",
                        callback_data=f"adm_ban:{user.telegram_id}",
                        style="danger",
                    ),
                ],
                [RichButton(text="Назад в админку", callback_data="adm:home")],
            ],
        )
        await ui.send_card(message.chat.id, card)

    @r.callback_query(F.data.startswith("adm_grant:"))
    async def cb_admin_grant(call: CallbackQuery) -> None:
        if not call.from_user or not _is_admin(call.from_user.id) or not call.data:
            return
        _, tid_s, days_s = call.data.split(":")
        async with session_factory() as session:
            await grant_manual_days(session, provisioning, int(tid_s), int(days_s), plan="standard")
        await call.answer(f"Выдано +{days_s} дн.", show_alert=True)

    @r.callback_query(F.data.startswith("adm_rot:"))
    async def cb_admin_rotate(call: CallbackQuery) -> None:
        if not call.from_user or not _is_admin(call.from_user.id) or not call.data:
            return
        tid = int(call.data.split(":", 1)[1])
        async with session_factory() as session:
            _, msg, _ = await rotate_user_keys(session, provisioning, tid)
        await call.answer(msg, show_alert=True)

    @r.callback_query(F.data.startswith("adm_ban:"))
    async def cb_admin_ban(call: CallbackQuery) -> None:
        if not call.from_user or not _is_admin(call.from_user.id) or not call.data:
            return
        tid = int(call.data.split(":", 1)[1])
        async with session_factory() as session:
            user = (await session.execute(select(User).where(User.telegram_id == tid))).scalar_one_or_none()
            if not user:
                await call.answer("Не найден.", show_alert=True)
                return
            user.is_banned = not user.is_banned
            await session.commit()
            text = "Пользователь заблокирован." if user.is_banned else "Пользователь разблокирован."
        await call.answer(text, show_alert=True)

    @r.callback_query(F.data == "adm:promo")
    async def cb_admin_promo(call: CallbackQuery, state: FSMContext) -> None:
        if not call.from_user or not _is_admin(call.from_user.id):
            return
        await call.answer()
        await state.set_state(AdminStates.waiting_promo_spec)
        if call.message:
            await call.message.answer(
                "Отправь формат:\n`CODE discount_pct bonus_days max_uses`\nПример: `VERGE20 20 0 100` или `BONUS7 0 7 50`"
            )

    @r.message(AdminStates.waiting_promo_spec)
    async def msg_admin_promo(message: Message, state: FSMContext) -> None:
        if not message.from_user or not _is_admin(message.from_user.id) or not message.text:
            return
        await state.clear()
        parts = message.text.strip().split()
        if len(parts) < 4:
            await message.answer("Нужно 4 значения: CODE discount_pct bonus_days max_uses")
            return
        code = parts[0].upper()
        try:
            discount_pct = int(parts[1])
            bonus_days = int(parts[2])
            max_uses = int(parts[3])
        except ValueError:
            await message.answer("Числа указаны неверно.")
            return
        async with session_factory() as session:
            existing = (await session.execute(select(PromoCode).where(PromoCode.code == code))).scalar_one_or_none()
            if existing:
                await message.answer("Такой промокод уже существует.")
                return
            session.add(
                PromoCode(
                    code=code,
                    discount_pct=discount_pct,
                    bonus_days=bonus_days,
                    max_uses=max_uses,
                )
            )
            await session.commit()
        await message.answer(f"Промокод {code} создан (скидка {discount_pct}%, бонус {bonus_days} дн, лимит {max_uses}).")

    @r.callback_query(F.data == "adm:broadcast")
    async def cb_admin_broadcast(call: CallbackQuery, state: FSMContext) -> None:
        if not call.from_user or not _is_admin(call.from_user.id):
            return
        await call.answer()
        await state.set_state(AdminStates.waiting_broadcast)
        if call.message:
            await call.message.answer("Отправь текст рассылки для предпросмотра:")

    @r.message(AdminStates.waiting_broadcast)
    async def msg_admin_broadcast_preview(message: Message, state: FSMContext) -> None:
        if not message.from_user or not _is_admin(message.from_user.id) or not message.text:
            return
        await state.update_data(broadcast_text=message.text)
        await state.set_state(AdminStates.confirm_broadcast)
        await ui.send_card(
            message.chat.id,
            RichCard(
                heading="Предпросмотр рассылки",
                paragraphs=[message.text],
                primary_buttons=[
                    [RichButton(text="Отправить всем", callback_data="adm_bc:go", style="danger")],
                    [RichButton(text="Отмена", callback_data="adm:home")],
                ],
            ),
        )

    @r.callback_query(F.data == "adm_bc:go")
    async def cb_admin_broadcast_go(call: CallbackQuery, state: FSMContext) -> None:
        if not call.from_user or not _is_admin(call.from_user.id):
            return
        data = await state.get_data()
        text = data.get("broadcast_text", "")
        await state.clear()
        if not text:
            await call.answer("Текст рассылки пуст.", show_alert=True)
            return
        await call.answer("Рассылка запущена.")
        async with session_factory() as session:
            user_ids = (
                await session.execute(select(User.telegram_id).where(User.is_banned.is_(False)))
            ).scalars().all()
        sent = 0
        failed = 0
        for uid in user_ids:
            try:
                await call.bot.send_message(int(uid), text)
                sent += 1
            except Exception:
                failed += 1
            await asyncio.sleep(0.05)  # 20 msg/sec rate limit
        if call.message:
            await call.message.answer(f"Рассылка завершена. Доставлено: {sent}, ошибок: {failed}.")

    return r
