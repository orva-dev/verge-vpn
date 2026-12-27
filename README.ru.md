<p align="center">
  <img src="assets/readme-hero-ru.png" alt="Verge - Шифрованный C99-туннель без внешних зависимостей" width="100%" />
</p>

<p align="center">
  <a href="README.md"><img src="https://img.shields.io/badge/Language-English-1C2824?style=for-the-badge" alt="English Version" /></a>
  <a href="README.ru.md"><img src="https://img.shields.io/badge/Язык-Русский-29B368?style=for-the-badge" alt="Русская версия" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/Лицензия-Apache_2.0-2589F5?style=for-the-badge" alt="Лицензия Apache-2.0" /></a>
  <a href="https://github.com/orva-dev/verge-vpn/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/orva-dev/verge-vpn/ci.yml?branch=main&style=for-the-badge&label=CI" alt="Статус CI" /></a>
  <a href="https://github.com/orva-dev/verge-vpn/releases"><img src="https://img.shields.io/github/v/release/orva-dev/verge-vpn?style=for-the-badge&color=E09B24&label=Релиз" alt="Последний релиз" /></a>
</p>

<p align="center">
  <strong>Verge</strong> - открытый шифрованный туннельный стек на чистом C99 без внешних зависимостей (<strong>SABLE v1</strong> + <strong>Kestrel v6</strong>)<br/>
  с нативными клиентами для <strong>macOS</strong> и <strong>iOS</strong>, безопасным деплоем на VPS и поддержкой роутеров <strong>OpenWrt</strong>.
</p>

