# Публикация Verge для macOS

1. Обновите версию и номер сборки в `macos/Info.plist`, затем внесите изменения в CHANGELOG.md.
2. Проверьте [CI](../.github/workflows/ci.yml) и [тесты транспорта](VERIFICATION.md).
3. Создайте тег `vX.Y.Z` для проверенного коммита. [Release](../.github/workflows/release.yml) сверит версию с Info.plist, проверит историю на секреты и соберёт приложение в режиме `--open-live`.
4. Проверьте единственный установщик для Apple Silicon на macOS 14 или новее. Сравните вывод `shasum -a 256 Verge-*-macOS-arm64.dmg` с SHA-256 в описании релиза.

Без сертификата Developer ID сборка получает локальную подпись. Нотарификация зависит от настроек Apple в GitHub Actions. Проверка целостности DMG не подтверждает нотарификацию.
