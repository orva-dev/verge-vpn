# План разработки iOS-приложения Verge (iPhone)

Документ описывает продакшн-архитектуру, ограничения iOS (`NetworkExtension`, лимит памяти 50 МБ), UX/UI по стандарту Apple HIG и ЭКЗЭ (`375x812`, сетка `16 px`, тап-зоны `>= 44x44`), а также пошаговый план реализации нативного приложения **Verge для iPhone** на базе нашего C99-ядра **Kestrel v6** и протокола **Verge v1 (SABLE v1)**.

---

## 1. Ключевая архитектура iOS (без джейлбрейка и без внешних зависимостей)

На macOS `Verge.app` запускает `kestrel-proxy` и `hev-socks5-tunnel` как отдельные дочерние процессы. **На iOS `fork()` / `exec()` / `Process` запрещены системой.** Поэтому архитектура строится строго на официальной связке Apple `NetworkExtension`:

```
+-------------------------------------------------------------------+
|  Main App Process: Verge (SwiftUI, iOS 17+)                       |
|  - UI (4 вкладки + онбординг по ключу + 3 темы + RU/EN)           |
|  - Управление NEVPNManager / NETunnelProviderManager              |
|  - Настройка своего SOCKS5-прокси, Smart RU, AdBlock, DNS         |
|  - Запись конфига в App Group (group.io.verge.kestrel) + Keychain |
|  - Чтение телеметрии и живой скорости через IPC (sendProviderMsg) |
|  - Live Activity (Dynamic Island + экран блокировки) и Widgets    |
+-------------------------------+-----------------------------------+
                                | App Group + Keychain + IPC
                                v
+-------------------------------------------------------------------+
|  System Extension: VergePacketTunnel (NEPacketTunnelProvider)     |
|  ЖЕСТКИЙ ЛИМИТ ПАМЯТИ iOS JETSAM: 50 МБ (цель: держать <= 18 МБ)  |
|                                                                   |
|  [iOS utun fd (packetFlow)]                                       |
|        |                                                          |
|        v  (внутри одного процесса, без fork)                      |
|  [libhev-socks5-tunnel.a -> hev_socks5_tunnel_main_from_fd()]     |
|        |  127.0.0.1:10808 (SOCKS5)                                |
|        v                                                          |
|  [libkestrel.a -> kestrel_ios_start() / kestrel_ios_stop()]       |
|        |  TLS SNI / HTTP Host sniffing + AdBlock + Smart RU       |
|        |  -> РФ-домены напрямую (NWInterface / bind)              |
|        |  -> Зарубеж / AI -> Verge v1 (TLS 1.3 + X25519 + AEAD)   |
|        v                                                          |
|  [VPS 203.0.113.10:443] -> Direct / US ISP SOCKS5 / NL TikTok     |
+-------------------------------------------------------------------+
```

### Почему именно in-process `libkestrel.a` + `libhev-socks5-tunnel.a`
1. **Единая кодовая база C99:** наш `sable_crypto.c`, `sable_proto.c`, `kestrel_proxy.c` без единой внешней библиотеки собирается в статический `KestrelCore.xcframework` (`arm64-apple-ios` + `arm64-apple-ios-simulator`).
2. **Минимальный расход памяти:** `hev-socks5-tunnel` официально поддерживает встраивание как C-библиотека (`hev_socks5_tunnel_main_from_fd(config_str, config_len, tun_fd)`), передавая `utun` напрямую в локальный `kestrel_proxy` в том же адресном пространстве.
3. **Максимальная стабильность на мобильных сетях (Wi-Fi <-> LTE/5G):** при смене соты или переходе Wi-Fi -> 5G `NWPathMonitor` внутри `NEPacketTunnelProvider` мгновенно сбрасывает прогретый пул `kestrel_ios_reset_pool()`, не роняя сам VPN-туннель в системе.

---

## 2. Критические доработки ядра C99 под лимит памяти iOS (<= 18 МБ из 50 МБ)

На iOS система мгновенно убивает `NEPacketTunnelProvider` (Jetsam OOM), если RSS превышает **50 МБ**. Поэтому в `src/kestrel_proxy.c` добавляем профиль сборки `-DKESTREL_IOS_EMBEDDED`:

| Параметр | macOS / Linux сервер | iOS Extension (`-DKESTREL_IOS_EMBEDDED`) | Экономия RAM |
|---|---|---|---|
| `KESTREL_POOL_SIZE` | `10` (3 воркера) | `4` (1 воркер) | -60% сокетов в простое |
| `KESTREL_MAX_CONNS` | `512` | `128` | гарантированный потолок RSS |
| Размер стека потока (`pthread`) | `256 КБ` / `128 КБ` | `96 КБ` / `64 КБ` | -65% виртуальной памяти |
| `SO_RCVBUF` / `SO_SNDBUF` | `1 МБ` / `2 МБ` | `128 КБ` | -85% буферов ядра на поток |
| `KESTREL_BATCH_CHUNKS` | `4` (64 КБ на поток) | `2` (32 КБ на поток) | -50% heap на поток |
| Размер `adblock.list` | `1 015` доменов (~120 КБ) | `1 015` доменов (~120 КБ) | без изменений |
| `main()` | CLI точка входа | Отключена; экспорт C API `kestrel_ios_*` | чистая линковка в Swift |

