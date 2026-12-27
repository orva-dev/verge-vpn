from __future__ import annotations

import html
import json
import logging
import re
from copy import deepcopy
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

import httpx
from sqlalchemy import select

from bot.config import Settings
from bot.db import AssetCache

logger = logging.getLogger(__name__)


def decorated(text, icon):
    if not icon:
        return text
    return [{"type": "custom_emoji", "custom_emoji_id": icon, "alternative_text": "⭐"}, " " + text]


@dataclass
class RichButton:
    text: str
    callback_data: Optional[str] = None
    url: Optional[str] = None
    web_app_url: Optional[str] = None
    style: Optional[str] = None  # "success" | "primary" | "danger" | None
    icon_custom_emoji_id: Optional[str] = None

    def to_rich_dict(self) -> Dict[str, Any]:
        payload: Dict[str, Any] = {"text": self.text}
        if self.callback_data is not None:
            payload["callback_data"] = self.callback_data
        elif self.web_app_url is not None:
            payload["web_app"] = {"url": self.web_app_url}
        elif self.url is not None:
            payload["url"] = self.url
        if self.style:
            payload["style"] = self.style
        if self.icon_custom_emoji_id:
            payload["text"] = decorated(self.text, self.icon_custom_emoji_id)
        return payload

    def to_inline_dict(self, include_style: bool = True) -> Dict[str, Any]:
        payload = self.to_rich_dict()
        payload["text"] = self.text
        if self.icon_custom_emoji_id:
            payload["icon_custom_emoji_id"] = self.icon_custom_emoji_id
        if not include_style:
            payload.pop("style", None)
        return payload


@dataclass
class RichCard:
    heading: str
    paragraphs: List[str] = field(default_factory=list)
    table_rows: List[Tuple[str, str]] = field(default_factory=list)
    primary_buttons: List[List[RichButton]] = field(default_factory=list)
    secondary_buttons: List[List[RichButton]] = field(default_factory=list)
    banner_filename: Optional[str] = None
    heading_custom_emoji_id: Optional[str] = None
    divider_before_secondary: bool = True

    def build_rich_blocks(self, photo_ref: Optional[str] = None) -> List[Dict[str, Any]]:
        blocks = []
        if photo_ref:
            blocks.append({"type": "photo", "photo": {"type": "photo", "media": photo_ref}})
        blocks.append({"type": "heading", "size": 2,
                       "text": decorated(self.heading, self.heading_custom_emoji_id)})
        blocks.extend({"type": "paragraph", "text": p} for p in self.paragraphs if p)
        if self.table_rows:
            blocks.append({"type": "table", "is_compact": True, "is_striped": True,
                           "cells": [[{"text": k, "align": "left", "valign": "middle"},
                                      {"text": v, "align": "right", "valign": "middle"}]
                                     for k, v in self.table_rows]})
        for rows in (self.primary_buttons, self.secondary_buttons):
            if rows and rows is self.secondary_buttons and self.divider_before_secondary:
                blocks.append({"type": "divider"})
            for row in rows:
                blocks.append({"type": "buttons", "buttons": [b.to_rich_dict() for b in row]})
        return blocks

    def build_fallback_html(self) -> str:
        lines: List[str] = [f"<b>{html.escape(self.heading)}</b>"]
        for p in self.paragraphs:
            lines.append("")
            lines.append(html.escape(p))
        if self.table_rows:
            lines.append("")
            lines.append("<blockquote>")
            for key, val in self.table_rows:
                lines.append(f"<b>{html.escape(key)}:</b> {html.escape(val)}")
            lines.append("</blockquote>")
        return "\n".join(lines)

    def build_fallback_keyboard(self, include_style: bool = True) -> Dict[str, Any]:
        rows: List[List[Dict[str, Any]]] = []
        for row in self.primary_buttons:
            rows.append([btn.to_inline_dict(include_style=include_style) for btn in row])
        for row in self.secondary_buttons:
            rows.append([btn.to_inline_dict(include_style=include_style) for btn in row])
        return {"inline_keyboard": rows}


