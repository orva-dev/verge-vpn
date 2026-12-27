# Промпт №1 - Telegram-бот + Mini App для продажи Verge VPN (Bot API 10.1+ Rich Messages)

Скопируй весь блок ниже и вставь в новый чат Antigravity / Claude Code (в рабочей папке `/Users/ivan/Documents/Antigravity/Verge` или в отдельной папке `verge-bot`).

---

```markdown
Ты - синьор fullstack-разработчик и продуктовый дизайнер. Тебе нужно с нуля создать и довести до рабочего состояния продакшн Telegram-бот + Telegram Mini App для монетизации **Verge VPN** (собственный C99-протокол `SABLE v1 / Kestrel v6` + резервный канал VLESS+REALITY для iPhone/Android/Windows).

## 1. Визуальный стандарт и новое оформление Telegram (ОБЯЗАТЕЛЬНО)

Используй современный формат оформления **Telegram Bot API 10.1–10.3 (Rich Messages)** и **Bot API 9.4+ Styled Buttons** - как в премиальных карточках Telegram с таблицей статуса и цветными пилюльными кнопками внутри одного сообщения:

1. **Rich Messages (`sendRichMessage` / `editMessageText` с `rich_message`):**
   - Сверху карточки - блок картинки `InputRichBlockPhoto` (готовые фирменные баннеры лежат в `/Users/ivan/Documents/Antigravity/Verge/assets/bot/`:
     - `verge_welcome_banner.png` - главный экран `/start`
     - `verge_tariffs_banner.png` - экран тарифов
     - `verge_connect_banner.png` - экран подключения устройств
     - `verge_bot_avatar.png` - аватар бота для BotFather).
   - Заголовок карточки - `InputRichBlockSectionHeading` (`level=1`): `Verge VPN` (с поддержкой `custom_emoji_id` из `.env`).
   - Описание - `InputRichBlockParagraph`.
   - Нативная таблица статуса прямо внутри карточки - `InputRichBlockTable` (`is_bordered=True`, 2 колонки):
     - Строка 1: `Подписка` | `🟢 Активна до DD.MM.YYYY` (или `⚪ Не активна · Триал 24 ч`)
     - Строка 2: `Тариф` | `Standard` / `Pro · Личный сервер` / `-`
     - Строка 3: `Устройства` | `{used} из {limit}`
   - Встроенные пилюльные кнопки - `InputRichBlockButtons` (с `style="success"` для зелёных CTA, `style="primary"` для акцента, default для вторичных, и опциональным `icon_custom_emoji_id` из `.env`):
     - Строка 1: `Открыть приложение Verge` (WebApp Mini App, светлый/primary стиль)
     - Строка 2: `Оформить подписку` / `Продлить подписку` (`style="success"`)
     - Строка 3: `Подключить` (`style="success"`)
   - Горизонтальный разделитель - `InputRichBlockDivider`
   - Вторичный блок кнопок (`InputRichBlockButtons`):
     - `Подарить` | `Пригласить друга`
     - `Поддержка`
2. **Обязательный Graceful Fallback:**
   - Сделай единый модуль `rich_ui.py`: сначала отправляет через Bot API 10.1+ `sendRichMessage` (нативные блоки + `InputRichBlockTable` + `InputRichBlockButtons`). Если версия `aiogram` или Telegram API вернула ошибку неподдерживаемого метода - автоматически падает в `sendPhoto` с красивым HTML-текстом + `InlineKeyboardMarkup` со `style="success"|"primary"|"danger"` (Bot API 9.4+). Никаких падений при запуске.
3. **Menu Button:** при старте бота автоматически настраивай синюю/зелёную кнопку меню слева от поля ввода (`setChatMenuButton` -> `MenuButtonWebApp` с названием `Verge VPN`), открывающую Mini App.

## 2. Фирменный стиль и тексты (бренд Verge - Liquid Glass Emerald)

- **Палитра Mini App (строго по `assets/icon-composer-kit/palette-and-guide.md`):**
  - Фон: `#050807` -> `#081E13` (глубокий обсидиан-изумруд)
  - Карточки (Liquid Glass): `rgba(18, 42, 29, 0.65)` + `backdrop-filter: blur(20px)` + тонкая обводка `rgba(105, 240, 168, 0.16)`
  - Основной акцент (Emerald): `#29B368` / `#69F0A8`
  - Дополнительные акценты (только для бейджей тарифов): Cobalt `#2589F5`, Solar Amber `#E09B24`
  - Никакого фиолетового неона, никакого визуального шума, тап-зоны `>= 44 px`, `font-variant-numeric: tabular-nums`, системный шрифт `-apple-system, SF Pro Display, Inter`, поддержка `Telegram.WebApp.HapticFeedback`, `BackButton` и `MainButton`.
