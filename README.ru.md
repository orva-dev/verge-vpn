![Verge](assets/Cover-ru.jpg)

[English](README.md) · Русский · [Скачать](https://github.com/orva-dev/verge-vpn/releases/latest)

[![CI](https://github.com/orva-dev/verge-vpn/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/orva-dev/verge-vpn/actions/workflows/ci.yml) · [Apache 2.0](LICENSE) · [Изменения](CHANGELOG.md) · [Планы](ROADMAP.md)

# Verge

Verge подключает Mac или iPhone к вашему серверу. Ядро написано на C99, клиенты - на Swift. Чтобы проверить передачу данных и восстановление соединений, достаточно одного компьютера.

> Проект экспериментальный. Протокол и реализация криптографии собственные. Мы не заявляем о независимом аудите или гарантированной анонимности. Ссылка `verge://` содержит ключи доступа.

## Как начать

| Задача | Инструкция |
| --- | --- |
| Подключить Mac с Apple Silicon | [Скачать DMG](https://github.com/orva-dev/verge-vpn/releases/latest), открыть Verge и импортировать профиль |
| Поднять свой сервер | [Руководство для Ubuntu](docs/SELF_HOSTING.ru.md). Проверьте, свободен ли TCP 443, до запуска скрипта |
| Собрать клиент iOS | [Подпись приложения и VPN-расширения](docs/IOS_SIGNING.md) |
| Проверить ядро | Выполнить команды ниже на Linux или macOS |

Для развёртывания берите клиент и сервер из одного релиза. Для разработки используйте одну ревизию исходников.

## Проверка без VPS

Понадобятся Git, компилятор C99, Make и Python 3.11 или новее.

```sh
git clone https://github.com/orva-dev/verge-vpn.git
cd verge-vpn
make -C core host test
make -C core test-transport
```

Тест запускает два процесса Kestrel на локальном компьютере, создаёт временные ключи и проверяет ответ на 12 одновременных запросов. Затем он обрывает соединения и измеряет восстановление. [Как читать результаты](docs/VERIFICATION.md)

## Как проходит запрос

1. Клиент передаёт запрос локальному прокси Kestrel. В режиме TUN пакеты поступают через мост HEV.
2. Для защищённого маршрута Kestrel берёт готовое TCP-соединение из пула или открывает новое. Каждому потоку нужен отдельный туннель.
3. Сервер подключается к назначению напрямую или через настроенный SOCKS5. Правила раздельной маршрутизации могут отправлять трафик в обход туннеля.

## Для разработчиков

[Протокол](docs/PROTOCOL.md) · [Модель безопасности](docs/SECURITY.md) · [Обновления ядра Mac](docs/MACOS_ENGINE_UPDATES.ru.md)

[Участие в проекте](CONTRIBUTING.md) · [Сообщить об уязвимости](SECURITY.md) · [Бот и Mini App](README_BOT.md) · [Управление узлами](infra/DEPLOY_MONETIZATION.md)