class RichUIRenderer:
    """
    Sends cards using Telegram Bot API 10.1-10.3 Rich Messages (`sendRichMessage` /
    `editMessageText` with `rich_message`), with graceful fallback to `sendPhoto` /
    `sendMessage` + Bot API 9.4+ styled InlineKeyboardMarkup.
    """

    def __init__(self, settings: Settings, session_factory: Any = None) -> None:
        self.settings = settings
        self.session_factory = session_factory
        self._rich_supported: bool = settings.use_rich_messages
        self._memory_file_cache: Dict[str, str] = {}

    def _api_url(self, method: str) -> str:
        base = self.settings.telegram_api_base.rstrip("/")
        return f"{base}/bot{self.settings.bot_token}/{method}"

    def _banner_path(self, filename: Optional[str]) -> Optional[Path]:
        if not filename:
            return None
        path = Path(self.settings.assets_dir) / filename
        return path if path.is_file() else None

    async def get_cached_file_id(self, asset_name: str) -> Optional[str]:
        if asset_name in self._memory_file_cache:
            return self._memory_file_cache[asset_name]
        if not self.session_factory:
            return None
        async with self.session_factory() as session:
            row = (
                await session.execute(select(AssetCache).where(AssetCache.asset_name == asset_name))
            ).scalar_one_or_none()
            if row:
                self._memory_file_cache[asset_name] = row.file_id
                return row.file_id
        return None

    async def set_cached_file_id(self, asset_name: str, file_id: str) -> None:
        self._memory_file_cache[asset_name] = file_id
        if not self.session_factory:
            return
        async with self.session_factory() as session:
            row = (
                await session.execute(select(AssetCache).where(AssetCache.asset_name == asset_name))
            ).scalar_one_or_none()
            if row:
                row.file_id = file_id
            else:
                session.add(AssetCache(asset_name=asset_name, file_id=file_id))
            await session.commit()

    def _extract_photo_file_id(self, result: Dict[str, Any]) -> Optional[str]:
        photos = result.get("photo")
        if isinstance(photos, list) and photos:
            return str(photos[-1].get("file_id"))
        rich = result.get("rich_message")
        if isinstance(rich, dict):
            for block in rich.get("blocks", []):
                if block.get("type") == "photo" and isinstance(block.get("photo"), list) and block["photo"]:
                    return str(block["photo"][-1].get("file_id"))
        return None

    async def send_card(self, chat_id, card, http_client=None):
        return await self._render(chat_id, None, card, http_client)

    async def edit_card(self, chat_id, message_id, card, http_client=None):
        return await self._render(chat_id, message_id, card, http_client)

    async def _render(self, chat_id, message_id, card, client):
        if client is None:
            async with httpx.AsyncClient(timeout=20) as client:
                return await self._render(chat_id, message_id, card, client)

        card = deepcopy(card)
        buttons = [b for row in card.primary_buttons + card.secondary_buttons for b in row]
        cached = await self.get_cached_file_id(card.banner_filename) if card.banner_filename else None
        path = self._banner_path(card.banner_filename)
        rich, styled = self._rich_supported, True
        caption = bool(cached or path) and len(card.build_fallback_html()) <= 1024
        for _ in range(9):
            editing = message_id is not None
            payload = {"chat_id": chat_id}
            if editing:
                payload["message_id"] = message_id
            upload = path if not cached and (rich or (caption and not editing)) else None
            if rich:
                method = "editMessageText" if editing else "sendRichMessage"
                mode = "rich_edit" if editing else "rich"
                ref = "attach://banner" if upload else cached
                payload["rich_message"] = {"blocks": card.build_rich_blocks(ref)}
            else:
                if editing:
                    method = "editMessageCaption" if caption else "editMessageText"
                    mode = "fallback_edit_caption" if caption else "fallback_edit_text"
                else:
                    method = "sendPhoto" if caption else "sendMessage"
                    mode = "fallback_styled" if styled else "fallback_plain"
                    if caption:
                        payload["photo"] = cached or "attach://banner"
                payload.update(parse_mode="HTML", reply_markup=card.build_fallback_keyboard(styled))
                payload["caption" if caption else "text"] = card.build_fallback_html()
            try:
                if upload:
                    data = {k: json.dumps(v, ensure_ascii=False) if isinstance(v, dict)
                            else str(v) for k, v in payload.items()}
                    with upload.open("rb") as fp:
                        response = await client.post(self._api_url(method), data=data,
                                                     files={"banner": (upload.name, fp, "image/png")})
                else:
                    response = await client.post(self._api_url(method), json=payload)
                res = response.json()
            except (httpx.HTTPError, ValueError) as exc:
                logger.error("Telegram %s %s", method, type(exc).__name__)
                return {"ok": False, "mode": "transport_error"}
            desc = str(res.get("description", ""))
            reason = desc.lower()
            code = res.get("error_code", response.status_code)
            if res.get("ok") or "message is not modified" in reason:
                result = res.get("result", {})
                logger.info("Telegram %s %s %s", method, code, mode)
                if upload and isinstance(result, dict):
                    fid = self._extract_photo_file_id(result)
                    if fid:
                        await self.set_cached_file_id(card.banner_filename, fid)
                return {"ok": True, "mode": mode, "result": result}
            safe = re.sub(r"\S*://\S+|[\w-]{24,}", "[hidden]", desc.replace(self.settings.bot_token, "***"))
            logger.warning("Telegram %s %s %.240r", method, code, safe)
            if code == 400 and "emoji" in reason and (
                    card.heading_custom_emoji_id or any(b.icon_custom_emoji_id for b in buttons)):
                card.heading_custom_emoji_id = None
                for b in buttons:
                    b.icon_custom_emoji_id = None
            elif code == 400 and "style" in reason and styled:
                styled = False
                for b in buttons:
                    b.style = None
            elif cached and path and code == 400 and ("file_id" in reason or "file identifier" in reason):
                cached = None
            elif rich and method == "sendRichMessage" and code == 404:
                self._rich_supported = rich = False
            elif rich and code == 400 and any(x in reason for x in
                    ("rich", "block", "message text is empty", "no text", "message content")):
                rich = False
            elif editing and code == 400 and caption and "caption" in reason:
                caption = rich = False
            elif editing and code == 400 and ("can't be edited" in reason or "message to edit not found" in reason or "there is no text" in reason):
                message_id = None
            else:
                return {"ok": False, "mode": "telegram_error", "error": res}
        return {"ok": False, "mode": "retry_limit"}
