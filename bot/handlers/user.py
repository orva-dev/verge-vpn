from __future__ import annotations

import logging
from typing import Optional

from aiogram import F, Router
from aiogram.filters import Command, CommandObject, CommandStart
from aiogram.fsm.context import FSMContext
from aiogram.fsm.state import State, StatesGroup
from aiogram.types import CallbackQuery, LabeledPrice, Message, PreCheckoutQuery
from sqlalchemy import select

from bot.catalog import get_tariff
from bot.config import Settings
from bot.db import Order
from bot.payments.registry import PaymentRegistry
from bot.provisioning import ProvisioningClient
from bot.rich_ui import RichButton, RichCard, RichUIRenderer
from bot.services import (
    activate_trial,
    apply_bonus_promo_code,
    create_order,
    fulfill_order_idempotent,
    get_or_create_user,
    get_referral_stats,
    get_subscription_row,
    redeem_gift_code,
    rotate_user_keys,
    sync_subscription_from_provisioning,
)
from bot.views import (
    build_connect_card,
    build_main_card,
    build_payment_methods_card,
    build_referral_card,
    build_tariffs_card,
)

logger = logging.getLogger(__name__)
router = Router(name="user")


class UserStates(StatesGroup):
    waiting_promo = State()


def _parse_start_payload(args: Optional[str]) -> tuple:
    if not args:
        return None, None
    raw = args.strip()
    if raw.startswith("ref_"):
        ref_part = raw[4:]
        if ref_part.isdigit():
            return int(ref_part), None
    if raw.startswith("gift_"):
        return None, raw[5:]
    return None, None