- **Тон и тексты для пользователя (русский язык, без длинных тире, без воды и канцелярита):**
  - Главный экран `/start`:
    - Заголовок: `Verge VPN`
    - Текст: «Собственный протокол нового поколения на чистом C99 с маскировкой под TLS 1.3 - стабильно работает там, где обычные VPN отваливаются. Без логов, без сложных настроек и терминалов. Подключение в пару кликов.»
  - Экран тарифов:
    - **Триал 24 часа (0 ₽)** - 1 раз на аккаунт, проверка скорости без привязки карты.
    - **Standard (быстрый пул, до 25–30 человек на сервер, до 2 устройств):**
      - 1 месяц - `290 ₽`
      - 3 месяца - `790 ₽` (выгода 10%)
      - 6 месяцев - `1 490 ₽` (выгода 15%)
      - 12 месяцев - `2 690 ₽` (выгода 23%)
    - **Pro · Личный сервер (выделенный VPS только под тебя, авто-запуск за 60 сек, до 5 устройств, чистый IP для ИИ без капч):**
      - 1 месяц - `990 ₽`
      - 3 месяца - `2 690 ₽`
  - Экран подключения (автоподсказка по ОС):
    - **macOS:** кнопка скачать `Verge.dmg` + кнопка 1-клик импорта `verge://...` + короткая инструкция на 2 шага.
    - **iPhone / iPad:** кнопка `1. Установить Happ (App Store)` + кнопка `2. Подключить Verge в 1 клик` (диплинк добавления подписки `happ://add/...` + копирование URL подписки) + плашка про VIP Early Access нативного `Verge.ipa`.
    - **Android / Windows:** 1-клик импорт подписки (`v2raytun` / `hiddify`) + кнопка скопировать ссылку.

## 3. Telegram Mini App (встроенный в этот же репозиторий)

Сделай лёгкий, молниеносный Mini App (React + Vite + TypeScript или чистый модульный Preact/Tailwind, собираемый в статику и раздаваемый тем же FastAPI-бэкендом):
- Авторизация строго через криптографическую проверку `Telegram.WebApp.initData` (HMAC-SHA256 на бэкенде!).
- 4 вкладки в нижнем стеклянном Tab Bar:
  1. **Главная:** статус-кольцо / карточка подписки, таймер/дата истечения, счётчик устройств, выбор локации (Нидерланды / Германия / США / Авто), большая зелёная кнопка «Подключить» (с автоопределением устройства).
  2. **Тарифы:** переключатель `Standard` / `Pro (Личный сервер)`, карточки сроков с подсветкой самого выгодного (среднего) тарифа, кнопка «Активировать 24 ч бесплатно» (если ещё не брал триал), выбор способа оплаты.
  3. **Подарить / Бонусы:** покупка подарочного сертификата (генерируется ссылка `https://t.me/<bot>?start=gift_<code>`) + реферальная программа («Пригласи друга -> получи +7 дней после его первой оплаты», живой счётчик приглашённых).
  4. **Помощь / Профиль:** перевыпуск ключей (если ссылку кто-то узнал), история платежей, пошаговые карточки подключения под Mac/iPhone/Android/Windows, кнопка связи с поддержкой.

## 4. Модульная оплата (готово к работе с 1-го дня)

Реализуй чистый интерфейс `PaymentProvider` в `payments/` с тремя готовыми адаптерами (включаются/выключаются через `.env`):
1. **Telegram Stars (`XTR`)** - нативные инвойсы `sendInvoice` (`currency="XTR"`, `provider_token=""`), `pre_checkout_query`, `successful_payment`. Автоконвертация цены в Stars по курсу из `.env`.
2. **CryptoBot (`Crypto Pay API` - USDT / TON)** - создание инвойса, кнопка оплаты, обработка вебхука с проверкой подписи `crypto-pay-api-signature` + fallback-polling кнопкой «Проверить оплату».
3. **СБП / РФ-карты (адаптер `CardSbpProvider` с готовым шаблоном под Platega / Heleket / Lava / YooKassa)** - создание платёжной ссылки, приём вебхука с проверкой подписи, идемпотентное зачисление.

