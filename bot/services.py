from __future__ import annotations

import secrets
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional, Tuple

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from bot.catalog import (
    LOCATION_LABEL_BY_CODE,
    PLAN_LABEL_BY_CODE,
    TariffPlan,
    calculate_discount_price,
    get_tariff,
)
from bot.config import Settings
from bot.db import GiftCode, Order, PromoCode, PromoRedemption, Subscription, User, utcnow
from bot.provisioning import ProvisionedSubscription, ProvisioningClient


def _ensure_utc(dt: Optional[datetime]) -> Optional[datetime]:
    if dt is None:
        return None
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt


async def get_or_create_user(
    session: AsyncSession,
    telegram_id: int,
    username: Optional[str] = None,
    first_name: Optional[str] = None,
    referrer_id: Optional[int] = None,
) -> Tuple[User, bool]:
    result = await session.execute(select(User).where(User.telegram_id == telegram_id))
    user = result.scalar_one_or_none()
    if user:
        changed = False
        if username is not None and user.username != username:
            user.username = username
            changed = True
        if first_name is not None and user.first_name != first_name:
            user.first_name = first_name
            changed = True
        if changed:
            await session.commit()
            await session.refresh(user)
        return user, False

    valid_referrer = referrer_id if referrer_id and referrer_id != telegram_id else None
    user = User(
        telegram_id=telegram_id,
        username=username,
        first_name=first_name,
        referrer_id=valid_referrer,
    )
    session.add(user)
    await session.commit()
    await session.refresh(user)
    return user, True


async def get_subscription_row(session: AsyncSession, telegram_id: int) -> Optional[Subscription]:
    res = await session.execute(select(Subscription).where(Subscription.telegram_id == telegram_id))
    return res.scalar_one_or_none()


async def sync_subscription_from_provisioning(
    session: AsyncSession,
    provisioning: ProvisioningClient,
    telegram_id: int,
) -> Optional[Subscription]:
    sub = await get_subscription_row(session, telegram_id)
    if not sub:
        return None
    if sub.status == "provisioning" or (provisioning.mock_mode and sub.status == "active"):
        remote = await provisioning.get_subscription(telegram_id)
        if remote:
            sub.status = remote.status
            sub.expires_at = remote.expires_at
            sub.device_limit = remote.device_limit
            sub.devices_used = remote.devices_used
            sub.node_id = remote.node_id
            sub.node_location_ru = remote.node_location_ru
            sub.verge_uri = remote.verge_uri
            sub.vless_sub_url = remote.vless_sub_url
            sub.vless_uri = remote.vless_uri
            await session.commit()
            await session.refresh(sub)
    return sub


async def _save_provisioned(
    session: AsyncSession,
    telegram_id: int,
    plan: str,
    location: str,
    prov: ProvisionedSubscription,
) -> Subscription:
    sub = await get_subscription_row(session, telegram_id)
    if not sub:
        sub = Subscription(
            telegram_id=telegram_id,
            subscription_id=prov.subscription_id,
            plan=plan,
            status=prov.status,
            location=location,
            node_id=prov.node_id,
            node_location_ru=prov.node_location_ru,
            device_limit=prov.device_limit,
            devices_used=prov.devices_used,
            verge_uri=prov.verge_uri,
            vless_sub_url=prov.vless_sub_url,
            vless_uri=prov.vless_uri,
            expires_at=prov.expires_at,
            reminded_3d=False,
            reminded_24h=False,
            revoked_at=None,
        )
        session.add(sub)
    else:
        sub.subscription_id = prov.subscription_id
        # Upgrade or keep higher plan when active
        if plan == "pro_personal" or sub.plan == "trial" or sub.status in ("inactive", "revoked", "expired"):
            sub.plan = plan
        sub.status = prov.status
        sub.location = location
        sub.node_id = prov.node_id
        sub.node_location_ru = prov.node_location_ru
        sub.device_limit = max(sub.device_limit, prov.device_limit) if plan == "pro_personal" else prov.device_limit
        sub.devices_used = prov.devices_used
        sub.verge_uri = prov.verge_uri
        sub.vless_sub_url = prov.vless_sub_url
        sub.vless_uri = prov.vless_uri
        sub.expires_at = prov.expires_at
        sub.reminded_3d = False
        sub.reminded_24h = False
        sub.revoked_at = None
    await session.commit()
    await session.refresh(sub)
    return sub


