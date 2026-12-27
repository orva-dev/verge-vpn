# Verge VPN - Telegram-бот и Mini App

Продакшн-модуль монетизации **Verge VPN** (`SABLE v1 / Kestrel v6` + резервный `VLESS+REALITY`).

## Что внутри

- `bot/` - `aiogram`-бот с поддержкой **Bot API 10.1-10.3 Rich Messages** (`sendRichMessage`, таблицы статуса, пилюльные кнопки) и автоматическим graceful fallback на `sendPhoto` + `InlineKeyboardMarkup` со `style="success"|"primary"|"danger"`.
- `api/` - FastAPI-бэкенд с проверкой `Telegram.WebApp.initData` (HMAC-SHA256), вебхуками оплат и раздачей статики Mini App.
- `webapp/` - React + Vite + TypeScript Telegram Mini App в фирменном стиле **Liquid Glass Emerald**.
- `assets/bot/` - готовые баннеры и аватар (`verge_bot_avatar.png`) с кэшированием `file_id` в БД.

## Настройка в BotFather (2 минуты)

1. Открой `@BotFather` и создай/выбери бота.
2. Загрузи аватар: `/setuserpic` -> файл `assets/bot/verge_bot_avatar.png`.
3. Добавь команды (`/setcommands`):
   - `start - Главное меню Verge VPN`
   - `tariffs - Тарифы и оплата`
   - `connect - Подключить устройство`
   - `admin - Админ-панель`
4. Укажи домен Mini App (`/setdomain` или кнопка меню) - при старте бот сам вызывает `setChatMenuButton` (`Verge VPN`).
5. Скопируй `.env.example` в `.env`, впиши `BOT_TOKEN`, `BOT_USERNAME`, `WEBAPP_URL` и свой `ADMIN_IDS`.

## Запуск через Docker Compose

```bash
cp .env.example .env
docker compose up -d --build
```

- API + Mini App: `http://localhost:8000`
- Проверка здоровья: `http://localhost:8000/api/health`

## Локальный запуск без Docker

```bash
# 1. Сборка Mini App
cd webapp && npm install && npm run build && cd ..

# 2. Установка зависимостей Python
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt

# 3. Запуск API (в одном терминале)
uvicorn api.app:app --reload --port 8000

# 4. Запуск бота (во втором терминале)
python -m bot.main
```

## Переключение на боевой Provisioning API

В `.env` поставь:

```env
MOCK_PROVISIONING=false
PROVISIONING_API_URL=https://provisioning.your-domain.example
PROVISIONING_API_TOKEN=your-secret-bearer-token
```

## Платежи

- **Telegram Stars (`XTR`)** - включены по умолчанию (`STARS_ENABLED=true`).
- **CryptoBot (`Crypto Pay API`)** - укажи `CRYPTOBOT_ENABLED=true` и `CRYPTOBOT_TOKEN`. Вебхук: `/webhooks/cryptobot`.
- **СБП / Карты РФ** - шаблон адаптера `bot/payments/card_sbp.py` под Platega / Heleket / Lava / YooKassa. Вебхук: `/webhooks/card-sbp`.

## Тесты

```bash
pytest -q
```
