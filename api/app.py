from __future__ import annotations

import logging
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Any, Dict, List, Optional

from fastapi import Depends, FastAPI, Header, HTTPException, Request, status
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, JSONResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel
from sqlalchemy import desc, select

from bot.catalog import LOCATIONS, TARIFF_PLANS, get_tariff
from bot.config import Settings, get_settings
from bot.db import Order, create_engine_and_session, init_db
from bot.payments.registry import PaymentRegistry
from bot.provisioning import ProvisioningClient
from bot.security import InitDataError, validate_init_data
from bot.services import (
    activate_trial,
    apply_bonus_promo_code,
    create_order,
    fulfill_order_idempotent,
    get_or_create_user,
    get_referral_stats,
    get_subscription_row,
    rotate_user_keys,
    serialize_subscription,
    sync_subscription_from_provisioning,
)

logger = logging.getLogger(__name__)


class LocationUpdateIn(BaseModel):
    location: str


class TrialIn(BaseModel):
    location: str = "auto"


class CreateOrderIn(BaseModel):
    tariff_code: str
    provider: str = "stars"
    location: str = "auto"
    promo_code: Optional[str] = None
    is_gift: bool = False


class PromoIn(BaseModel):
    code: str


def create_app(
    settings: Optional[Settings] = None,
    session_factory: Any = None,
    provisioning: Optional[ProvisioningClient] = None,
    payments: Optional[PaymentRegistry] = None,
) -> FastAPI:
    cfg = settings or get_settings()
    engine = None
    if session_factory is None:
        engine, session_factory = create_engine_and_session(cfg.database_url)

    prov = provisioning or ProvisioningClient(
        base_url=cfg.provisioning_api_url,
        token=cfg.provisioning_api_token,
        mock_mode=cfg.mock_provisioning,
    )
    pay_reg = payments or PaymentRegistry(cfg)

    @asynccontextmanager
    async def lifespan(_app: FastAPI):
        if engine is not None:
            await init_db(engine)
        yield
        if engine is not None:
            await engine.dispose()

    app = FastAPI(title="Verge VPN Mini App API", version="1.0.0", lifespan=lifespan)
    app.add_middleware(
        CORSMiddleware,
        allow_origins=["*"],
        allow_credentials=False,
        allow_methods=["GET", "POST", "OPTIONS"],
        allow_headers=["*"],
    )

    async def get_tg_user(
        x_telegram_init_data: Optional[str] = Header(default=None, alias="X-Telegram-Init-Data"),
        authorization: Optional[str] = Header(default=None),
    ) -> Dict[str, Any]:
        raw = x_telegram_init_data
        if not raw and authorization and authorization.lower().startswith("tma "):
            raw = authorization[4:].strip()
        if not raw:
            if cfg.allow_dev_auth:
                return {"id": 100001, "username": "dev_user", "first_name": "Ваня"}
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Missing Telegram initData",
            )
        try:
            parsed = validate_init_data(raw, cfg.bot_token, max_age_seconds=cfg.init_data_max_age_seconds)
        except InitDataError as exc:
            raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail=str(exc)) from exc
        tg_user = parsed.get("user")
        if not isinstance(tg_user, dict) or "id" not in tg_user:
            raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Missing user in initData")
        return tg_user

    @app.get("/api/health")
    async def api_health() -> Dict[str, Any]:
        return {"ok": True, "service": "verge-vpn-api", "mock_provisioning": cfg.mock_provisioning}

    @app.get("/api/me")
    async def api_me(tg_user: Dict[str, Any] = Depends(get_tg_user)) -> Dict[str, Any]:
        tg_id = int(tg_user["id"])
        async with session_factory() as session:
            user, _ = await get_or_create_user(
                session,
                tg_id,
                username=tg_user.get("username"),
                first_name=tg_user.get("first_name"),
            )
            sub = await sync_subscription_from_provisioning(session, prov, tg_id)
            ref_stats = await get_referral_stats(session, tg_id)
            orders_rows = (
                await session.execute(
                    select(Order)
                    .where(Order.telegram_id == tg_id)
                    .order_by(desc(Order.created_at))
                    .limit(15)
                )
            ).scalars().all()

        return {
            "user": {
                "telegram_id": user.telegram_id,
                "username": user.username,
                "first_name": user.first_name or "Друг",
                "trial_used": user.trial_used,
                "preferred_location": user.preferred_location,
                "is_banned": user.is_banned,
            },
            "subscription": serialize_subscription(sub),
            "referral": {
                **ref_stats,
                "link": f"https://t.me/{cfg.bot_username}?start=ref_{user.telegram_id}",
                "bonus_days_per_friend": cfg.referral_bonus_days,
            },
            "orders": [
                {
                    "order_id": o.order_id,
                    "tariff_code": o.tariff_code,
                    "amount_rub": o.amount_rub,
                    "provider": o.provider,
                    "status": o.status,
                    "is_gift": o.is_gift,
                    "created_at": o.created_at.isoformat() if o.created_at else None,
                }
                for o in orders_rows
            ],
            "links": {
                "support_url": cfg.support_url,
                "macos_dmg_url": cfg.macos_dmg_url,
                "happ_appstore_url": cfg.happ_appstore_url,
                "v2raytun_android_url": cfg.v2raytun_android_url,
                "hiddify_windows_url": cfg.hiddify_windows_url,
                "ios_early_access_url": cfg.ios_early_access_url,
            },
        }

    @app.get("/api/tariffs")
    async def api_tariffs() -> Dict[str, Any]:
        return {
            "tariffs": [
                {
                    "code": t.code,
                    "plan": t.plan,
                    "title": t.title,
                    "duration_label": t.duration_label,
                    "duration_days": t.duration_days,
                    "price_rub": t.price_rub,
                    "device_limit": t.device_limit,
                    "discount_pct": t.discount_pct,
                    "is_best": t.is_best,
                    "subtitle": t.subtitle,
                }
                for t in TARIFF_PLANS if cfg.pro_enabled or t.plan != "pro_personal"
            ],
            "locations": LOCATIONS,
            "providers": pay_reg.enabled_meta(),
        }

    @app.post("/api/location")
    async def api_set_location(
        body: LocationUpdateIn,
        tg_user: Dict[str, Any] = Depends(get_tg_user),
    ) -> Dict[str, Any]:
        valid = {item["code"] for item in LOCATIONS}
        if body.location not in valid:
            raise HTTPException(status_code=400, detail="Неизвестная локация")
        tg_id = int(tg_user["id"])
        async with session_factory() as session:
            user, _ = await get_or_create_user(session, tg_id)
            user.preferred_location = body.location
            sub = await get_subscription_row(session, tg_id)
            if sub:
                sub.location = body.location
            await session.commit()
        return {"ok": True, "location": body.location}

    @app.post("/api/trial")
    async def api_trial(
        body: TrialIn,
        tg_user: Dict[str, Any] = Depends(get_tg_user),
    ) -> Dict[str, Any]:
        tg_id = int(tg_user["id"])
        async with session_factory() as session:
            ok, message, sub = await activate_trial(session, prov, tg_id, location=body.location)
        if not ok:
            raise HTTPException(status_code=400, detail=message)
        return {"ok": True, "message": message, "subscription": serialize_subscription(sub)}

    @app.post("/api/rotate")
    async def api_rotate(tg_user: Dict[str, Any] = Depends(get_tg_user)) -> Dict[str, Any]:
        tg_id = int(tg_user["id"])
        async with session_factory() as session:
            ok, message, sub = await rotate_user_keys(session, prov, tg_id)
        if not ok:
            raise HTTPException(status_code=400, detail=message)
        return {"ok": True, "message": message, "subscription": serialize_subscription(sub)}

    @app.post("/api/promo")
    async def api_promo(
        body: PromoIn,
        tg_user: Dict[str, Any] = Depends(get_tg_user),
    ) -> Dict[str, Any]:
        tg_id = int(tg_user["id"])
        async with session_factory() as session:
            ok, message, sub = await apply_bonus_promo_code(session, prov, body.code, tg_id)
        if not ok:
            raise HTTPException(status_code=400, detail=message)
        return {"ok": True, "message": message, "subscription": serialize_subscription(sub)}

    @app.post("/api/orders")
    async def api_create_order(
        body: CreateOrderIn,
        tg_user: Dict[str, Any] = Depends(get_tg_user),
    ) -> Dict[str, Any]:
        tariff = get_tariff(body.tariff_code)
        if not tariff or tariff.plan == "trial" or (tariff.plan == "pro_personal" and not cfg.pro_enabled):
            raise HTTPException(status_code=400, detail="Выбери платный тариф")
        try:
            provider = pay_reg.get(body.provider)
        except KeyError as exc:
            raise HTTPException(status_code=400, detail="Неизвестный способ оплаты") from exc
        if not provider.is_enabled:
            raise HTTPException(status_code=400, detail="Этот способ оплаты сейчас отключён")

        tg_id = int(tg_user["id"])
        async with session_factory() as session:
            order, err = await create_order(
                session,
                telegram_id=tg_id,
                tariff=tariff,
                provider=body.provider,
                location=body.location,
                promo_code=body.promo_code,
                is_gift=body.is_gift,
            )
            if err or not order:
                raise HTTPException(status_code=400, detail=err or "Не удалось создать заказ")

            desc = f"Verge VPN · {tariff.title}" + (" (подарок)" if body.is_gift else "")
            inv = await provider.create_invoice(order, desc)
            order.external_id = inv.external_id
            order.currency_amount = inv.currency_amount
            order.pay_url = inv.pay_url
            await session.commit()

        return {
            "ok": True,
            "order_id": order.order_id,
            "provider": order.provider,
            "amount_rub": order.amount_rub,
            "currency_amount": inv.currency_amount,
            "pay_url": inv.pay_url,
            "stars_amount": inv.stars_amount,
        }

    # --- Webhooks ---
    @app.post("/webhooks/cryptobot")
    async def webhook_cryptobot(request: Request) -> JSONResponse:
        raw_body = await request.body()
        headers = dict(request.headers)
        if not pay_reg.cryptobot.verify_webhook(raw_body, headers):
            raise HTTPException(status_code=403, detail="Invalid signature")
        data = await request.json()
        if data.get("update_type") == "invoice_paid":
            payload_obj = data.get("payload", {})
            order_id = str(payload_obj.get("payload", ""))
            ext_id = str(payload_obj.get("invoice_id", ""))
            if order_id:
                async with session_factory() as session:
                    res = await fulfill_order_idempotent(session, prov, cfg, order_id, external_id=ext_id)
                return JSONResponse({"ok": bool(res.get("ok"))})
        return JSONResponse({"ok": True})

    @app.post("/webhooks/card-sbp")
    async def webhook_card_sbp(request: Request) -> JSONResponse:
        raw_body = await request.body()
        headers = dict(request.headers)
        if not pay_reg.card_sbp.verify_webhook(raw_body, headers):
            raise HTTPException(status_code=403, detail="Invalid signature")
        data = await request.json()
        order_id = str(data.get("order_id", ""))
        ext_id = str(data.get("payment_id") or data.get("id") or "")
        st = str(data.get("status", "")).lower()
        if order_id and st in ("paid", "succeeded", "completed", "success"):
            async with session_factory() as session:
                res = await fulfill_order_idempotent(session, prov, cfg, order_id, external_id=ext_id)
            return JSONResponse({"ok": bool(res.get("ok"))})
        return JSONResponse({"ok": True})

    @app.get("/s/{token}")
    async def public_profile(token: str):
        import httpx
        import re
        from fastapi import Response
        if cfg.mock_provisioning or not re.fullmatch(r"[a-zA-Z0-9_-]{43}", token):
            raise HTTPException(404)
        async with httpx.AsyncClient(trust_env=False) as client:
            res = await client.get(cfg.provisioning_api_url.rstrip("/") + "/s/" + token)
        if res.status_code != 200:
            raise HTTPException(403)
        keep = {"profile-title", "profile-update-interval", "subscription-userinfo", "content-disposition"}
        return Response(res.content, media_type="text/plain", headers={
            **{k: v for k, v in res.headers.items() if k in keep}, "Cache-Control": "no-store"})

    @app.get("/import")
    async def open_client():
        from fastapi.responses import HTMLResponse
        return HTMLResponse("""<!doctype html><html lang="ru"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Verge VPN</title><style>body{font:18px system-ui;text-align:center;padding:20vh 1rem;background:#10151c;color:white}a:not([hidden]){display:inline-block;padding:16px 24px;border-radius:32px;background:#95f5bf;color:#102118;text-decoration:none}</style>
<h1>Verge VPN</h1><p>Открой приложение и подтверди импорт ключа.</p>
<a hidden>Открыть приложение</a><script>
const uri=decodeURIComponent(location.hash.slice(1)), a=document.querySelector('a');
history.replaceState(null,'','/import');
if (/^(verge|happ|v2raytun|hiddify):[/][/]/.test(uri)) {
 a.href=uri; a.hidden=false;
} else { a.remove();document.querySelector('p').textContent='Открой ссылку из бота заново.' }
</script></html>""", headers={"Referrer-Policy":"no-referrer","Cache-Control":"no-store"})

    # --- Static Mini App ---
    dist_dir = Path(cfg.webapp_dist_dir)
    if dist_dir.is_dir():
        assets_dir = dist_dir / "assets"
        if assets_dir.is_dir():
            app.mount("/assets", StaticFiles(directory=str(assets_dir)), name="assets")

        @app.get("/{full_path:path}")
        async def serve_spa(full_path: str):
            candidate = dist_dir / full_path
            if full_path and candidate.resolve().is_relative_to(dist_dir.resolve()) and candidate.is_file():
                return FileResponse(str(candidate))
            index_file = dist_dir / "index.html"
            if index_file.is_file():
                return FileResponse(str(index_file))
            raise HTTPException(status_code=404, detail="Mini App build not found")

    return app


app = create_app()
