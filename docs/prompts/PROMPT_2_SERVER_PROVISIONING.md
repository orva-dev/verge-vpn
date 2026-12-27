# Промпт №2 - Серверная выдача ключей, мульти-юзер Verge, DPI-харднинг и авто-покупка VPS

Скопируй весь блок ниже и вставь во второй чат Antigravity / Claude Code (в рабочей папке `/Users/ivan/Documents/Antigravity/Verge`).

---

```markdown
Ты - синьор системный разработчик (C99 / Linux networking / DPI evasion) и DevOps-архитектор. Рабочая директория - существующий репозиторий `/Users/ivan/Documents/Antigravity/Verge`.

Твоя задача - подготовить серверную часть **Verge VPN** к реальной коммерческой монетизации:
1. Усилить C99-ядро (`sable_proto.c`, `kestrel_proxy.c`) против DPI/ТСПУ и добавить поддержку **мульти-юзера с горячей перезагрузкой**.
2. Настроить на VPN-нодах **двухпротокольный вход на порту TCP 443** (`nginx stream ssl_preread` -> `kestrel-proxy` для macOS/iOS Verge + `xray VLESS+REALITY` для iPhone/Android/Windows + реальный Decoy HTTPS).
3. Создать **Verge Provisioning & Auto-Scaling API** (управляющий сервис выдачи ключей, авто-шардинга по 25–30 клиентов на сервер и автоматической покупки/удаления личных VPS через API хостеров + `cloud-init`).

Сначала изучи существующий код:
- `core/src/sable_proto.c`, `core/src/sable_proto.h`, `core/src/kestrel_proxy.c`
- `server/deploy.sh`, `server/nginx-stream-sni.conf.example`, `server/kestrel-proxy.service.example`
- `docs/PROTOCOL.md`, `docs/SELF_HOSTING.ru.md`, `macos/Info.plist`

---

## Этап 1. Апгрейд C99-ядра Verge (DPI-харднинг + мульти-юзер + macOS deep-link)

### 1.1 Мульти-юзер на сервере (`core/src/kestrel_proxy.c`)
Сейчас сервер принимает ровно один `KESTREL_CLI_PUB`. Переделай на полноценный мульти-юзер с обратной совместимостью:
- Добавь поддержку файла клиентов `KESTREL_CLIENTS_FILE=/etc/kestrel/clients.conf` (формат строк: `<user_id> <cli_pub_64hex> <expires_unix> <max_conns>`, комментарии `#`, пустые строки игнорируются; если переменная не задана - работает старый режим с одним `KESTREL_CLI_PUB`).
- Храни клиентов в потокобезопасной таблице (под `pthread_rwlock_t` или RCU-подобным swap указателя), проверяй `expires_unix == 0 || now < expires_unix` и лимит активных соединений на пользователя.
- Добавь обработчик `SIGHUP`: перечитывает `/etc/kestrel/clients.conf` атомарно **без разрыва существующих активных туннелей** (новые подключения сразу видят добавленных/удалённых клиентов).
- Сохрани 0 внешних зависимостей, чистое C99, компиляцию с `-Wall -Wextra -Werror`.

### 1.2 Закрытие критических DPI-сигнатур (`core/src/sable_proto.c`, `core/src/kestrel_proxy.c`)
В текущем коде есть 5 явных маркеров для ТСПУ/DPI - исправь их, сохраняя протокольную совместимость между клиентом и сервером (и обнови тесты в `core/tests/test_sable.c`):
1. **Расширение TLS `0x0015` (RFC 7685 Padding):** убери шифротекст из `0x0015`! В реальном TLS 1.3 байты `0x0015` обязаны быть строго `0x00`. Перенеси `tail` (`enc_body + aead_tag + pad`) в расширение TLS 1.3 `pre_shared_key` (`0x0029`, поле `identity`, где в настоящем TLS 1.3 и так передаётся высокоэнтропийный шифрованный билет переменной длины), а `0x0015` заполняй только нулями (если нужен паддинг до 517 байт).
2. **Невалидный 16-байтный TLS 1.3 keepalive (`kestrel_proxy.c`):** в TLS 1.3 `ApplicationData` не может быть короче 17 байт (1B inner content type + 16B tag). Сделай keepalive-фрейм со случайным паддингом **32..256 байт** (с явным маркером/длиной внутри шифротекста, чтобы сервер молча его отбрасывал) и случайным джиттером интервала **18..45 сек** вместо фиксированных 20.0 сек.
3. **Реалистичный объём `ServerHello` (`sable_proto.c`):** после `ServerHello` + `ChangeCipherSpec` сервер сейчас шлёт всего 80–240 байт, тогда как настоящий TLS 1.3 сервер шлёт `EncryptedExtensions + Certificate + CertVerify + Finished` (1.8–4.5 КБ). Добавь после `RESP` случайный правдоподобный объём зашифрованных/шумовых записей `0x17 0x03 0x03` суммарно на **1800–3800 байт** (с указанием точной длины/флага внутри `RESP`, чтобы клиент аккуратно их пропускал), а в `ServerHello` выбирай `0x1301` (`TLS_AES_128_GCM_SHA256`) как большинство серверов.
4. **Живой отпечаток `ClientHello`:** добавь корректные GREASE-значения (в cipher suites, extensions, supported_groups, supported_versions) и современный набор расширений Chrome/Safari, чтобы у клиентов не было мёртвого статичного JA3.
5. **Осторожный старт пула + паддинг первых пакетов:** уменьши стартовый прогрев на десктопе до 3–4 соединений (ленивый догрев при нагрузке вместо залпа из 10 сокетов на старте) и добавь лёгкий случайный паддинг первых 3 пакетов потока (против детекта TLS-in-TLS).

