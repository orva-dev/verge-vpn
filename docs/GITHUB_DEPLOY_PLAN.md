# План подготовки и деплоя проекта Verge на GitHub

Документ задаёт чистую структуру открытого монорепозитория **`verge-vpn`** (ядро Kestrel + протокол Verge v1 / SABLE v1 + нативное приложение macOS + iOS NetworkExtension + серверные конфиги + OpenWrt), правила **нулевой утечки секретов**, автоматизацию CI/CD через GitHub Actions и пошаговый чеклист публикации.

---

## 1. Целевая структура репозитория (`verge-vpn`)

```
Verge/
├── .github/
│   └── workflows/
│       ├── ci.yml                 # Сборка и тесты C99 (Linux + macOS, ASan/UBSan) + Swift build check + Gitleaks
│       └── release.yml            # Сборка релизов по тегу v*: Verge-Promo.dmg + kestrel-proxy-linux-x86_64
├── core/
│   ├── Makefile                   # Сборка sabled, kestrel-proxy, test_sable, test-san, openwrt-mips
│   ├── src/
│   │   ├── sable_crypto.h / .c    # X25519, ChaCha20-Poly1305, BLAKE2s, HKDF (pure C99)
│   │   ├── sable_proto.h / .c     # Verge v1 / SABLE v1 handshake, replay window, TLS 1.3 camouflage
│   │   ├── sable_cfg.h / .c       # Конфиг и hex-утилиты
│   │   ├── sable_tun.h / .c       # L3 TUN-слой для Linux / OpenWrt
│   │   ├── kestrel_ios.h          # C API для встраивания в iOS NEPacketTunnelProvider
│   │   ├── kestrel_proxy.c        # Kestrel v6: client + server proxy, 0-RTT pool, SNI sniff, SOCKS5 chain
│   │   └── main.c                 # L3 TUN-демон sabled (OpenWrt / Linux)
│   └── tests/
│       └── test_sable.c           # RFC 7693/8439/7748 векторы, E2E handshake, replay, decoy, benchmark
├── macos/
│   ├── Info.plist
│   ├── build_apps.sh              # Сборка Verge.app и Verge Promo.app (читает secrets из env/файла вне git)
│   ├── Sources/
│   │   ├── VergeApp.swift         # AppDelegate, Menu Bar (NSStatusItem), hide-to-tray
│   │   ├── KestrelEngine.swift    # Управление ядром, TUN, Speed Test, авто-пинг, Custom SOCKS5
│   │   ├── ContentView.swift      # 5 экранов, Hero-карточка сервера, онбординг, шорткаты, тосты
│   │   ├── MotionViews.swift      # 120fps Earth Arc, Speed Gauge, Ping Chart, Confetti, Sparkline
│   │   ├── LocalizationAndTheme.swift
│   │   └── FlagViews.swift
│   └── Resources/
│       ├── verge_tun_helper.sh    # Нативный TUN-хелпер (hev-socks5-tunnel daemon + чистый DNS)
│       ├── adblock.list           # База рекламных и трекинг-доменов
│       ├── earth_geo.png
│       ├── AppIcon.icns
│       └── AppIcon_{emerald,cobalt,amber}.png
├── ios-app/
│   ├── Sources/                   # SwiftUI iOS App + NEPacketTunnelProvider + WidgetKit / Live Activity
│   ├── Resources/                 # Ассеты и adblock.list
│   └── scripts/
│       └── build_xcframework.sh   # Сборка KestrelCore.xcframework + HevTunnel.xcframework
├── scripts/
│   └── fetch_hev_tunnel.sh        # Сборка hev-socks5-tunnel из официальных исходников
├── secrets/
│   └── verge_live_keys.env.example
├── server/
│   ├── kestrel-proxy.service.example
│   ├── sabled.service.example
│   ├── nginx-stream-sni.conf.example
│   ├── routes.conf.example        # Шаблон маршрутизации (us_isp, nl_tiktok, block) БЕЗ паролей
│   ├── adblock.list
│   ├── us_isp.list
│   ├── nl_tiktok.list
│   └── deploy.sh                  # Скрипт безопасного деплоя на Ubuntu VPS
├── openwrt/
│   ├── sabled.init
│   ├── setup-routing.sh
│   └── configs/
│       ├── client.conf.example
│       └── server.conf.example
├── assets/
│   └── icon-composer-kit/         # Исходники 3 Liquid Glass иконок (.icon)
├── docs/
│   ├── PROTOCOL.md                # Спецификация протокола Verge v1 (SABLE v1 + Kestrel v6)
│   ├── IOS_APP_PLAN.md            # План разработки iPhone-приложения
│   ├── GITHUB_DEPLOY_PLAN.md      # Этот документ
│   └── SECURITY.md                # Политика безопасности и криптографическая модель
├── .gitignore
├── LICENSE                        # Apache-2.0
└── README.md                      # Презентация, архитектура, быстрый старт, бенчмарки
```

