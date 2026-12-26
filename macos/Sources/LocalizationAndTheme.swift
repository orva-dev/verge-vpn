import SwiftUI
import AppKit

enum AppLanguage: String, CaseIterable, Identifiable {
    case ru = "RU"
    case en = "EN"
    var id: String { rawValue }
    var displayName: String { self == .ru ? "Русский" : "English" }
}

enum AppTheme: String, CaseIterable, Identifiable {
    case emerald = "emerald"
    case cobalt  = "cobalt"
    case amber   = "amber"

    var id: String { rawValue }

    func name(_ lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.emerald, .ru): return "Изумруд"
        case (.emerald, .en): return "Emerald"
        case (.cobalt,  .ru): return "Космос"
        case (.cobalt,  .en): return "Cobalt"
        case (.amber,   .ru): return "Янтарь"
        case (.amber,   .en): return "Solar"
        }
    }

    var accentLight: Color {
        switch self {
        case .emerald: return Color(red: 0.38, green: 0.88, blue: 0.58)
        case .cobalt:  return Color(red: 0.36, green: 0.78, blue: 0.99)
        case .amber:   return Color(red: 0.98, green: 0.78, blue: 0.34)
        }
    }

    var accentDark: Color {
        switch self {
        case .emerald: return Color(red: 0.15, green: 0.58, blue: 0.34)
        case .cobalt:  return Color(red: 0.14, green: 0.44, blue: 0.86)
        case .amber:   return Color(red: 0.74, green: 0.46, blue: 0.10)
        }
    }

    var accentMain: Color {
        switch self {
        case .emerald: return Color(red: 0.26, green: 0.80, blue: 0.49)
        case .cobalt:  return Color(red: 0.25, green: 0.65, blue: 0.98)
        case .amber:   return Color(red: 0.95, green: 0.68, blue: 0.20)
        }
    }
}

enum GlobeProjection: String, Equatable {
    case atlantic
    case eurasia
}

/// Static memory cache - loads Earth and Liquid Glass icon assets once for zero-flicker 120fps rendering
enum EarthAssetCache {
    static let wideEarth: NSImage? = {
        let candidates: [URL?] = [
            Bundle.main.url(forResource: "earth_geo", withExtension: "png"),
            Bundle.main.url(forResource: "earth_wide", withExtension: "png")
        ]
        for url in candidates {
            if let path = url?.path, FileManager.default.fileExists(atPath: path), let img = NSImage(contentsOfFile: path) {
                return img
            }
        }
        return nil
    }()

    static let asiaEarth: NSImage? = {
        if let url = Bundle.main.url(forResource: "earth_asia", withExtension: "png"),
           FileManager.default.fileExists(atPath: url.path),
           let img = NSImage(contentsOfFile: url.path) {
            return img
        }
        return nil
    }()

    static func earth(for projection: GlobeProjection) -> NSImage? {
        switch projection {
        case .atlantic: return wideEarth
        case .eurasia:  return asiaEarth ?? wideEarth
        }
    }

    static let icons: [AppTheme: NSImage] = {
        var map: [AppTheme: NSImage] = [:]
        for theme in AppTheme.allCases {
            let name = "AppIcon_\(theme.rawValue)"
            if let url = Bundle.main.url(forResource: name, withExtension: "png"),
               let img = NSImage(contentsOfFile: url.path) {
                map[theme] = img
            }
        }
        return map
    }()

    static func icon(for theme: AppTheme) -> NSImage? {
        icons[theme]
    }

    @MainActor
    static func applyDockIcon(for theme: AppTheme) {
        if let img = icons[theme] {
            NSApp.applicationIconImage = img
        }
    }
}

struct L10n {
    let lang: AppLanguage
    private func t(_ ru: String, _ en: String) -> String { lang == .ru ? ru : en }

    // Connection Status
    var notConnected: String      { t("Не подключён", "Not Connected") }
    var connecting: String        { t("Подключение…", "Connecting…") }
    var connected: String         { t("Защита активна", "Protected") }

    var upload: String            { t("Отдача", "Upload") }
    var download: String          { t("Загрузка", "Download") }

    var btnConnect: String        { t("Подключить", "Connect") }
    var btnConnecting: String     { t("Подключаем", "Connecting") }
    var btnDisconnect: String     { t("Отключить", "Disconnect") }

    var tabHome: String           { t("Главная", "Home") }
    var tabLocations: String      { t("Локации", "Locations") }
    var tabSpeed: String          { t("Скорость", "Speed") }
    var tabFeatures: String       { t("Функции", "Features") }
    var tabSettings: String       { t("Настройки", "Settings") }

    // Home route summary badges
    var badgeTun: String          { t("Все приложения", "All Apps") }
    var badgeProxyOnly: String    { t("Прокси", "Proxy") }

