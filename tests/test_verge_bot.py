from __future__ import annotations

import hashlib
import hmac
import json
import time
from typing import Any, Dict, Optional
from urllib.parse import urlencode

import httpx
import pytest

from bot.catalog import get_tariff
from bot.config import Settings
from bot.db import PromoCode, create_engine_and_session, init_db
from bot.provisioning import ProvisioningClient
from bot.rich_ui import RichButton, RichCard, RichUIRenderer
from bot.security import InitDataError, validate_init_data
from bot.services import (
    activate_trial,
    apply_bonus_promo_code,
    create_order,
    fulfill_order_idempotent,
    get_or_create_user,
    get_referral_stats,
    redeem_gift_code,
)


def _sign_init_data(bot_token: str, user_dict: Dict[str, Any], auth_date: Optional[int] = None) -> str:
    data = {
        "auth_date": str(int(auth_date if auth_date is not None else time.time())),
        "query_id": "AAHdF6IQAAAAAN0XohDhrOrc",
        "user": json.dumps(user_dict, separators=(",", ":"), ensure_ascii=False),
    }
    check = "\n".join(f"{k}={v}" for k, v in sorted(data.items()))
    secret = hmac.new(b"WebAppData", bot_token.encode("utf-8"), hashlib.sha256).digest()
    data["hash"] = hmac.new(secret, check.encode("utf-8"), hashlib.sha256).hexdigest()
    return urlencode(data)


def test_init_data_validation_ok_and_invalid():
    token = "123456:TEST_BOT_TOKEN"
    raw = _sign_init_data(token, {"id": 42, "first_name": "Ваня"})
    parsed = validate_init_data(raw, token)
    assert parsed["user"]["id"] == 42

    with pytest.raises(InitDataError):
        validate_init_data(raw, "999999:WRONG_TOKEN")

    expired = _sign_init_data(token, {"id": 42}, auth_date=int(time.time()) - 90000)
    with pytest.raises(InitDataError):
        validate_init_data(expired, token, max_age_seconds=86400)


@pytest.mark.asyncio
async def test_trial_once_and_mock_provisioning(tmp_path):
    engine, session_factory = create_engine_and_session(f"sqlite+aiosqlite:///{tmp_path}/t.db")
    await init_db(engine)
    prov = ProvisioningClient("http://mock", "tok", mock_mode=True)

    async with session_factory() as session:
        ok, _, sub = await activate_trial(session, prov, 101, location="nl")
        assert ok is True
        assert sub is not None
        assert sub.plan == "trial"
        assert sub.verge_uri and sub.verge_uri.startswith("verge://")

        ok2, msg2, _ = await activate_trial(session, prov, 101, location="nl")
        assert ok2 is False
        assert "уже использован" in msg2

    await engine.dispose()


@pytest.mark.asyncio
async def test_idempotent_payment_and_referral_bonus(tmp_path):
    settings = Settings(BOT_TOKEN="123:ABC", MOCK_PROVISIONING=True, REFERRAL_BONUS_DAYS=7)
    engine, session_factory = create_engine_and_session(f"sqlite+aiosqlite:///{tmp_path}/pay.db")
    await init_db(engine)
    prov = ProvisioningClient("http://mock", "tok", mock_mode=True)

    async with session_factory() as session:
        await get_or_create_user(session, 500, username="referrer")
        await get_or_create_user(session, 501, username="friend", referrer_id=500)

        tariff = get_tariff("std_1m")
        assert tariff is not None
        order, err = await create_order(session, 501, tariff, provider="stars")
        assert err is None and order is not None

        res1 = await fulfill_order_idempotent(session, prov, settings, order.order_id, external_id="ch_1")
        assert res1["ok"] is True
        assert res1["already_paid"] is False
        assert res1["referrer_rewarded"] == 500

        # Repeat webhook must be idempotent
        res2 = await fulfill_order_idempotent(session, prov, settings, order.order_id, external_id="ch_1")
        assert res2["ok"] is True
        assert res2["already_paid"] is True
        assert res2["referrer_rewarded"] is None

        ref_stats = await get_referral_stats(session, 500)
        assert ref_stats["invited_count"] == 1
        assert ref_stats["rewarded_count"] == 1

    await engine.dispose()


@pytest.mark.asyncio
async def test_gift_code_and_promo(tmp_path):
    settings = Settings(BOT_TOKEN="123:ABC", MOCK_PROVISIONING=True)
    engine, session_factory = create_engine_and_session(f"sqlite+aiosqlite:///{tmp_path}/gift.db")
    await init_db(engine)
    prov = ProvisioningClient("http://mock", "tok", mock_mode=True)

    async with session_factory() as session:
        tariff = get_tariff("std_3m")
        assert tariff is not None
        order, _ = await create_order(session, 700, tariff, provider="stars", is_gift=True)
        assert order is not None
        res = await fulfill_order_idempotent(session, prov, settings, order.order_id)
        code = res["gift_code"]
        assert code

        ok, _, sub = await redeem_gift_code(session, prov, code, 701)
        assert ok is True and sub is not None
        ok_again, _, _ = await redeem_gift_code(session, prov, code, 702)
        assert ok_again is False

        session.add(PromoCode(code="FREE7", discount_pct=0, bonus_days=7, max_uses=5))
        await session.commit()
        pok, _, _ = await apply_bonus_promo_code(session, prov, "FREE7", 701)
        assert pok is True

    await engine.dispose()


@pytest.mark.asyncio
async def test_rich_ui_graceful_fallback():
    calls = []

    def handler(request: httpx.Request) -> httpx.Response:
        method = request.url.path.rsplit("/", 1)[-1]
        calls.append(method)
        if method == "sendRichMessage":
            return httpx.Response(404, json={"ok": False, "error_code": 404, "description": "Not Found: method not found"})
        if method == "sendMessage":
            return httpx.Response(200, json={"ok": True, "result": {"message_id": 77}})
        return httpx.Response(200, json={"ok": True, "result": {"message_id": 78}})

    transport = httpx.MockTransport(handler)
    settings = Settings(BOT_TOKEN="123:ABC", USE_RICH_MESSAGES=True)
    ui = RichUIRenderer(settings=settings, session_factory=None)
    card = RichCard(
        heading="Verge VPN",
        paragraphs=["Описание"],
        table_rows=[("Подписка", "Активна")],
        primary_buttons=[[RichButton(text="Оформить", callback_data="menu:tariffs", style="success")]],
    )

    async with httpx.AsyncClient(transport=transport) as client:
        res = await ui.send_card(chat_id=12345, card=card, http_client=client)

    assert res["ok"] is True
    assert res["mode"] == "fallback_styled"
    assert calls == ["sendRichMessage", "sendMessage"]