### 1.3 Регистрация URL-схемы `verge://` на macOS
- Проверь `macos/Info.plist`: добавь `CFBundleURLTypes` со схемой `verge` (как уже сделано в `ios-app/Config/App-Info.plist`), чтобы кнопка «Открыть в Verge» в Telegram-боте открывала macOS-приложение и автоматически импортировала ключ.
- Обязательно прогони `make -C core test` и `make -C core test-san` (ASan + UBSan) - должно быть 0 ошибок и 0 warnings.

---

## Этап 2. Двухпротокольная VPN-нода (443: Verge + VLESS REALITY + Decoy) + `node-agent`

Создай папку `infra/node/`:
1. **`nginx-stream.conf.template`:** мультиплексирование публичного порта `TCP 443` через `ngx_stream_ssl_preread_module`:
   - `verge_sni` (и мобильные whitelist SNI при необходимости) -> `127.0.0.1:10443` (`kestrel-proxy`)
   - `reality_sni` -> `127.0.0.1:20443` (`xray` VLESS + REALITY + Vision)
   - `default` -> `127.0.0.1:8443` (реальный локальный Decoy HTTPS сайт на Nginx/Caddy с валидным сертификатом).
2. **`node-agent/` (минималистичный сервис на Python/FastAPI или Go, слушает строго локально или по mTLS/Bearer на приватном порту с IP-whitelist управляющего сервера):**
   - `POST /users` - добавляет пользователя сразу в оба стека:
     - записывает `<user_id> <cli_pub> <expires_unix> <max_conns>` в `/etc/kestrel/clients.conf` (атомарная запись через `tmp + rename`) и шлёт `kill -HUP $(pidof kestrel-proxy)`;
     - добавляет UUID пользователя в `xray` через локальный gRPC API (или атомарный reload конфига) и сохраняет в локальный state-файл (чтобы переживало ребут).
   - `DELETE /users/{user_id}` - удаляет пользователя из `clients.conf` (+ `SIGHUP`) и из `xray`.
   - `GET /health` - возвращает число активных пользователей, CPU/RAM, uptime, статус сервисов `kestrel-proxy` и `xray`.
3. **`cloud-init.yaml.template` и `install-node.sh`:**
   - Полностью автоматическая установка ноды на чистый Ubuntu 22.04/24.04 за 60–90 секунд:
     - установка `build-essential`, `nginx`, `xray-core`, `ufw` (открыть только 22, 80, 443 и порт `node-agent` только для IP оркестратора);
     - сборка `kestrel-proxy` из репы, генерация серверных ключей X25519 + PSK + REALITY x25519 keypair + shortId;
     - настройка BBR, `systemd`-юнитов (`kestrel-proxy`, `xray`, `verge-node-agent`, `nginx`);
     - автоматический callback-регистрация ноды в центральном оркестраторе (`POST /internal/nodes/register`) с передачей `server_ip`, `srv_pub`, `psk`, `reality_pub`, `reality_sid`, `agent_token`.

---

## Этап 3. Verge Provisioning & Auto-Scaling API (управляющий контроллер)

Создай папку `infra/orchestrator/` (Python 3.12 + FastAPI + async SQLAlchemy + SQLite/PostgreSQL):

### 3.1 Точный HTTP-контракт `Verge Provisioning API v1` (для интеграции с Telegram-ботом из Чата №1)
Авторизация: `Authorization: Bearer <PROVISIONING_API_TOKEN>`.