<p align="center">
  <a href="#подключите-свой-сервер-за-3-минуты"><strong>Свой сервер за 3 мин (verge://)</strong></a> &nbsp;·&nbsp;
  <a href="#ключевые-возможности">Возможности</a> &nbsp;·&nbsp;
  <a href="#архитектура">Архитектура</a> &nbsp;·&nbsp;
  <a href="#темы-liquid-glass-и-dmg">Темы и DMG</a> &nbsp;·&nbsp;
  <a href="#быстрый-старт">Сборка</a> &nbsp;·&nbsp;
  <a href="#бенчмарки-и-характеристики">Бенчмарки</a> &nbsp;·&nbsp;
  <a href="#документация">Документация</a>
</p>

**Для разработчиков** · [Бот и Mini App](README_BOT.md) · [Управление узлами](infra/DEPLOY_MONETIZATION.md) · [Проверки перед PR](CONTRIBUTING.md) · [Безопасность](SECURITY.md)

> Для тестирования используйте клиент и сервер из одного коммита. Ветка `main` содержит изменения протокола после v1.4.0. Ссылки `verge://` дают доступ к серверу. Храните их как пароли.

---

## Подключите свой сервер за 3 минуты

Xcode и ручная компиляция не нужны - скачайте готовый `.dmg` для Mac и подключите свой VPS одной ссылкой `verge://...`:

1. **Установите Verge на любой Ubuntu 22.04 / 24.04 VPS (открыт порт TCP 443):**
   ```bash
   git clone --branch v1.4.0 https://github.com/orva-dev/verge-vpn.git && cd verge-vpn && sudo ./server/deploy.sh
   ```
   Скрипт сам соберёт `kestrel-proxy`, сгенерирует X25519-ключи + PSK, включит TCP BBR, запустит сервис и выдаст готовую однострочную ссылку **`verge://...`**.
2. **Установите Verge на Mac:** скачайте **`Verge-v1.4.0-macOS-arm64.dmg`** в разделе [Releases](https://github.com/orva-dev/verge-vpn/releases), перетащите **Verge** в **Applications** и вставьте ссылку **`verge://...`** на экране приветствия.
3. **Подробный гайд:** [Свой сервер Verge за 3 минуты (`docs/SELF_HOSTING.ru.md`)](docs/SELF_HOSTING.ru.md) - включая настройку настоящего Decoy-сайта на Nginx и подключение резидентского SOCKS5 для ИИ.

> Хотите сначала просто посмотреть интерфейс без VPS? Скачайте **`Verge-Promo-v1.4.0-macOS-arm64.dmg`** из Releases и введите демо-ключ `VRG-DEMO-2026-KEY1`.

---

## Ключевые возможности

| Модуль | Как устроено |
| :--- | :--- |
| **Криптоядро на чистом C99** | X25519 (RFC 7748), ChaCha20-Poly1305 AEAD (RFC 8439), BLAKE2s-256 (RFC 7693) и HKDF-BLAKE2s (RFC 5869) написаны с нуля с constant-time примитивами и нулём внешних библиотек. Все алгоритмы проверены официальными RFC-векторами. |
| **Маскировка под TLS 1.3 и Decoy** | На TCP-443 1-RTT рукопожатие оборачивается в валидные пакеты TLS 1.3 `ClientHello`/`ServerHello` с $O(1)$ проверкой `probe_tag`. Активный пробинг и браузеры прозрачно проксируются байт-в-байт на реальный HTTPS-сайт (`Nginx`). |
| **0-RTT пул прогретых туннелей** | `Kestrel v6` держит в фоне готовые зашифрованные соединения и отправляет первый пакет приложения вместе с заголовком `0xFD` Fast CONNECT в одном кадре без лишнего RTT. |
| **L3 TUN для всех приложений + SNI** | Перехватывает трафик всех программ на macOS и iOS через `utun` (`hev-socks5-tunnel`) без FakeIP-отравления DNS. Извлекает TLS SNI и HTTP `Host` на лету для блокировки рекламы, умного разделения трафика (РФ напрямую) и цепочки личного SOCKS5 (`0xFC`). |
| **Подключение в 1 клик (`verge://`)** | `server/deploy.sh` выдаёт готовую ссылку `verge://...` с ключами вашего VPS - вставьте её в `Verge.app`, и всё заработает без пересборки. |
| **Нативные клиенты Apple** | SwiftUI + AppKit приложение для macOS (дуга Земли с проекциями Атлантики и Евразии, радиальный спидометр, тест скорости с честным 1-RTT пингом, иконка в Menu Bar, Retina `.dmg`) и iOS `NEPacketTunnelProvider` + Dynamic Island Live Activity с бюджетом памяти `<= 18 МБ` (лимит Jetsam 50 МБ). |
| **Роутеры OpenWrt** | Компактный бинарник `sabled` под `mips_24kc` (big-endian) в связке с `dnsmasq-full` `nftset` - выборочная маршрутизация доменов без многомегабайтных баз `geosite.dat` и `geoip.dat`. |

---

## Архитектура

```mermaid
flowchart LR
    Apps["Приложения macOS / iOS"] --> TUN["utun / hev-socks5-tunnel"]
    TUN --> Kestrel["Kestrel v6 Клиент (C99)<br/>SNI Sniff · AdBlock · 0-RTT Пул"]
    Kestrel -->|Локальные и РФ-домены| DirectLocal["Напрямую (физический NIC)"]
    Kestrel -->|TLS 1.3 Маскировка :443<br/>X25519 + ChaCha20-Poly1305| VPS["Kestrel v6 Сервер (VPS :443)<br/>O(1) probe_tag + Replay Guard"]
    Probe["Активный пробинг / Браузер"] --> VPS
    VPS -->|Неверный probe_tag| Decoy["Decoy HTTPS (Nginx 127.0.0.1:8443)"]
    VPS -->|Обычный зарубежный трафик| Internet["Прямой выход в интернет"]
    VPS -->|0xFC / ИИ и медиа-правила| Upstream["Пул резидентских SOCKS5 (US ISP / EU)"]
```

---

## Темы Liquid Glass и DMG

В Verge встроены три темы Apple Icon Composer (`.icon`) в стиле Liquid Glass - при переключении темы динамически меняется иконка в Dock, индикатор в Menu Bar macOS и альтернативная иконка на экране «Домой» iPhone. Для дистрибуции macOS собран Retina `.dmg`-установщик с градиентным фоном, стрелками переноса и кастомной иконкой тома.

<table>
  <tr>
    <td align="center" width="33%">
      <img src="macos/Resources/AppIcon_emerald.png" width="96" alt="Verge Изумруд" /><br/>
      <strong>Изумруд (Emerald)</strong><br/>
      <code>#69F0A8</code> · <code>#29B368</code> · <code>#177844</code>
    </td>
    <td align="center" width="33%">
      <img src="macos/Resources/AppIcon_cobalt.png" width="96" alt="Verge Космос" /><br/>
      <strong>Космос (Cobalt)</strong><br/>
      <code>#66D9FF</code> · <code>#2589F5</code> · <code>#134A9E</code>
    </td>
    <td align="center" width="33%">
      <img src="macos/Resources/AppIcon_amber.png" width="96" alt="Verge Янтарь" /><br/>
      <strong>Янтарь (Solar Amber)</strong><br/>
      <code>#FFD466</code> · <code>#E09B24</code> · <code>#8A560B</code>
    </td>
  </tr>
</table>

---

## Быстрый старт

### 1. Сборка и проверка C99-ядра (macOS / Linux)

```bash
# Сборка sabled и kestrel-proxy (-std=c99 -Wall -Wextra -Werror -O3)
make -C core host

# Прогон RFC 7693 / 8439 / 7748 векторов, E2E-рукопожатия, анти-реплея, decoy и бенчмарка
make -C core test

# Проверка под AddressSanitizer + UndefinedBehaviorSanitizer
make -C core test-san
```

### 2. Сборка приложения macOS и Retina DMG (без приватных ключей)

Оценить полный интерфейс можно за минуту через демо-сборку **Verge Promo** (демо-ключ доступа: `VRG-DEMO-2026-KEY1`):

```bash
./macos/build_apps.sh --promo-only
./macos/create_dmg.sh "build/Verge Promo.app" "dist/Verge-Promo-v1.4.0-macOS-arm64.dmg" "Verge Promo" "v1.4 · Demo" ru
open "dist/Verge-Promo-v1.4.0-macOS-arm64.dmg"
```

Сборка полного открытого клиента для своего VPS (`Verge.app` с ядром `kestrel-proxy`, без зашитых ключей):
```bash
./scripts/fetch_hev_tunnel.sh   # опционально: включает режим «Все приложения (TUN)»
./macos/build_apps.sh --open-live
./macos/create_dmg.sh "build/Verge.app" "dist/Verge-v1.4.0-macOS-arm64.dmg" "Verge" "v1.4" ru
```

<details>
<summary><strong>3. Деплой на свой Ubuntu 22.04 / 24.04 VPS и сборка боевого Verge.app</strong></summary>

#### На сервере VPS
```bash
git clone https://github.com/orva-dev/verge-vpn.git
cd verge-vpn
sudo ./server/deploy.sh
```
Скрипт `deploy.sh` соберёт `kestrel-proxy`, разложит списки доменов в `/etc/kestrel/`, сгенерирует свежие X25519-ключи и PSK (`chmod 600 /etc/kestrel/server.env`), включит TCP BBR и запустит `kestrel-proxy.service`. Для защиты от активного пробинга поднимите локальный HTTPS-сайт на `127.0.0.1:8443` по шаблону [`server/nginx-stream-sni.conf.example`](server/nginx-stream-sni.conf.example).

#### На Mac
```bash
# Опционально: собрать hev-socks5-tunnel из исходников для режима «Все приложения (TUN)»
./scripts/fetch_hev_tunnel.sh

# Создать локальный файл ключей (исключён из Git)
cp secrets/verge_live_keys.env.example secrets/verge_live_keys.env
# Указать PSK, SRV_PUB, CLI_PRIV, SERVER_IP и ACCESS_KEY_SHA256

# Собрать боевой Verge.app и упаковать в Retina DMG
./macos/build_apps.sh
./macos/create_dmg.sh "build/Verge.app" "dist/Verge-macOS-arm64.dmg" "Verge" "v1.3" ru
```

</details>

<details>
<summary><strong>4. Сборка iOS XCFrameworks и бинарника OpenWrt MIPS</strong></summary>

#### iOS (`NEPacketTunnelProvider`)
```bash
# Сборка KestrelCore.xcframework (-DKESTREL_IOS_EMBEDDED) + HevTunnel.xcframework
./ios-app/scripts/build_xcframework.sh

# Сборка готовых к подписи Verge-iOS.ipa и Verge-iOS-Simple.ipa (читает secrets/verge_live_keys.env)
./ios-app/scripts/build_ipa.sh
```

#### OpenWrt (`mips_24kc`, big-endian)
```bash
make -C core openwrt-mips OPENWRT_SDK=/path/to/openwrt-sdk-ath79-generic
```
Скрипты запуска и выборочной маршрутизации лежат в [`openwrt/sabled.init`](openwrt/sabled.init) и [`openwrt/setup-routing.sh`](openwrt/setup-routing.sh).

</details>

---

## Бенчмарки и характеристики

| Параметр | Значение | Комментарий |
| :--- | :--- | :--- |
| **Скорость In-Place AEAD** | `make -C core test` | Локальный замер на кадрах 1380 Б. Зависит от процессора и компилятора. |
| **Накладные расходы протокола** | **`26 Б`** (UDP) / **`31 Б`** (TCP-443) | На TCP включён 5-байтный заголовок записи TLS 1.3 `ApplicationData` |
| **Внешние зависимости (`core/`)** | **`0`** библиотек | Только стандартный POSIX `libc` и `pthreads` |
| **Профиль памяти iOS Extension** | **`<= 18 МБ`** RSS (цель) | `-DKESTREL_IOS_EMBEDDED`: пул 4 слота, до 128 соединений, стеки 64–96 КБ (лимит Jetsam 50 МБ) |
| **Проверка санитайзерами** | **0 ошибок / 0 warnings** | `-std=c99 -Wall -Wextra -Werror -fsanitize=address,undefined` в CI на Linux и macOS |

---

## Структура репозитория

```text
Verge/
├── .github/workflows/       # CI (Linux + macOS C99/ASan/SwiftUI/Gitleaks) и авторелиз DMG/Linux
├── core/                    # Чистый C99: криптоядро, протокол SABLE v1, Kestrel v6, sabled и RFC-тесты
├── macos/                   # Нативный клиент macOS (SwiftUI + AppKit), build_apps.sh и create_dmg.sh
├── ios-app/                 # Нативный клиент iOS (SwiftUI, NEPacketTunnelProvider, WidgetKit, Live Activity)
├── bot/ + api/              # Telegram-бот и API для Mini App
├── webapp/                  # Mini App на React и TypeScript
├── infra/                   # Оркестратор и агент узла
├── tests/                   # Тесты Python
├── server/                  # Скрипт deploy.sh для Ubuntu VPS, systemd-юниты, Nginx decoy и маршруты
├── openwrt/                 # procd init-скрипт, nftables-маршрутизация и шаблоны конфигов
├── scripts/                 # Сборка hev-socks5-tunnel из официальных исходников
├── secrets/                 # Шаблон локальных ключей (verge_live_keys.env.example - секреты вне Git)
├── assets/                  # Исходники 3 Liquid Glass иконок (.icon) и генератор Hero-баннеров
└── docs/                    # Спецификация протокола, модель безопасности, план iOS и гайд деплоя
```

---

## Документация

| Документ | Содержание |
| :--- | :--- |
| [Свой сервер за 3 минуты (`docs/SELF_HOSTING.ru.md`)](docs/SELF_HOSTING.ru.md) | Пошаговый деплой Ubuntu VPS, ссылка `verge://...`, Decoy-сайт на Nginx и резидентский SOCKS5 |
| [Спецификация протокола (`docs/PROTOCOL.md`)](docs/PROTOCOL.md) | Форматы пакетов, 1-RTT X25519-рукопожатие, маскировка TLS 1.3 и опкоды Kestrel v6 (`0xFD`, `0xFC`) |
| [Политика безопасности (`docs/SECURITY.md`)](docs/SECURITY.md) | Криптографическая модель, защита от активного пробинга, анти-реплей, защита от SSRF |
| [Архитектура iOS (`docs/IOS_APP_PLAN.md`)](docs/IOS_APP_PLAN.md) | Встраивание `libkestrel_ios.a` + `libhev-socks5-tunnel.a`, бюджет Jetsam, Dynamic Island и виджеты |
| [План CI/CD и деплоя (`docs/GITHUB_DEPLOY_PLAN.md`)](docs/GITHUB_DEPLOY_PLAN.md) | Правила нулевой утечки секретов, пайплайны GitHub Actions и чеклист релизов |

---

## Лицензия

Проект распространяется под лицензией [Apache License, Version 2.0](LICENSE).