    // Speed Test
    var speedTitle: String        { t("Тест скорости", "Speed Test") }
    var speedViaVerge: String     { t("Через Verge", "Via Verge") }
    var speedDirect: String       { t("Прямое соединение", "Direct connection") }
    var speedReady: String        { t("Готов к проверке", "Ready to test") }
    var speedPhasePing: String    { t("Проверяем отклик…", "Checking response…") }
    var speedPhaseDown: String    { t("Замеряем загрузку…", "Testing download…") }
    var speedPhaseUp: String      { t("Замеряем отдачу…", "Testing upload…") }
    var speedPhaseDone: String    { t("Замер завершён", "Test complete") }
    var speedStartBtn: String     { t("Начать тест", "Start Test") }
    var speedRetryBtn: String     { t("Повторить", "Test Again") }
    var speedStopBtn: String      { t("Остановить", "Stop") }
    var speedPingLabel: String    { t("Пинг", "Ping") }
    var speedDownLabel: String    { t("Загрузка", "Download") }
    var speedUpLabel: String      { t("Отдача", "Upload") }
    var speedUnitMbps: String     { t("Мбит/с", "Mbps") }
    var speedUnitMs: String       { t("мс", "ms") }
    var speedVerdictFast: String  { t("Отлично для 4K-видео, звонков и работы без задержек", "Great for 4K streaming, calls, and instant browsing") }
    var speedVerdictGood: String  { t("Хватит для HD-видео, соцсетей и стабильных звонков", "Smooth HD video, social apps, and stable calls") }
    var speedVerdictBasic: String { t("Соединение стабильно для сайтов, почты и мессенджеров", "Steady connection for browsing, mail, and messaging") }
    var speedHintIdle: String     { t("Проверьте реальную скорость интернета прямо сейчас", "Measure your real connection speed in a few seconds") }

    // Custom Residential SOCKS5 Proxy over VPN
    var proxyTitle: String        { t("Свой прокси поверх VPN", "Custom Proxy over VPN") }
    var proxySubtitleOff: String  { t("Подключите личный резидентский SOCKS5 (чистый US ISP IP)", "Chain your own residential SOCKS5 proxy (clean ISP IP)") }
    var proxyConfigure: String    { t("Настроить", "Configure") }
    var proxyBadge: String        { t("Свой прокси", "Custom Proxy") }
    var proxySheetSub: String     { t("Трафик идёт по шифрованному каналу Verge и выходит через ваш SOCKS5", "Traffic rides encrypted through Verge and exits via your SOCKS5") }
    var proxyQuickPaste: String   { t("Быстрая вставка строкой", "Quick Paste") }
    var proxyPasteBtn: String     { t("Вставить", "Paste") }
    var proxyQuickHint: String    { t("socks5://user:pass@ip:port  или  ip:port:user:pass", "socks5://user:pass@ip:port  or  ip:port:user:pass") }
    var proxyHostLabel: String    { t("Адрес (IP или домен)", "Host (IP or domain)") }
    var proxyPortLabel: String    { t("Порт", "Port") }
    var proxyUserLabel: String    { t("Логин (если нужен)", "Username (optional)") }
    var proxyPassLabel: String    { t("Пароль", "Password") }
    var proxyModeLabel: String    { t("Куда применять прокси", "Routing scope") }
    var proxyModeAll: String      { t("Весь зарубежный трафик", "All VPN traffic") }
    var proxyModeAllDesc: String  { t("Все сайты видят чистый IP вашего прокси", "Every site sees your clean residential IP") }
    var proxyModeAi: String       { t("Только ИИ и сервисы", "AI & sensitive only") }
    var proxyModeAiDesc: String   { t("Claude, ChatGPT, Gemini и Antigravity - через прокси", "Claude, ChatGPT, Gemini & Antigravity via proxy") }
    var proxyTestBtn: String      { t("Проверить прокси", "Test Proxy") }
    var proxyTesting: String      { t("Проверяем…", "Testing…") }
    var proxySaveBtn: String      { t("Сохранить и включить", "Save & Enable") }
    var proxyCancelBtn: String    { t("Отмена", "Cancel") }
    var proxyClearBtn: String     { t("Сбросить", "Clear") }
    var proxyInvalidHint: String  { t("Введите корректный адрес и порт (1-65535)", "Enter a valid host and port (1-65535)") }
    var proxyTestFailed: String   { t("Не удалось подключиться к прокси. Проверьте адрес, порт и логин", "Could not reach proxy. Check host, port, and credentials") }

    // Onboarding
    var welcomeTitle: String      { t("Добро пожаловать в Verge", "Welcome to Verge") }
    var welcomeSubtitle: String   { t("Введите ключ доступа или вставьте ссылку verge:// от вашего VPS", "Enter your access key or paste a verge:// link from your VPS") }
    var keyPlaceholder: String    { t("Ключ доступа или ссылка verge://...", "Access key or verge://... link") }
    var activateBtn: String       { t("Активировать ключ", "Activate Key") }
    var fillTestKey: String       { t("Вставить демо-ключ", "Use demo key") }
    var invalidKey: String        { t("Неверный ключ доступа. Проверьте символы и попробуйте снова", "Invalid access key. Check the characters and try again") }
    var congratsTitle: String     { t("Доступ открыт", "Access Ready") }
    var congratsSub: String       { t("Всё готово к быстрому и свободному интернету", "Everything is set for private, unrestricted access") }
    var openAppBtn: String        { t("Открыть Verge", "Open Verge") }