### Чистый C-интерфейс для Swift (`src/kestrel_ios.h`)
```c
typedef struct {
    uint64_t tx_bytes;
    uint64_t rx_bytes;
    uint64_t vpn_conns;
    uint64_t direct_conns;
    uint64_t blocked_ads;
    int32_t  active_conns;
} kestrel_ios_stats_t;

int  kestrel_ios_start(const char *srv_host, uint16_t srv_port, const char *sni,
                       const char *psk_hex, const char *srv_pub_hex, const char *cli_priv_hex,
                       uint16_t socks_port, uint16_t http_port,
                       int split_ru, int adblock,
                       const char *adblock_file, const char *custom_proxy_file);
void kestrel_ios_reset_pool(void);     /* Вызывается при смене Wi-Fi <-> 5G */
void kestrel_ios_get_stats(kestrel_ios_stats_t *out);
void kestrel_ios_stop(void);
```

### Работа с `utun` и DNS внутри `NEPacketTunnelProvider`
- `NEPacketTunnelNetworkSettings`:
  - `tunnelRemoteAddress = "<YOUR_SERVER_IP>"`
  - `ipv4Settings`: адрес `198.18.0.1`, маска `255.254.0.0`, `includedRoutes = [.default()]`, `excludedRoutes = [<YOUR_SERVER_IP>/32, 1.1.1.1/32, 8.8.8.8/32, 192.168.0.0/16, 10.0.0.0/8, 172.16.0.0/12]`
  - `dnsSettings = NEDNSSettings(servers: ["1.1.1.1", "8.8.8.8"])` (чистый DNS без отравления FakeIP!)
  - `mtu = 1420` (оптимально для LTE/5G без фрагментации)
- Получение file descriptor `utun` для `hev-socks5-tunnel`: безопасное чтение `packetFlow` через KVC (`packetFlow.value(forKeyPath: "socket.fileDescriptor")`) с резервным чтением через `packetFlow.readPackets` -> локальный `socketpair(AF_UNIX, SOCK_DGRAM)` (на случай будущих изменений iOS SDK).
- **On-Demand VPN Rules:** автоматическое включение при подключении к публичным Wi-Fi и мгновенное переподключение при выходе из спящего режима.

---

## 3. UX/UI дизайн iPhone-приложения (Apple HIG + стандарт ЭКЗЭ)

Базовый фрейм проектирования: `375x812` (iPhone 13 Mini / 16 Pro scale), поля `16 px`, кратность `8`, все тап-зоны `>= 44x44 pt`, системный тактильный отклик (`UIImpactFeedbackGenerator` / `.sensoryFeedback`).

### Структура экранов и User Flow
1. **Онбординг по ключу доступа:**
   - Полноэкранный фон Земли, карточка ввода ключа ровно по центру с нашей Liquid Glass иконкой, кнопка вставки из буфера обмена, валидация SHA-256 -> экран «Доступ открыт» с конфетти и тактильным `.success` откликом -> системный запрос добавления VPN-профиля iOS (`saveToPreferences`).
2. **Главный экран (Home):**
   - Верхняя зона: живой статус (`Не подключён` / `Подключение…` / `Защита активна`) + компактная пилюля активного прокси (`US ISP`), крупный табличный таймер (`monospacedDigit`), отдача/загрузка со спарклайнами при подключении.
   - Центр: главная капсульная кнопка подключения (56 pt высота, концентрическая стеклянная рамка 76 pt, тактильный отклик `.medium` при нажатии и `.success` при установке туннеля).
   - Нижняя треть: живая дуга на глобусе (регион ~250 км -> США, Нью-Йорк) + карточка текущей локации с живым пингом.
3. **Нижний Tab Bar (4 вкладки, без перегруза):**
   - `Главная` | `Скорость` | `Функции` | `Настройки`
   - Внутри `Функции`: Умный режим (РФ напрямую), Свой SOCKS5-прокси поверх VPN (с кнопкой быстрой вставки из буфера!), Блокировка рекламы (живой счётчик), Чистый DNS (1.1.1.1), On-Demand (автоподключение в Wi-Fi).
   - Внутри `Настройки`: язык RU/EN, 3 темы (Изумруд / Космос / Янтарь) со **сменой иконки на рабочем столе iPhone** (`UIApplication.shared.setAlternateIconName`), регион на карте, копирование/смена ключа.
4. **Нативные фишки iOS (уровень *overperformance*):**
   - **Dynamic Island & Live Activity (`ActivityKit`):** компактный значок `V` + зелёная точка слева, таймер справа; при удержании - локация, пинг, статус US ISP и кнопка `Отключить`.
   - **Виджет на экран «Домой» и экран блокировки (`WidgetKit`):** статус защиты + 1-тап переключение через `AppIntents` (`ToggleVergeIntent`), работающее даже без открытия приложения.
   - **Кнопка в Пункте управления (Control Center, iOS 18+):** `ControlWidgetToggle` для мгновенного включения Verge свайпом сверху вниз.
   - **Liquid Glass иконки:** используем те же готовые `.icon`-файлы (`verge-emerald.icon`, `verge-cobalt.icon`, `verge-amber.icon`) - в Xcode 26 / iOS 26 они подхватываются нативно!