async def activate_trial(
    session: AsyncSession,
    provisioning: ProvisioningClient,
    telegram_id: int,
    location: str = "auto",
) -> Tuple[bool, str, Optional[Subscription]]:
    user, _ = await get_or_create_user(session, telegram_id)
    if user.is_banned:
        return False, "Аккаунт заблокирован. Обратись в поддержку.", None
    if user.trial_used:
        return False, "Бесплатный триал 24 часа уже использован на этом аккаунте.", None

    sub = await get_subscription_row(session, telegram_id)
    now = utcnow()
    exp = _ensure_utc(sub.expires_at) if sub else None
    if sub and sub.status in ("active", "provisioning") and exp and exp > now:
        return False, "У тебя уже есть активная подписка.", sub

    loc = location if location in LOCATION_LABEL_BY_CODE else user.preferred_location
    prov = await provisioning.upsert_subscription(
        telegram_id=telegram_id,
        plan="trial",
        duration_days=1,
        device_limit=2,
        location=loc,
        idempotency_key=f"trial:{telegram_id}",
    )
    user.trial_used = True
    user.preferred_location = loc
    saved = await _save_provisioned(session, telegram_id, "trial", loc, prov)
    return True, "Триал на 24 часа активирован.", saved


async def validate_promo_code(
    session: AsyncSession,
    code: str,
    telegram_id: int,
) -> Tuple[Optional[PromoCode], Optional[str]]:
    clean = code.strip().upper()
    if not clean:
        return None, "Введи промокод."
    res = await session.execute(select(PromoCode).where(PromoCode.code == clean))
    promo = res.scalar_one_or_none()
    if not promo or not promo.is_active:
        return None, "Промокод не найден или уже отключён."
    if promo.used_count >= promo.max_uses:
        return None, "Лимит активаций этого промокода исчерпан."
    red = await session.execute(
        select(PromoRedemption).where(
            PromoRedemption.promo_id == promo.id,
            PromoRedemption.telegram_id == telegram_id,
        )
    )
    if red.scalar_one_or_none():
        return None, "Ты уже активировал этот промокод."
    return promo, None


async def apply_bonus_promo_code(
    session: AsyncSession,
    provisioning: ProvisioningClient,
    code: str,
    telegram_id: int,
) -> Tuple[bool, str, Optional[Subscription]]:
    promo, err = await validate_promo_code(session, code, telegram_id)
    if err or not promo:
        return False, err or "Ошибка промокода.", None
    if promo.bonus_days <= 0:
        return (
            True,
            f"Промокод {promo.code} даёт скидку {promo.discount_pct}%. Укажи его при оплате тарифа.",
            await get_subscription_row(session, telegram_id),
        )
    user, _ = await get_or_create_user(session, telegram_id)
    sub = await get_subscription_row(session, telegram_id)
    plan = sub.plan if sub and sub.plan in ("standard", "pro_personal") else "standard"
    limit = 5 if plan == "pro_personal" else 2
    prov = await provisioning.upsert_subscription(
        telegram_id=telegram_id,
        plan=plan,
        duration_days=promo.bonus_days,
        device_limit=limit,
        location=user.preferred_location,
        idempotency_key=f"promo:{promo.code}:{telegram_id}",
    )
    promo.used_count += 1
    session.add(PromoRedemption(promo_id=promo.id, telegram_id=telegram_id))
    saved = await _save_provisioned(session, telegram_id, plan, user.preferred_location, prov)
    return True, f"Промокод {promo.code} активирован: +{promo.bonus_days} дн.", saved