- **`POST /v1/subscriptions`**
  - Request: `{"telegram_id": int, "plan": "trial"|"standard"|"pro_personal", "duration_days": int, "device_limit": int, "location": "nl"|"de"|"us"|"auto", "idempotency_key": str}`
  - Логика для `trial` / `standard`:
    - Если подписка у `telegram_id` уже есть и активна -> продлевает `expires_at` на `duration_days` и обновляет `expires_unix` на ноде (идемпотентно по `idempotency_key`).
    - Если новая -> выбирает лучшую активную `standard`-ноду нужной локации с `active_users < MAX_USERS_PER_NODE` (по умолчанию `25`).
    - Генерирует клиенту свежую пару X25519 (`cli_priv`, `cli_pub`), UUID для VLESS и случайный `sub_token`.
    - Регистрирует клиента на выбранной ноде через `node-agent`.
    - Собирает `verge://...` (строго по формату из `docs/SELF_HOSTING.ru.md`) и `vless_sub_url = https://<SUB_DOMAIN>/s/<sub_token>`.
    - **Авто-шардинг:** если после добавления клиента заполненность пула выбранной локации `>= 85%` (или нет свободных слотов) и включён `AUTO_SCALE_ENABLED=true`, запускает в фоне автопокупку новой ноды через `CloudProvider` API + `cloud-init` (с защитой от гонки / двойного заказа через lock в БД!).
  - Логика для `pro_personal` (1 клиент = 1 выделенный личный VPS):
    - Если личный VPS уже создан -> просто продлевает `expires_at` на ноде.
    - Если новый -> сразу возвращает `status: "provisioning"` и в фоне через `CloudProvider` API создаёт отдельный VPS с `cloud-init`. Когда нода присылает callback `/internal/nodes/register` (через 60–90 сек), оркестратор автоматически активирует клиента, сохраняет `verge_uri` + `vless_sub_url` и опционально шлёт webhook уведомление в бота (`BOT_WEBHOOK_URL`) «Ваш личный сервер готов!».
  - Response: `{"subscription_id", "status", "expires_at", "device_limit", "devices_used", "node_id", "node_location_ru", "verge_uri", "vless_sub_url", "vless_uri"}`.

- **`GET /v1/subscriptions/{telegram_id}`** -> текущее состояние подписки и ссылки (404 если нет).
- **`POST /v1/subscriptions/{telegram_id}/rotate`** -> удаляет старые ключи на ноде, генерирует новую пару X25519 + новый UUID + новый `sub_token`, применяет на ноде, возвращает обновлённые ссылки.
- **`POST /v1/subscriptions/{telegram_id}/revoke`** -> немедленно отзывает ключи на ноде; если `plan == "pro_personal"`, помечает личный VPS к удалению через `PRO_GRACE_HOURS` (по умолчанию 24 ч) и удаляет через `CloudProvider.delete_server()`, чтобы не капал биллинг хостера.
- **`GET /v1/nodes/health`** -> сводка по всем нодам (статус, `active_users / max_users`, локация, режим `standard`/`pro_personal`).

### 3.2 Подписочный эндпоинт для iPhone / Android / Windows (`GET /s/{sub_token}`)
- Возвращает base64-подписку с валидным VLESS+REALITY конфигом (`vless://uuid@ip:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=...&fp=chrome&pbk=...&sid=...&type=tcp#Verge%20-%20Нидерланды`).
- Обязательно выставляет правильные HTTP-заголовки для **Happ / V2RayTun / Streisand / Hiddify**:
  - `Profile-Title: base64:VmVyZ2UgVlBO` (`Verge VPN`)
  - `Profile-Update-Interval: 12`
  - `Subscription-Userinfo: upload=0; download=0; total=0; expire=<unix_timestamp>`
  - `Content-Disposition: attachment; filename="verge.txt"`
- При истечении подписки возвращает 403 или пустой конфиг с пометкой «Подписка истекла - продлите в боте».

### 3.3 Модульный `CloudProvider` для авто-покупки и авто-удаления VPS
Сделай чистый абстрактный класс `CloudProvider` (`create_server(name, region, cloud_init) -> provider_server_id`, `delete_server(provider_server_id)`, `get_server(provider_server_id)`) и реализуй 3 адаптера (переключаются через `CLOUD_PROVIDER` в `.env`):
1. **`HetznerCloudProvider`** (Hetzner Cloud REST API v1 - `cpx11`/`cx22`, локации `fsn1`/`nbg1`/`hel1`/`ash`, передача `user_data`).
2. **`TimewebCloudProvider`** (Timeweb Cloud REST API v1 - удобен оплатой в рублях, есть локации NL/DE/PL/RU, передача `cloud_init`).
3. **`ManualStaticProvider`** (режим для старта с 0 ₽ на уже имеющемся 1 VPS без автопокупки новых - ручная регистрация нод через CLI/API).

---

## Этап 4. Безопасность, документация и тесты (обязательная проверка)

1. Никаких секретов, реальных IP или ключей в Git - всё строго в `.env` / `/etc/kestrel/` (`chmod 600`).
2. Прогони и подтверди зелёный статус:
   - `make -C core test` и `make -C core test-san` (C99 ядро: мульти-юзер, SIGHUP, новый TLS ClientHello/ServerHello, keepalive).
   - `pytest` для `infra/orchestrator` и `infra/node/node-agent` (создание/продление/ротация/отзыв подписки, авто-шардинг при 85%, сценарий Pro VPS + удаление по истечении, проверка `/s/{sub_token}` заголовков, идемпотентность).
3. Напиши краткий, понятный `infra/DEPLOY_MONETIZATION.md` на русском:
   - Как за 5 минут поднять первую ноду (`install-node.sh`) на текущем VPS (режим 0 ₽ вложений).
   - Как поднять `orchestrator` + подключить к Telegram-боту из Чата №1 (какие 2 переменные прописать в `.env`).
   - Как переключить `CLOUD_PROVIDER=timeweb` или `hetzner`, когда пойдёт поток клиентов.
```