    // Locations & Hero Server Card
    var locationsTitle: String    { t("Локация подключения", "Server Location") }
    var locationsSub: String      { t("Маршрут на карте строится от вашего региона (~250 км)", "Route arc is drawn from your approximate region (~250 km)") }
    var originPrefix: String      { t("Вы", "You") }
    var refreshPing: String       { t("Обновить пинг", "Refresh Ping") }
    var heroActiveNode: String    { t("Основной сервер", "Primary Server") }
    var heroPingHistory: String   { t("Стабильность отклика", "Response Stability") }
    var heroPingMin: String       { t("Мин", "Min") }
    var heroPingAvg: String       { t("Сред", "Avg") }
    var heroPingNow: String       { t("Сейчас", "Now") }
    var heroRouteTitle: String    { t("Активный маршрут", "Active Route") }
    var heroEncryptedCh: String   { t("Шифрованный канал", "Encrypted Channel") }
    var heroDirectRu: String      { t("Сервисы РФ напрямую", "Local sites direct") }

    // Features (100% wired to engine)
    var featuresTitle: String     { t("Умные функции", "Smart Features") }
    var featuresSub: String       { t("Каждый переключатель напрямую управляет работой соединения", "Every switch directly controls live connection behavior") }

    var smartModeTitle: String    { t("Умный режим (для России)", "Smart Split Mode") }
    var smartModeDesc: String     { t("Зарубежные сервисы через США, банки РФ, Ozon и Госуслуги - напрямую", "Global services via US, Russian banks and local sites go direct") }

    var whitelistTitle: String    { t("Обход белых списков (мобильная сеть)", "Whitelist Bypass (Cellular Hotspot)") }
    var whitelistDesc: String     { t("Фрагментация SNI и каскад max.ru / vk.com при раздаче интернета с телефона", "3-segment SNI fragmentation and Russian whitelist SNI cascade for cellular hotspot") }
    var whitelistBadge: String    { t("Обход БС", "Whitelist Bypass") }

    var adBlockTitle: String      { t("Блокировка рекламы", "Ad & Tracker Blocker") }
    var adBlockDesc: String       { t("Скрывает баннеры и скрытые трекеры по базе 1 000+ доменов", "Blocks banners and hidden trackers across 1,000+ domains") }

    var tunModeTitle: String      { t("Для всех приложений (TUN)", "All Apps Mode (TUN)") }
    var tunModeDesc: String       { t("Перехватывает весь трафик Mac: работает Antigravity, терминал и игры", "Routes every app on Mac: Antigravity, terminal, and games") }

    var cleanDnsTitle: String     { t("Чистый DNS (1.1.1.1)", "Clean DNS (1.1.1.1)") }
    var cleanDnsDesc: String      { t("Защита от подмены адресов в режиме всех приложений", "Prevents ISP DNS hijacking while All Apps mode is active") }

    var autoConnTitle: String     { t("Автоподключение", "Connect on Open") }
    var autoConnDesc: String      { t("Включает защиту автоматически сразу при запуске Verge", "Connects automatically right when Verge opens") }

    var liveStatsAds: String      { t("Реклама скрыта", "Ads blocked") }
    var liveStatsVpn: String      { t("Через VPN", "Via VPN") }
    var liveStatsDirect: String   { t("Напрямую", "Direct") }
    var tunActiveTag: String      { t("TUN активен", "TUN active") }
    var tunStandbyTag: String     { t("Прокси", "Proxy") }

    // Settings
    var settingsTitle: String     { t("Настройки", "Settings") }
    var languageLabel: String     { t("Язык интерфейса", "Language") }
    var themeLabel: String        { t("Цветовая тема", "Color Theme") }
    var shortcutsLabel: String    { t("Горячие клавиши", "Keyboard Shortcuts") }
    var accessKeyLabel: String    { t("Ключ доступа", "Access Key") }
    var keyActive: String         { t("Активен", "Active") }
    var changeKeyBtn: String      { t("Сменить ключ", "Change Key") }
    var copyKeyHint: String       { t("Скопировать ключ", "Copy key") }

    // Quiet status toasts
    var toastKeyCopied: String    { t("Ключ доступа скопирован", "Access key copied") }
    var toastTunReady: String     { t("Все приложения защищены (TUN + США)", "All apps protected (TUN + US)") }
    var toastTunFallback: String  { t("Подключено через прокси (для Antigravity включите TUN)", "Connected via proxy (enable TUN for Antigravity)") }
    var toastConnectFail: String  { t("Не удалось запустить канал. Попробуйте ещё раз", "Could not start tunnel. Please try again") }
    var toastProxySaved: String   { t("Свой прокси сохранён и применён", "Custom proxy saved and applied") }
    var toastWhitelistOn: String  { t("Обход белых списков включён (SNI-каскад)", "Whitelist bypass enabled (SNI cascade)") }
    var toastWhitelistOff: String { t("Обход белых списков выключен", "Whitelist bypass disabled") }
}
