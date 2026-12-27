import json
import httpx
from bot.rich_ui import RichButton, RichCard, RichUIRenderer, Settings


async def test_rich_edit_emoji_retry():
    card = RichCard("Verge", ["Текст"], [("Срок", "24 ч")],
                    [[RichButton("Оплатить", callback_data="pay", style="success", icon_custom_emoji_id="42")]],
                    [[RichButton("Назад", callback_data="back")]])
    assert card.build_rich_blocks("file")[0]["photo"]["media"] == "file"
    assert card.build_fallback_keyboard()["inline_keyboard"][0][0]["icon_custom_emoji_id"] == "42"
    seen = []

    def reply(req):
        blocks = json.loads(req.content)["rich_message"]["blocks"]
        assert [b["type"] for b in blocks] == ["heading","paragraph","table","buttons","divider","buttons"]
        assert blocks[2]["cells"][0][1]["text"] == "24 ч"
        btn = blocks[3]["buttons"][0]
        assert btn["style"] == "success"
        seen.append(btn["text"])
        if len(seen) == 1:
            return httpx.Response(400, json={"description": "invalid custom emoji", "error_code": 400})
        return httpx.Response(200, json={"ok": True})

    ui = RichUIRenderer(Settings(_env_file=None, BOT_TOKEN="test"))
    async with httpx.AsyncClient(transport=httpx.MockTransport(reply)) as client:
        assert (await ui.edit_card(1, 2, card, client))["mode"] == "rich_edit"
    assert seen[0][0]["type"] == "custom_emoji" and seen[1] == "Оплатить"


def test_cards_and_import():
    from datetime import datetime, timezone, timedelta
    from types import SimpleNamespace
    from bot.views import build_main_card, build_tariffs_card, build_payment_methods_card, build_connect_card
    from api.app import create_app
    from fastapi.testclient import TestClient
    cfg = Settings(_env_file=None, WEBAPP_URL="https://example.org", PRO_ENABLED=False)
    user = SimpleNamespace(trial_used=False)
    sub = SimpleNamespace(plan="standard", status="active", expires_at=datetime.now(timezone.utc)+timedelta(days=1),
                          device_limit=2, devices_used=0, node_location_ru="Нидерланды",
                          verge_uri="verge://example", vless_sub_url="https://example.org/s/example")
    main = build_main_card(cfg, user, sub)
    assert [row[0].style for row in main.primary_buttons] == ["primary","success","success"]
    assert "Продлить" in main.primary_buttons[1][0].text
    tariffs = build_tariffs_card(cfg, user)
    assert tariffs.primary_buttons[0][0].callback_data == "trial:activate"
    assert "pro_personal" not in str(tariffs.build_rich_blocks())
    pay = build_payment_methods_card("std_1m","Standard",290,[dict(id="stars",label="Stars")])
    assert pay.primary_buttons[0][0].callback_data == "pay:stars:std_1m"
    for os_type in ("macos", "ios", "android", "windows"):
        card = build_connect_card(cfg, sub, os_type)
        assert card.primary_buttons[1][0].url.startswith("https://example.org/import#")
        assert card.secondary_buttons[0][0].style == "danger"
    assert TestClient(create_app(cfg)).get("/import").status_code == 200
