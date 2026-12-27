from __future__ import annotations

import hashlib
import hmac
import json
import time
from typing import Any, Dict, Optional
from urllib.parse import parse_qsl


class InitDataError(ValueError):
    pass


def validate_init_data(
    init_data: str,
    bot_token: str,
    max_age_seconds: int = 86400,
    now_ts: Optional[int] = None,
) -> Dict[str, Any]:
    """Cryptographically verifies Telegram WebApp initData using HMAC-SHA256."""
    if not init_data or not bot_token:
        raise InitDataError("Missing initData or bot token")

    pairs = parse_qsl(init_data, keep_blank_values=True)
    data: Dict[str, str] = {}
    received_hash = ""
    for key, value in pairs:
        if key == "hash":
            received_hash = value
        else:
            data[key] = value

    if not received_hash:
        raise InitDataError("Missing hash in initData")

    data_check_string = "\n".join(f"{k}={v}" for k, v in sorted(data.items()))
    secret_key = hmac.new(b"WebAppData", bot_token.encode("utf-8"), hashlib.sha256).digest()
    expected_hash = hmac.new(
        secret_key,
        data_check_string.encode("utf-8"),
        hashlib.sha256,
    ).hexdigest()

    if not hmac.compare_digest(expected_hash, received_hash):
        raise InitDataError("Invalid initData signature")

    auth_date_raw = data.get("auth_date")
    if not auth_date_raw or not auth_date_raw.isdigit():
        raise InitDataError("Missing or invalid auth_date")

    auth_date = int(auth_date_raw)
    current_ts = int(now_ts if now_ts is not None else time.time())
    if max_age_seconds > 0 and (current_ts - auth_date) > max_age_seconds:
        raise InitDataError("initData expired")

    parsed: Dict[str, Any] = dict(data)
    if "user" in data:
        try:
            parsed["user"] = json.loads(data["user"])
        except json.JSONDecodeError as exc:
            raise InitDataError("Invalid user JSON in initData") from exc

    return parsed