async def create_order(
    session: AsyncSession,
    telegram_id: int,
    tariff: TariffPlan,
    provider: str,
    location: str = "auto",
    promo_code: Optional[str] = None,
    is_gift: bool = False,
) -> Tuple[Optional[Order], Optional[str]]:
    final_price = tariff.price_rub
    applied_promo: Optional[str] = None
    if promo_code:
        promo, err = await validate_promo_code(session, promo_code, telegram_id)
        if err or not promo:
            return None, err or "Промокод не подошёл."
        if promo.discount_pct > 0:
            final_price = calculate_discount_price(tariff.price_rub, promo.discount_pct)
            applied_promo = promo.code

    loc = location if location in LOCATION_LABEL_BY_CODE else "auto"
    order_id = f"vg_{secrets.token_hex(6)}"
    order = Order(
        order_id=order_id,
        telegram_id=telegram_id,
        tariff_code=tariff.code,
        plan=tariff.plan,
        duration_days=tariff.duration_days,
        device_limit=tariff.device_limit,
        location=loc,
        provider=provider,
        amount_rub=final_price,
        promo_code=applied_promo,
        is_gift=is_gift,
        status="pending",
    )
    session.add(order)
    await session.commit()
    await session.refresh(order)
    return order, None


async def fulfill_order_idempotent(
    session: AsyncSession,
    provisioning: ProvisioningClient,
    settings: Settings,
    order_id: str,
    external_id: Optional[str] = None,
) -> Dict[str, Any]:
    """Idempotently fulfills a paid order: activates subscription OR creates gift code, plus referral bonus."""
    res = await session.execute(select(Order).where(Order.order_id == order_id))
    order = res.scalar_one_or_none()
    if not order:
        return {"ok": False, "reason": "order_not_found"}

    if order.status == "paid":
        sub = await get_subscription_row(session, order.telegram_id)
        gift_res = await session.execute(select(GiftCode).where(GiftCode.order_id == order.order_id))
        gift = gift_res.scalar_one_or_none()
        return {
            "ok": True,
            "already_paid": True,
            "order": order,
            "subscription": sub,
            "gift_code": gift.code if gift else None,
            "referrer_rewarded": None,
        }

    order.status = "paid"
    order.paid_at = utcnow()
    if external_id:
        order.external_id = external_id

    # Mark promo code redemption if used
    if order.promo_code:
        promo_res = await session.execute(select(PromoCode).where(PromoCode.code == order.promo_code))
        promo = promo_res.scalar_one_or_none()
        if promo:
            promo.used_count += 1
            exists = await session.execute(
                select(PromoRedemption).where(
                    PromoRedemption.promo_id == promo.id,
                    PromoRedemption.telegram_id == order.telegram_id,
                )
            )
            if not exists.scalar_one_or_none():
                session.add(PromoRedemption(promo_id=promo.id, telegram_id=order.telegram_id))

    await session.commit()

    gift_code_str: Optional[str] = None
    sub: Optional[Subscription] = None
    if order.is_gift:
        code = secrets.token_urlsafe(6).replace("-", "").replace("_", "").upper()[:8]
        gift = GiftCode(
            code=code,
            buyer_telegram_id=order.telegram_id,
            order_id=order.order_id,
            plan=order.plan,
            duration_days=order.duration_days,
            device_limit=order.device_limit,
        )
        session.add(gift)
        await session.commit()
        gift_code_str = code
    else:
        prov = await provisioning.upsert_subscription(
            telegram_id=order.telegram_id,
            plan=order.plan,
            duration_days=order.duration_days,
            device_limit=order.device_limit,
            location=order.location,
            idempotency_key=f"order:{order.order_id}",
        )
        sub = await _save_provisioned(session, order.telegram_id, order.plan, order.location, prov)

    # Referral bonus (+N days to referrer after first paid order of invited user)
    rewarded_referrer_id: Optional[int] = None
    buyer, _ = await get_or_create_user(session, order.telegram_id)
    if buyer.referrer_id and not buyer.referral_rewarded and order.amount_rub > 0:
        buyer.referral_rewarded = True
        rewarded_referrer_id = buyer.referrer_id
        ref_sub = await get_subscription_row(session, buyer.referrer_id)
        ref_plan = ref_sub.plan if ref_sub and ref_sub.plan in ("standard", "pro_personal") else "standard"
        ref_limit = 5 if ref_plan == "pro_personal" else 2
        ref_user, _ = await get_or_create_user(session, buyer.referrer_id)
        ref_prov = await provisioning.upsert_subscription(
            telegram_id=buyer.referrer_id,
            plan=ref_plan,
            duration_days=settings.referral_bonus_days,
            device_limit=ref_limit,
            location=ref_user.preferred_location,
            idempotency_key=f"ref_bonus:{buyer.telegram_id}",
        )
        await _save_provisioned(session, buyer.referrer_id, ref_plan, ref_user.preferred_location, ref_prov)
        await session.commit()

    return {
        "ok": True,
        "already_paid": False,
        "order": order,
        "subscription": sub,
        "gift_code": gift_code_str,
        "referrer_rewarded": rewarded_referrer_id,
    }


