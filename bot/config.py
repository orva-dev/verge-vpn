from __future__ import annotations

from functools import lru_cache
from pathlib import Path
from typing import List, Optional

from pydantic import Field
from pydantic_settings import BaseSettings, SettingsConfigDict


BASE_DIR = Path(__file__).resolve().parent.parent


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=str(BASE_DIR / ".env"),
        env_file_encoding="utf-8",
        extra="ignore",
    )

    # Telegram Bot
    bot_token: str = Field(default="000000:TEST_TOKEN", alias="BOT_TOKEN")
    bot_username: str = Field(default="VergeVPNBot", alias="BOT_USERNAME")
    webapp_url: str = Field(default="https://localhost:8000", alias="WEBAPP_URL")
    support_url: str = Field(default="https://t.me/verge_support", alias="SUPPORT_URL")
    macos_dmg_url: str = Field(
        default="https://github.com/verge-vpn/verge/releases/latest/download/Verge.dmg",
        alias="MACOS_DMG_URL",
    )
    happ_appstore_url: str = Field(
        default="https://apps.apple.com/app/happ-proxy-utility/id6504287215",
        alias="HAPP_APPSTORE_URL",
    )
    v2raytun_android_url: str = Field(
        default="https://play.google.com/store/apps/details?id=com.v2raytun.android",
        alias="V2RAYTUN_ANDROID_URL",
    )
    hiddify_windows_url: str = Field(
        default="https://github.com/hiddify/hiddify-app/releases/latest",
        alias="HIDDIFY_WINDOWS_URL",
    )
    ios_early_access_url: str = Field(
        default="https://t.me/verge_support?text=Хочу%20VIP%20Early%20Access%20Verge.ipa",
        alias="IOS_EARLY_ACCESS_URL",
    )
    admin_ids: str = Field(default="", alias="ADMIN_IDS")
    webhook_base_url: str = Field(default="", alias="WEBHOOK_BASE_URL")
    use_rich_messages: bool = Field(default=True, alias="USE_RICH_MESSAGES")
    telegram_api_base: str = Field(default="https://api.telegram.org", alias="TELEGRAM_API_BASE")

    # Optional custom emoji IDs for Bot API 9.4+ / 10.1+
    emoji_brand_id: Optional[str] = Field(default=None, alias="EMOJI_BRAND_ID")
    emoji_app_id: Optional[str] = Field(default=None, alias="EMOJI_APP_ID")
    emoji_pay_id: Optional[str] = Field(default=None, alias="EMOJI_PAY_ID")
    emoji_connect_id: Optional[str] = Field(default=None, alias="EMOJI_CONNECT_ID")
    emoji_gift_id: Optional[str] = Field(default=None, alias="EMOJI_GIFT_ID")
    emoji_invite_id: Optional[str] = Field(default=None, alias="EMOJI_INVITE_ID")
    emoji_support_id: Optional[str] = Field(default=None, alias="EMOJI_SUPPORT_ID")

    # Database
    database_url: str = Field(default="sqlite+aiosqlite:///./verge_bot.db", alias="DATABASE_URL")

    # Provisioning API
    provisioning_api_url: str = Field(default="http://localhost:9000", alias="PROVISIONING_API_URL")
    provisioning_api_token: str = Field(default="dev-token", alias="PROVISIONING_API_TOKEN")
    pro_enabled: bool = Field(default=True, alias="PRO_ENABLED")
    mock_provisioning: bool = Field(default=True, alias="MOCK_PROVISIONING")

    # Payments: Telegram Stars
    stars_enabled: bool = Field(default=True, alias="STARS_ENABLED")
    rub_per_star: float = Field(default=1.7, alias="RUB_PER_STAR")

    # Payments: CryptoBot (Crypto Pay API)
    cryptobot_enabled: bool = Field(default=False, alias="CRYPTOBOT_ENABLED")
    cryptobot_token: str = Field(default="", alias="CRYPTOBOT_TOKEN")
    cryptobot_testnet: bool = Field(default=False, alias="CRYPTOBOT_TESTNET")
    cryptobot_asset: str = Field(default="USDT", alias="CRYPTOBOT_ASSET")
    rub_per_usd: float = Field(default=92.0, alias="RUB_PER_USD")

    # Payments: Card / SBP (Platega / Heleket / Lava / YooKassa template)
    card_sbp_enabled: bool = Field(default=False, alias="CARD_SBP_ENABLED")
    card_sbp_provider_name: str = Field(default="platega", alias="CARD_SBP_PROVIDER_NAME")
    card_sbp_api_url: str = Field(default="", alias="CARD_SBP_API_URL")
    card_sbp_api_key: str = Field(default="", alias="CARD_SBP_API_KEY")
    card_sbp_merchant_id: str = Field(default="", alias="CARD_SBP_MERCHANT_ID")
    card_sbp_webhook_secret: str = Field(default="", alias="CARD_SBP_WEBHOOK_SECRET")

    # Server
    api_host: str = Field(default="0.0.0.0", alias="API_HOST")
    api_port: int = Field(default=8000, alias="API_PORT")
    assets_dir: str = Field(default=str(BASE_DIR / "assets" / "bot"), alias="ASSETS_DIR")
    webapp_dist_dir: str = Field(default=str(BASE_DIR / "webapp" / "dist"), alias="WEBAPP_DIST_DIR")
    init_data_max_age_seconds: int = Field(default=86400, alias="INIT_DATA_MAX_AGE_SECONDS")
    allow_dev_auth: bool = Field(default=False, alias="ALLOW_DEV_AUTH")
    scheduler_interval_seconds: int = Field(default=300, alias="SCHEDULER_INTERVAL_SECONDS")
    pro_grace_hours: int = Field(default=24, alias="PRO_GRACE_HOURS")
    referral_bonus_days: int = Field(default=7, alias="REFERRAL_BONUS_DAYS")

    @property
    def admin_id_list(self) -> List[int]:
        result: List[int] = []
        for chunk in self.admin_ids.replace(" ", "").split(","):
            if chunk.isdigit():
                result.append(int(chunk))
        return result

    @property
    def cryptobot_base_url(self) -> str:
        if self.cryptobot_testnet:
            return "https://testnet-pay.crypt.bot/api"
        return "https://pay.crypt.bot/api"


@lru_cache(maxsize=1)
def get_settings() -> Settings:
    return Settings()