---

## 4. Подпись, распространение и нюансы App Store

| Вариант дистрибуции | Стоимость | Лимиты и плюсы | Когда выбирать |
|---|---|---|---|
| **TestFlight (Apple Developer)** | \$99/год | До 100 внутренних и 10 000 внешних тестеров, сборки живут 90 дней, полная поддержка `NetworkExtension` и `App Groups` | **Рекомендуемый вариант** для себя, друзей и закрытого релиза |
| **Ad-Hoc / Direct IPA (Developer)** | \$99/год | Установка до 100 зарегистрированных iPhone по кабелю/OTA, без ревью App Store | Максимальная приватность, 0 рисков блокировки в RU App Store |
| **App Store (мировой, кроме РФ)** | \$99/год | Публичный релиз; в RU App Store VPN-приложения под жёсткими ограничениями, поэтому релиз - на международные регионы + TestFlight | Для публичного запуска продукта |
| **Бесплатный Apple ID (Xcode)** | 0 ₽ | **Ограничение:** бесплатный профиль НЕ выдаёт entitlement `com.apple.developer.networking.networkextension` (для `NEPacketTunnelProvider` нужен платный Apple Developer аккаунт!) | Только для UI-прототипа и симулятора |

> **Важно заранее:** Apple не даёт capability `Network Extension (Packet Tunnel)` на бесплатном Personal Team - для запуска реального системного VPN на физическом iPhone нужен Apple Developer Program (\$99/год) или корпоративный/общий сертификат с правом `networkextension`.

---

## 5. Пошаговый план разработки iPhone-версии (4 спринта)

### Спринт 1 - Кросс-компиляция ядра (`KestrelCore.xcframework`)
- [ ] Добавить `src/kestrel_ios.h` и `#ifdef KESTREL_IOS_EMBEDDED` в `src/kestrel_proxy.c` (уменьшенные буферы, 4-слотовый пул, экспорт C API без `main()`).
- [ ] Собрать `libhev-socks5-tunnel.a` для `iphoneos (arm64)` и `iphonesimulator (arm64)`.
- [ ] Написать скрипт `ios-app/scripts/build_xcframework.sh`, который собирает единый `KestrelCore.xcframework` + `HevTunnel.xcframework` и проверяет символы (`nm`).
- [ ] Прогнать стресс-тест памяти (128 параллельных потоков) и подтвердить пик RSS `<= 18 МБ`.

### Спринт 2 - Xcode-проект и `NEPacketTunnelProvider`
- [ ] Создать Xcode-проект (или `project.yml` через XcodeGen) с 3 таргетами: `Verge` (App), `VergePacketTunnel` (NetworkExtension), `VergeWidgets` (WidgetKit + Live Activity).
- [ ] Настроить `App Group` (`group.io.verge.kestrel`), `Keychain Sharing` (для ключа доступа и пароля SOCKS5), `Network Extensions -> Packet Tunnel`.
- [ ] Реализовать `PacketTunnelProvider.swift`: загрузка конфига из App Group, запуск `kestrel_ios_start()`, передача `utun` fd в `hev-socks5-tunnel`, обработка `NWPathMonitor` (Wi-Fi <-> 5G), IPC-ответы `handleAppMessage` для живой телеметрии.
- [ ] Проверить на реальном iPhone: Safari, Telegram, Instagram, YouTube, TikTok (NL), Claude/ChatGPT (US ISP), банки РФ (напрямую), расход батареи за 4 часа в фоне.

### Спринт 3 - Общий SwiftUI-слой (macOS + iOS) и iOS-фишки
- [ ] Вынести общую логику (`LocalizationAndTheme`, `FlagViews`, `MotionViews`, `PingHistoryChart`, `SpeedGaugeView`, парсер SOCKS5, SHA-256 валидацию ключа) в локальный Swift Package `VergeShared`.
- [ ] Сверстать адаптивный iOS UI (`ContentView_iOS.swift`) с тап-зонами `>= 44 pt`, тактильным откликом и сменой иконки на экране «Домой» по 3 темам.
- [ ] Подключить `Live Activity` (Dynamic Island), виджет экрана блокировки и переключатель в `Control Center` (iOS 18).
- [ ] Интегрировать встроенный Speed Test (Cloudflare + Hetzner US fallback) с честным 1-RTT пингом.

### Спринт 4 - Полировка, тесты и TestFlight
- [ ] Профилирование в Instruments (`Allocations`, `Leaks`, `Energy Log`) - целевой idle CPU `< 0.5%`, Extension RAM `< 20 МБ`.
- [ ] Тест переключения сетей (авиарежим, лифт/потеря LTE, смена Wi-Fi -> 5G, сон 8 часов).
- [ ] Выгрузка билда в TestFlight (Internal & External group) и финальная проверка на iPhone.