async def redeem_gift_code(
    session: AsyncSession,
    provisioning: ProvisioningClient,
    code: str,
    telegram_id: int,
) -> Tuple[bool, str, Optional[Subscription]]:
    clean = code.strip().upper()
    res = await session.execute(select(GiftCode).where(GiftCode.code == clean))
    gift = res.scalar_one_or_none()
    if not gift:
        return False, "Подарочный код не найден.", None
    if gift.redeemed_by is not None:
        return False, "Этот подарочный сертификат уже был активирован.", None

    user, _ = await get_or_create_user(session, telegram_id)
    prov = await provisioning.upsert_subscription(
        telegram_id=telegram_id,
        plan=gift.plan,
        duration_days=gift.duration_days,
        device_limit=gift.device_limit,
        location=user.preferred_location,
        idempotency_key=f"gift:{gift.code}",
    )
    gift.redeemed_by = telegram_id
    gift.redeemed_at = utcnow()
    saved = await _save_provisioned(session, telegram_id, gift.plan, user.preferred_location, prov)
    return (
        True,
        f"Сертификат активирован: {PLAN_LABEL_BY_CODE.get(gift.plan, gift.plan)} на {gift.duration_days} дн.",
        saved,
    )


async def rotate_user_keys(
    session: AsyncSession,
    provisioning: ProvisioningClient,
    telegram_id: int,
) -> Tuple[bool, str, Optional[Subscription]]:
    sub = await get_subscription_row(session, telegram_id)
    if not sub or sub.status not in ("active", "provisioning"):
        return False, "Активной подписки пока нет.", None
    prov = await provisioning.rotate_subscription(telegram_id)
    sub.verge_uri = prov.verge_uri
    sub.vless_sub_url = prov.vless_sub_url
    sub.vless_uri = prov.vless_uri
    sub.node_id = prov.node_id
    sub.node_location_ru = prov.node_location_ru
    await session.commit()
    await session.refresh(sub)
    return True, "Ключи перевыпущены. Старые ссылки больше не работают.", sub


async def grant_manual_days(
    session: AsyncSession,
    provisioning: ProvisioningClient,
    telegram_id: int,
    days: int,
    plan: str = "standard",
) -> Subscription:
    user, _ = await get_or_create_user(session, telegram_id)
    limit = 5 if plan == "pro_personal" else 2
    prov = await provisioning.upsert_subscription(
        telegram_id=telegram_id,
        plan=plan,
        duration_days=days,
        device_limit=limit,
        location=user.preferred_location,
        idempotency_key=f"admin:{telegram_id}:{secrets.token_hex(4)}",
    )
    return await _save_provisioned(session, telegram_id, plan, user.preferred_location, prov)


