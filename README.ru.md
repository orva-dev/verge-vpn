![Verge](assets/Cover-ru.jpg)

[![CI](https://github.com/orva-dev/verge-vpn/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/orva-dev/verge-vpn/actions/workflows/ci.yml) · [Apache 2.0](LICENSE) · [Изменения](CHANGELOG.md) · [Планы](ROADMAP.md)

# Verge

VPN для собственного сервера. Клиенты на Swift, сетевое ядро на C99. На Mac можно направить трафик через системный прокси или виртуальный интерфейс TUN.

[**Скачать Verge 2.1.2 для Mac**](https://github.com/orva-dev/verge-vpn/releases/download/v2.1.2/Verge-2.1.2-macOS-arm64.dmg) · [Проверить SHA-256](CHANGELOG.md) · [English](README.md)

macOS 14+ · Apple Silicon · 8 МБ · Локальная подпись без нотарификации Apple

## Первый запуск

1. Перетащите Verge из DMG в «Программы».
2. Вставьте свою ссылку `verge://` и активируйте профиль. Если ссылки нет, [настройте сервер на Ubuntu](docs/SELF_HOSTING.ru.md).
3. Подключитесь. Для первой проверки оставьте дополнительный SOCKS5 выключенным.

> Экспериментальный протокол с собственной реализацией криптографии. Ссылка содержит закрытый ключ. Не публикуйте её в отчётах об ошибках. [Модель безопасности](docs/SECURITY.md)

## Проверка без VPS

Понадобятся Git, компилятор C99, Make и Python 3.11 или новее.

```sh
git clone https://github.com/orva-dev/verge-vpn.git
cd verge-vpn
make -C core host test
make -C core test-transport
```

Тест запускает два процесса Kestrel на локальном компьютере, создаёт временные ключи и проверяет ответ на 12 одновременных запросов. Затем он обрывает соединения и измеряет восстановление. [Как читать результаты](docs/VERIFICATION.md)

## Маршрут запроса

```mermaid
flowchart LR
  A["Приложение"] -->|TUN / proxy| B["Kestrel"]
  B -->|SABLE / TCP| C["Ваш сервер"]
  C --> D["Сайт"]
  C --> E["SOCKS5"] --> D
  B -. Прямой маршрут .-> D
```

Пунктир показывает трафик, который по правилам маршрутизации проходит мимо VPN. SOCKS5 на сервере подключается по желанию.

## Для разработчиков

[Протокол](docs/PROTOCOL.md) · [Модель безопасности](docs/SECURITY.md) · [Обновления ядра Mac](docs/MACOS_ENGINE_UPDATES.ru.md)

[Участие в проекте](CONTRIBUTING.md) · [Сообщить об уязвимости](SECURITY.md) · [Бот и Mini App](README_BOT.md) · [Управление узлами](infra/DEPLOY_MONETIZATION.md)

[Собрать для iPhone](docs/IOS_SIGNING.md) · [OpenWrt](openwrt) · [Проверка релизов](.github/workflows/release-integrity.yml)
