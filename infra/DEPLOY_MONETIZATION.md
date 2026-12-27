# Запуск Verge на одном VPS

Нужен чистый Ubuntu 22.04 или 24.04 amd64, SSH на 22, свободные 80/443, публичный IPv4 и A-запись домена Mini App на него без CDN. Установщик включает UFW. На действующем VPS сначала сделай снимок, проверь правила SSH и перенеси существующие сайты и ключи вручную. Установщик остановится при занятом 443 или существующей базе клиентов. Новый формат TCP требует одновременно обновить сервер, macOS и iOS. Старый способ указать один ключ через KESTREL_CLI_PUB сохранён.

Размести проект в /opt/verge с владельцем root. Нужны webapp/dist, assets/bot, bot, api, infra, core и requirements.txt. Проверь наличие dist после копирования - Git его игнорирует. Настройки ниже заполняй на сервере, доступ к файлам только root (0600). Для каждого секрета сгенерируй отдельное значение через `openssl rand -hex 32`. Не используй значения в угловых скобках буквально.

## Конфигурация

В /etc/verge-control.env запиши

```dotenv
PROVISIONING_API_TOKEN=<секрет API>
REGISTER_TOKEN=<секрет регистрации>
SUB_DOMAIN=<домен Mini App>
CLOUD_PROVIDER=manual
DEFAULT_REGION=nl
MAX_USERS_PER_NODE=25
AUTO_SCALE_ENABLED=false
PRO_GRACE_HOURS=24
```

В /etc/verge-node.env запиши

```dotenv
NODE_ID=pool-nl-01
REGION=nl
CONTROL_IP=<IPv4 VPS>
SERVER_IP=<тот же IPv4>
REGISTER_TOKEN=<секрет регистрации из verge-control.env>
SUB_DOMAIN=<домен Mini App>
VERGE_SNI=<имя для Kestrel>
REALITY_SNI=<отдельное имя HTTPS-сервера с TLS 1.3 и HTTP/2>
XRAY_VERSION=<тег версии с v>
XRAY_SHA256=<64 hex для Xray-linux-64.zip>
```

Три имени должны отличаться. Для REALITY выбирай доступную с VPS цель. Версию и SHA-256 архива проверь в [релизах Xray](https://github.com/XTLS/Xray-core/releases). Порт 9443 доступен только контроллеру. Агент использует TLS с привязкой к сертификату ноды и отдельный Bearer. Перевыпусти сертификат до истечения 730 дней.

В существующем .env сохрани BOT_TOKEN, BOT_USERNAME, ADMIN_IDS, платежи и базу бота. Выставь

```dotenv
WEBAPP_URL=https://<домен Mini App>
PROVISIONING_API_URL=http://127.0.0.1:9000
PROVISIONING_API_TOKEN=<секрет API из verge-control.env>
MOCK_PROVISIONING=false
ALLOW_DEV_AUTH=false
PRO_ENABLED=false
USE_RICH_MESSAGES=true
```

EMOJI_APP_ID, EMOJI_PAY_ID, EMOJI_CONNECT_ID, EMOJI_BRAND_ID и остальные EMOJI_* из .env.example необязательны. Нужны ID доступных боту custom emoji.

## Три команды из /opt/verge

```bash
sudo bash infra/install-control.sh
sudo bash infra/node/install-node.sh
sudo systemctl enable --now verge-api verge-bot
```

Проверь `systemctl is-active verge-orchestrator verge-node-agent kestrel-proxy xray nginx verge-api verge-bot`, затем /admin и триал на тестовом аккаунте. При ошибке смотри `journalctl -u verge-orchestrator -u verge-node-agent -u verge-bot -n 60`. Не запускай второй polling-процесс. Резервируй /etc/kestrel и базу бота в зашифрованном виде. В pool.db находятся ключи. Не публикуй /v1, 8000 и 9000.

## Облачные ноды

В ручном режиме дополнительных покупок нет. Для расширения сначала проверь лимиты расходов у провайдера. В /etc/verge-control.env добавь CLOUD_TOKEN и выбери один вариант.

- CLOUD_PROVIDER=hetzner, HC_TYPE и HC_LOCATION_DE=fsn1 или HC_LOCATION_US=ash. Проверь доступность тарифа и региона в аккаунте. Установи DEFAULT_REGION=de при отсутствии NL.
- CLOUD_PROVIDER=timeweb, TW_OS_ID и TW_PRESET_NL, TW_PRESET_DE для нужных регионов. Бери ID Ubuntu и тарифов с публичным IPv4 из своего аккаунта.

Перенеси CONTROL_IP, VERGE_SNI, REALITY_SNI, XRAY_VERSION и XRAY_SHA256 из настроек ноды. Собери только исходники узла через `tar --exclude=__pycache__ -czf /tmp/node.tar.gz core/Makefile core/src infra/node`. Размести архив по доступному нодам HTTPS-адресу BUNDLE_URL, укажи BUNDLE_SHA256 из `sha256sum /tmp/node.tar.gz`. Для автоматического HTTPS на новых VPS используются api.ipify.org, sslip.io и Let's Encrypt. Проверь доступность и лимиты этих сервисов.

AUTO_SCALE_ENABLED=true разрешает платные заказы Standard от 85%. PRO_ENABLED=true в .env открывает продажи Pro и отдельные платные заказы независимо от флага Standard. Перезапусти verge-orchestrator, verge-api и verge-bot. Не меняй провайдера или аккаунт с действующими облачными нодами без миграции. При зависшем ordering, booting или failed проверь биллинг и cloud-init у хостера до ручного повтора заказа. После отзыва Pro удаление запланировано через 24 часа.

Ограничения первой версии - один процесс контроллера и один агент на ноду. Для PostgreSQL поставь asyncpg и укажи POOL_DATABASE_URL=postgresql+asyncpg://... . Изменения клиентов перезапускают Xray и могут прерывать VLESS. Kestrel сохраняет открытые потоки до закрытия. Лимит Kestrel равен 16 TCP-соединениям на устройство. Подсчёта физических устройств пока нет, devices_used равен 0. Отключай продажи перед исчерпанием мест в ручном пуле.