async def get_referral_stats(session: AsyncSession, telegram_id: int) -> Dict[str, Any]:
    total_q = await session.execute(
        select(func.count(User.id)).where(User.referrer_id == telegram_id)
    )
    rewarded_q = await session.execute(
        select(func.count(User.id)).where(
            User.referrer_id == telegram_id,
            User.referral_rewarded.is_(True),
        )
    )
    invited = int(total_q.scalar() or 0)
    rewarded = int(rewarded_q.scalar() or 0)
    return {
        "invited_count": invited,
        "rewarded_count": rewarded,
        "bonus_days_earned": rewarded * 7,
    }


async def get_admin_stats(session: AsyncSession) -> Dict[str, Any]:
    now = utcnow()
    today_start = now.replace(hour=0, minute=0, second=0, microsecond=0)
    week_start = now - timedelta(days=7)
    month_start = now - timedelta(days=30)

    async def _revenue_since(dt: datetime) -> int:
        q = await session.execute(
            select(func.coalesce(func.sum(Order.amount_rub), 0)).where(
                Order.status == "paid",
                Order.paid_at >= dt,
            )
        )
        return int(q.scalar() or 0)

    active_rows = await session.execute(
        select(Subscription.plan, func.count(Subscription.id))
        .where(Subscription.status.in_(("active", "provisioning")))
        .group_by(Subscription.plan)
    )
    by_plan = {"trial": 0, "standard": 0, "pro_personal": 0}
    for plan_name, cnt in active_rows.all():
        by_plan[str(plan_name)] = int(cnt)

    users_q = await session.execute(select(func.count(User.id)))
    return {
        "total_users": int(users_q.scalar() or 0),
        "revenue_today_rub": await _revenue_since(today_start),
        "revenue_7d_rub": await _revenue_since(week_start),
        "revenue_30d_rub": await _revenue_since(month_start),
        "active_trial": by_plan["trial"],
        "active_standard": by_plan["standard"],
        "active_pro": by_plan["pro_personal"],
    }


def serialize_subscription(sub: Optional[Subscription]) -> Dict[str, Any]:
    if not sub:
        return {
            "active": False,
            "status": "inactive",
            "plan": None,
            "plan_label": "-",
            "expires_at": None,
            "expires_label": None,
            "device_limit": 0,
            "devices_used": 0,
            "location": "auto",
            "node_id": None,
            "node_location_ru": None,
            "verge_uri": None,
            "vless_sub_url": None,
            "vless_uri": None,
        }
    exp = _ensure_utc(sub.expires_at)
    is_active = sub.status in ("active", "provisioning") and (exp is None or exp > utcnow())
    return {
        "active": is_active,
        "status": sub.status if is_active else "expired",
        "plan": sub.plan,
        "plan_label": PLAN_LABEL_BY_CODE.get(sub.plan, sub.plan),
        "expires_at": exp.isoformat() if exp else None,
        "expires_label": exp.strftime("%d.%m.%Y") if exp else None,
        "device_limit": sub.device_limit,
        "devices_used": sub.devices_used,
        "location": sub.location,
        "node_id": sub.node_id,
        "node_location_ru": sub.node_location_ru or LOCATION_LABEL_BY_CODE.get(sub.location, "Авто"),
        "verge_uri": sub.verge_uri if is_active else None,
        "vless_sub_url": sub.vless_sub_url if is_active else None,
        "vless_uri": sub.vless_uri if is_active else None,
    }


async def find_user_by_query(session: AsyncSession, query: str) -> Optional[User]:
    q = query.strip()
    if q.isdigit():
        res = await session.execute(select(User).where(User.telegram_id == int(q)))
        return res.scalar_one_or_none()
    uname = q.lstrip("@")
    res = await session.execute(select(User).where(func.lower(User.username) == uname.lower()))
    return res.scalar_one_or_none()