def create_user_router(
    settings: Settings,
    session_factory,
    provisioning: ProvisioningClient,
    ui: RichUIRenderer,
    payments: PaymentRegistry,
) -> Router:
    r = Router(name="verge_user")
    r.message.filter(F.chat.type == "private")
    r.callback_query.filter(F.message.chat.type == "private")

    async def _send_home(chat_id: int, tg_id: int, username: Optional[str] = None, first_name: Optional[str] = None, ref_id: Optional[int] = None, edit_message_id: Optional[int] = None):
        async with session_factory() as session:
            user, _ = await get_or_create_user(session, tg_id, username=username, first_name=first_name, referrer_id=ref_id)
            sub = await sync_subscription_from_provisioning(session, provisioning, tg_id)
            card = build_main_card(settings, user, sub)
        if edit_message_id:
            await ui.edit_card(chat_id, edit_message_id, card)
        else:
            await ui.send_card(chat_id, card)

    @r.message(CommandStart())
    async def cmd_start(message: Message, command: CommandObject, state: FSMContext) -> None:
        await state.clear()
        tg_user = message.from_user
        if not tg_user:
            return
        ref_id, gift_code = _parse_start_payload(command.args)

        async with session_factory() as session:
            user, _ = await get_or_create_user(
                session,
                tg_user.id,
                username=tg_user.username,
                first_name=tg_user.first_name,
                referrer_id=ref_id,
            )
            if gift_code:
                ok, text, _ = await redeem_gift_code(session, provisioning, gift_code, tg_user.id)
                await message.answer(text)
            sub = await sync_subscription_from_provisioning(session, provisioning, tg_user.id)
            card = build_main_card(settings, user, sub)

        await ui.send_card(message.chat.id, card)

    @r.message(Command("tariffs"))
    async def cmd_tariffs(message: Message) -> None:
        if not message.from_user:
            return
        async with session_factory() as session:
            user, _ = await get_or_create_user(session, message.from_user.id)
        await ui.send_card(message.chat.id, build_tariffs_card(settings, user, "standard"))

    @r.message(Command("connect"))
    async def cmd_connect(message: Message) -> None:
        if not message.from_user:
            return
        async with session_factory() as session:
            sub = await sync_subscription_from_provisioning(session, provisioning, message.from_user.id)
        await ui.send_card(message.chat.id, build_connect_card(settings, sub, "overview"))

    @r.callback_query(F.data == "menu:home")
    async def cb_home(call: CallbackQuery, state: FSMContext) -> None:
        await state.clear()
        await call.answer()
        if not call.message or not call.from_user:
            return
        await _send_home(
            call.message.chat.id,
            call.from_user.id,
            username=call.from_user.username,
            first_name=call.from_user.first_name,
            edit_message_id=call.message.message_id,
        )

    @r.callback_query(F.data == "menu:tariffs")
    async def cb_tariffs(call: CallbackQuery) -> None:
        await call.answer()
        if not call.message or not call.from_user:
            return
        async with session_factory() as session:
            user, _ = await get_or_create_user(session, call.from_user.id)
        await ui.edit_card(call.message.chat.id, call.message.message_id, build_tariffs_card(settings, user, "standard"))

    @r.callback_query(F.data.startswith("tariffs:"))
    async def cb_tariffs_tab(call: CallbackQuery) -> None:
        await call.answer()
        if not call.message or not call.from_user or not call.data:
            return
        plan_group = call.data.split(":", 1)[1]
        async with session_factory() as session:
            user, _ = await get_or_create_user(session, call.from_user.id)
        await ui.edit_card(call.message.chat.id, call.message.message_id, build_tariffs_card(settings, user, plan_group, is_gift=False))

    @r.callback_query(F.data == "menu:gift")
    async def cb_gift(call: CallbackQuery) -> None:
        await call.answer()
        if not call.message or not call.from_user:
            return
        async with session_factory() as session:
            user, _ = await get_or_create_user(session, call.from_user.id)
        await ui.edit_card(call.message.chat.id, call.message.message_id, build_tariffs_card(settings, user, "standard", is_gift=True))

    @r.callback_query(F.data.startswith("gift_tab:"))
    async def cb_gift_tab(call: CallbackQuery) -> None:
        await call.answer()
        if not call.message or not call.from_user or not call.data:
            return
        plan_group = call.data.split(":", 1)[1]
        async with session_factory() as session:
            user, _ = await get_or_create_user(session, call.from_user.id)
        await ui.edit_card(call.message.chat.id, call.message.message_id, build_tariffs_card(settings, user, plan_group, is_gift=True))

    @r.callback_query(F.data == "menu:connect")
    async def cb_connect(call: CallbackQuery) -> None:
        await call.answer()
        if not call.message or not call.from_user:
            return
        async with session_factory() as session:
            sub = await sync_subscription_from_provisioning(session, provisioning, call.from_user.id)
        await ui.edit_card(call.message.chat.id, call.message.message_id, build_connect_card(settings, sub, "overview"))

    @r.callback_query(F.data.startswith("connect:"))
    async def cb_connect_os(call: CallbackQuery) -> None:
        await call.answer()
        if not call.message or not call.from_user or not call.data:
            return
        os_type = call.data.split(":", 1)[1]
        async with session_factory() as session:
            sub = await sync_subscription_from_provisioning(session, provisioning, call.from_user.id)
        await ui.edit_card(call.message.chat.id, call.message.message_id, build_connect_card(settings, sub, os_type))

    @r.callback_query(F.data == "menu:referral")
    async def cb_referral(call: CallbackQuery) -> None:
        await call.answer()
        if not call.message or not call.from_user:
            return
        async with session_factory() as session:
            stats = await get_referral_stats(session, call.from_user.id)
        card = build_referral_card(
            settings,
            call.from_user.id,
            stats["invited_count"],
            stats["rewarded_count"],
        )
        await ui.edit_card(call.message.chat.id, call.message.message_id, card)

    @r.callback_query(F.data == "trial:activate")
    async def cb_trial(call: CallbackQuery) -> None:
        if not call.message or not call.from_user:
            return
        async with session_factory() as session:
            ok, msg, sub = await activate_trial(session, provisioning, call.from_user.id)
        await call.answer(msg, show_alert=not ok)
        if ok and sub:
            await ui.edit_card(call.message.chat.id, call.message.message_id, build_connect_card(settings, sub, "overview"))

    @r.callback_query(F.data == "keys:rotate")
    async def confirm_rotation(call: CallbackQuery) -> None:
        await call.answer()
        if call.message:
            await ui.edit_card(call.message.chat.id, call.message.message_id, RichCard(
                heading="Заменить ключи?",
                paragraphs=["Старые ссылки перестанут работать. На каждом устройстве нужно будет снова импортировать ключ."],
                primary_buttons=[[RichButton("Заменить ключи", callback_data="keys:confirm", style="danger")]],
                secondary_buttons=[[RichButton("Отмена", callback_data="menu:connect")]],
            ))

    @r.callback_query(F.data == "keys:confirm")
    async def cb_rotate(call: CallbackQuery) -> None:
        if not call.message or not call.from_user:
            return
        async with session_factory() as session:
            ok, msg, sub = await rotate_user_keys(session, provisioning, call.from_user.id)
        await call.answer(msg, show_alert=True)
        if ok and sub:
            await ui.edit_card(call.message.chat.id, call.message.message_id, build_connect_card(settings, sub, "overview"))

    @r.callback_query(F.data == "promo:prompt")
    async def cb_promo_prompt(call: CallbackQuery, state: FSMContext) -> None:
        await call.answer()
        await state.set_state(UserStates.waiting_promo)
        if call.message:
            await call.message.answer("Введи промокод одним сообщением:")

    @r.message(UserStates.waiting_promo)
    async def handle_promo_text(message: Message, state: FSMContext) -> None:
        await state.clear()
        if not message.from_user or not message.text:
            return
        async with session_factory() as session:
            ok, msg, sub = await apply_bonus_promo_code(session, provisioning, message.text, message.from_user.id)
        await message.answer(msg)
        if ok and sub:
            await ui.send_card(message.chat.id, build_connect_card(settings, sub, "overview"))

    @r.callback_query(F.data.startswith("buy:") | F.data.startswith("gift_buy:"))
    async def cb_choose_tariff(call: CallbackQuery) -> None:
        await call.answer()
        if not call.message or not call.data:
            return
        is_gift = call.data.startswith("gift_buy:")
        code = call.data.split(":", 1)[1]
        tariff = get_tariff(code)
        if not tariff or tariff.plan == "trial" or (tariff.plan == "pro_personal" and not settings.pro_enabled):
            await call.message.answer("Тариф не найден.")
            return
        card = build_payment_methods_card(
            tariff_code=tariff.code,
            tariff_title=tariff.title,
            price_rub=tariff.price_rub,
            enabled_providers=payments.enabled_meta(),
            is_gift=is_gift,
        )
        await ui.edit_card(call.message.chat.id, call.message.message_id, card)

    @r.callback_query(F.data.startswith("pay:") | F.data.startswith("gift_pay:"))
    async def cb_pay(call: CallbackQuery) -> None:
        await call.answer()
        if not call.message or not call.from_user or not call.data:
            return
        parts = call.data.split(":")
        if len(parts) != 3:
            return
        is_gift = parts[0] == "gift_pay"
        provider_name, tariff_code = parts[1], parts[2]
        tariff = get_tariff(tariff_code)
        if not tariff or tariff.plan == "trial" or (tariff.plan == "pro_personal" and not settings.pro_enabled):
            await call.message.answer("Тариф не найден.")
            return

        try:
            provider = payments.get(provider_name)
        except KeyError:
            await call.message.answer("Платёжный метод не найден.")
            return
        if not provider.is_enabled:
            await call.message.answer("Этот способ оплаты сейчас отключён.")
            return

        async with session_factory() as session:
            user, _ = await get_or_create_user(session, call.from_user.id)
            order, err = await create_order(
                session,
                telegram_id=call.from_user.id,
                tariff=tariff,
                provider=provider_name,
                location=user.preferred_location,
                is_gift=is_gift,
            )
            if err or not order:
                await call.message.answer(err or "Не удалось создать заказ.")
                return

            desc = f"Verge VPN · {tariff.title}" + (" (подарок)" if is_gift else "")
            try:
                inv = await provider.create_invoice(order, desc)
            except Exception as exc:
                logger.exception("Invoice creation failed: %s", exc)
                await call.message.answer("Не удалось создать счёт. Попробуй другой способ оплаты.")
                return

            order.external_id = inv.external_id
            order.currency_amount = inv.currency_amount
            order.pay_url = inv.pay_url
            await session.commit()

        if provider_name == "stars" and inv.stars_amount:
            await call.bot.send_invoice(
                chat_id=call.message.chat.id,
                title=f"Verge VPN · {tariff.title}",
                description=desc,
                payload=order.order_id,
                provider_token="",
                currency="XTR",
                prices=[LabeledPrice(label=tariff.title, amount=inv.stars_amount)],
            )
            return

        buttons = []
        if inv.pay_url:
            buttons.append([RichButton(text="Перейти к оплате", url=inv.pay_url, style="success")])
        buttons.append([RichButton(text="Проверить оплату", callback_data=f"check_pay:{order.order_id}", style="primary")])
        await ui.send_card(
            call.message.chat.id,
            RichCard(
                heading="Счёт на оплату",
                paragraphs=["Оплати счёт по кнопке ниже. Если статус не обновился сам, нажми «Проверить оплату»."],
                table_rows=[
                    ("Заказ", order.order_id),
                    ("Тариф", tariff.title),
                    ("К оплате", inv.currency_amount),
                ],
                primary_buttons=buttons,
                secondary_buttons=[[RichButton(text="Назад", callback_data="menu:tariffs")]],
            ),
        )

    @r.callback_query(F.data.startswith("check_pay:"))
    async def cb_check_payment(call: CallbackQuery) -> None:
        if not call.message or not call.from_user or not call.data:
            return
        order_id = call.data.split(":", 1)[1]
        async with session_factory() as session:
            order = (await session.execute(select(Order).where(Order.order_id == order_id))).scalar_one_or_none()
            if not order:
                await call.answer("Заказ не найден.", show_alert=True)
                return
            if order.status == "paid":
                await call.answer("Оплата уже зачислена.", show_alert=True)
                return
            provider = payments.get(order.provider)
            status = await provider.check_status(order)
            if status != "paid":
                await call.answer("Оплата пока не подтверждена. Попробуй через минуту.", show_alert=True)
                return
            res = await fulfill_order_idempotent(session, provisioning, settings, order.order_id)

        await call.answer("Оплата подтверждена!", show_alert=False)
        if res.get("gift_code"):
            gift_link = f"https://t.me/{settings.bot_username}?start=gift_{res['gift_code']}"
            await call.message.answer(f"Подарочный сертификат готов. Перешли эту ссылку получателю:\n{gift_link}")
        elif res.get("subscription"):
            sub = res["subscription"]
            sent = await ui.send_card(call.message.chat.id, build_connect_card(settings, sub, "overview"))
            if sub.status == "provisioning" and sent.get("result", {}).get("message_id"):
                async with session_factory() as session:
                    row = await get_subscription_row(session, call.from_user.id)
                    if row:
                        row.provisioning_chat_id = call.message.chat.id
                        row.provisioning_message_id = int(sent["result"]["message_id"])
                        await session.commit()

    @r.pre_checkout_query()
    async def on_pre_checkout(query: PreCheckoutQuery) -> None:
        await query.answer(ok=True)

    @r.message(F.successful_payment)
    async def on_successful_payment(message: Message) -> None:
        if not message.from_user or not message.successful_payment:
            return
        sp = message.successful_payment
        order_id = sp.invoice_payload
        async with session_factory() as session:
            res = await fulfill_order_idempotent(
                session,
                provisioning,
                settings,
                order_id=order_id,
                external_id=sp.telegram_payment_charge_id,
            )
        if not res.get("ok"):
            await message.answer("Оплата получена, но заказ не найден. Напиши в поддержку.")
            return
        if res.get("gift_code"):
            gift_link = f"https://t.me/{settings.bot_username}?start=gift_{res['gift_code']}"
            await message.answer(f"Подарочный сертификат Verge готов. Отправь ссылку получателю:\n{gift_link}")
            return
        sub = res.get("subscription")
        if sub:
            sent = await ui.send_card(message.chat.id, build_connect_card(settings, sub, "overview"))
            if sub.status == "provisioning" and sent.get("result", {}).get("message_id"):
                async with session_factory() as session:
                    row = await get_subscription_row(session, message.from_user.id)
                    if row:
                        row.provisioning_chat_id = message.chat.id
                        row.provisioning_message_id = int(sent["result"]["message_id"])
                        await session.commit()
        if res.get("referrer_rewarded"):
            try:
                await message.bot.send_message(
                    int(res["referrer_rewarded"]),
                    f"Твой друг оплатил подписку Verge VPN. Тебе начислено +{settings.referral_bonus_days} дней.",
                )
            except Exception:
                pass

    return r