> **Что НЕ попадает в Git (исключено через `.gitignore`):**
> - Все реальные ключи, пароли, IP-адреса и локальные конфиги (`secrets/*.env`, `live_config.json`, `routes.conf`, `custom_proxy.conf`, `server.env`).
> - Скомпилированные бинарники и фреймворки (`kestrel-proxy`, `sabled`, `test_sable`, `build/`, `dist/`, `hev-socks5-tunnel`, `*.xcframework`, `ios-app/third_party/`).

---

## 2. Критическая гигиена секретов (Zero-Leak Policy)

Перед публикацией в публичный репозиторий ни один реальный секрет не должен попасть в историю Git:

| Категория | Где хранится локально | Как устроено в репозитории |
|---|---|---|
| Ключи PSK / X25519 (`PSK`, `SRV_PUB`, `CLI_PRIV`) | `secrets/verge_live_keys.env`, `live_config.json` | В `.gitignore`; в репо только `secrets/verge_live_keys.env.example`; `build_apps.sh` читает `VERGE_KEYS_FILE` или env |
| IP-адрес и порт VPS | `live_config.json` (`server_ip`, `server_port`, `sni`) | Плейсхолдер `YOUR_SERVER_IP` в коде и RFC 5737 (`203.0.113.x`) в примерах |
| SHA-256 ключа доступа | `live_config.json` (`access_key_sha256`) | Читается из конфига в Live-сборке; в Promo-сборке работает встроенный демо-ключ |
| Креды SOCKS5-апстримов | `/etc/kestrel/routes.conf`, `custom_proxy.conf` | В репо только `routes.conf.example` с `USER PASS` |
| Локальные абсолютные пути разработчика | — | В коде используются только пути из `Bundle.main.url(forResource:)` |

### Автоматическая проверка перед `git push`
```bash
# Проверяет отсутствие реальных ключей, абсолютных путей и приватных конфигов в индексе Git
git grep -nE "BEGIN (RSA|EC|OPENSSH) PRIVATE KEY|/Users/|/home/" || echo "CLEAN"
gitleaks detect --source . --verbose
```

---

## 3. Автоматизация CI/CD (GitHub Actions)

### A. `.github/workflows/ci.yml` (на каждый push и PR)
1. **`core-linux` (`ubuntu-latest`):** сборка `sabled`, `kestrel-proxy`, `test_sable` с `-std=c99 -Wall -Wextra -Werror`, прогон ASan+UBSan (`make -C core test-san`), проверка синтаксиса всех shell-скриптов (`bash -n` / `sh -n`).
2. **`core-and-macos` (`macos-15` / arm64):** компиляция `kestrel-proxy` и `test_sable` + ASan/UBSan + сборка `Verge Promo.app` через `./macos/build_apps.sh --promo-only` без приватных ключей.
3. **`secret-scan`:** `gitleaks/gitleaks-action@v2` по всей истории коммитов.

### B. `.github/workflows/release.yml` (по тегу `v*`)
1. Собирает `kestrel-proxy-linux-x86_64` и `sabled-linux-x86_64` (`-O3 -flto`, stripped).
2. Собирает `Verge-Promo-macOS-arm64.dmg` на `macos-15` (и опционально `Verge-macOS-arm64.dmg`, если настроены GitHub Actions Secrets, с опциональной подписью `codesign` и нотаризацией `notarytool`).
3. Считает `SHA256SUMS.txt` и публикует GitHub Release.

---

## 4. Чеклист публикации

1. Прогнать `make -C core test`, `make -C core test-san`, `./macos/build_apps.sh --promo-only`, `bash -n`.
2. Убедиться, что `git status` не содержит `build/`, бинарников, `.xcframework` и файлов секретов.
3. Выполнить первый коммит в ветку `main`, запушить на GitHub и создать релизный тег `v1.3.0`.
4. Проверить зелёный статус всех джобов в GitHub Actions (`core-linux`, `core-and-macos`, `secret-scan`).