Обязательно:
- Идемпотентность по `order_id` (повторный вебхук никогда не продлевает подписку дважды).
- Автоматический статус «⏳ Разворачиваем ваш личный сервер (обычно 60–90 сек)...» для тарифа `Pro` с автообновлением карточки, как только сервер готов.
- Фоновый планировщик (`APScheduler` / asyncio task):
  - напоминание за 3 дня и за 24 часа до конца подписки с зелёной кнопкой «Продлить в 1 клик»;
  - авто-вызов `POST /v1/subscriptions/{telegram_id}/revoke` по истечении срока (+ 24 ч grace period для Pro).

## 5. Контракт интеграции с сервером выдачи ключей (`Verge Provisioning API v1`)

Бот и Mini App НЕ лезут по SSH на VPN-серверы напрямую - они общаются с серверным API (`PROVISIONING_API_URL`, заголовок `Authorization: Bearer <PROVISIONING_API_TOKEN>`). Также реализуй `MOCK_PROVISIONING=true` для локального тестирования без сервера!

Контракт API:
- `POST /v1/subscriptions`
  - Body: `{"telegram_id": int, "plan": "trial"|"standard"|"pro_personal", "duration_days": int, "device_limit": int, "location": "nl"|"de"|"us"|"auto", "idempotency_key": str}`
  - Response: `{"subscription_id": str, "status": "active"|"provisioning", "expires_at": ISO8601, "device_limit": int, "devices_used": int, "node_id": str, "node_location_ru": str, "verge_uri": str, "vless_sub_url": str, "vless_uri": str}`
- `GET /v1/subscriptions/{telegram_id}` -> возвращает актуальный объект подписки (или 404).
- `POST /v1/subscriptions/{telegram_id}/rotate` -> перевыпускает ключи и возвращает обновлённый объект.
- `POST /v1/subscriptions/{telegram_id}/revoke` -> отзывает доступ (200 OK).
- `GET /v1/nodes/health` -> список нод `[{"node_id", "location_ru", "plan", "active_users", "max_users", "status"}]`.

## 6. Админ-панель прямо в Telegram (`/admin`, доступна только `ADMIN_IDS` из `.env`)

- Сводка: выручка за сегодня / 7 дней / месяц, активные подписки (Trial / Standard / Pro), загрузка всех VPN-нод (`/v1/nodes/health`).
- Поиск пользователя по `telegram_id` или `@username` -> выдать дни вручную, перевыпустить ключ, заблокировать.
- Управление промокодами (создать промокод на % скидки или N бесплатных дней + лимит активаций).
- Безопасная рассылка по базе (с rate-limit 20 msg/sec и предпросмотром).

## 7. Стек, структура и проверка перед сдачей

- **Стек:** Python 3.12, `aiogram` (актуальная версия с поддержкой Bot API 9.4–10.3), `FastAPI` + `uvicorn`, `SQLAlchemy 2.0 (async)` + `SQLite` (с лёгким переключением на PostgreSQL через `DATABASE_URL`), `httpx`, `pydantic-settings`, React + Vite + TypeScript для `webapp/`.
- **Структура проекта:**
  - `bot/` (хендлеры, `rich_ui.py`, платежи, планировщик, админка)
  - `api/` (FastAPI: эндпоинты для Mini App + вебхуки платежей + статика `webapp/dist`)
  - `webapp/` (Telegram Mini App в стиле Verge Liquid Glass)
  - `assets/` (подхватывает картинки из `/Users/ivan/Documents/Antigravity/Verge/assets/bot/` с кэшированием `file_id` в БД, чтобы не перезаливать файлы при каждом `/start`)
  - `Dockerfile`, `docker-compose.yml`, `.env.example`, `README.md` (пошаговая настройка BotFather + запуск за 2 минуты).
- **Критерии приёмки:**
  1. Собери `webapp` (`npm run build`), проверь отсутствие TypeScript/lint ошибок.
  2. Напиши и прогони `pytest` (проверка валидации `initData`, идемпотентности оплат, триала, рефералки, подарочных кодов, fallback-рендера `rich_ui.py`, интеграции с mock provisioning API).
  3. Проверь, что все тексты на чистом русском языке, без длинных тире, без заглушек `Lorem ipsum` и без захардкоженных секретов.
```
