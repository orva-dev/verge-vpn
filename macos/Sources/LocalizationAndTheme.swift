import SwiftUI
import AppKit

/// Unified neutral graphite/obsidian surface ramp (ORVA Design / Unslop standard).
/// Surfaces stay neutral so all three themes (Emerald / Cobalt / Amber) remain crisp and harmonious.
enum VergePalette {
    static let canvas          = Color(red: 0.024, green: 0.027, blue: 0.032) // #060708 deep space obsidian
    static let canvasNS        = NSColor(red: 0.024, green: 0.027, blue: 0.032, alpha: 1.0)
    static let surface         = Color(red: 0.075, green: 0.082, blue: 0.094) // #131518 calm graphite card
    static let surfaceElevated = Color(red: 0.106, green: 0.114, blue: 0.129) // #1B1D21 raised panel / popover
    static let controlFill     = Color.white.opacity(0.065)
    static let controlHover    = Color.white.opacity(0.105)
    static let hairline        = Color.white.opacity(0.085)
    static let hairlineStrong  = Color.white.opacity(0.16)

    // Strictly 3 text roles
    static let textPrimary     = Color.white.opacity(0.95)
    static let textSecondary   = Color.white.opacity(0.62)
    static let textMuted       = Color.white.opacity(0.40)

    // Semantic feedback
    static let warning         = Color(red: 0.96, green: 0.75, blue: 0.28)
    static let danger          = Color(red: 0.96, green: 0.42, blue: 0.42)
}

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
        case .emerald: return Color(red: 0.34, green: 0.86, blue: 0.56)
        case .cobalt:  return Color(red: 0.38, green: 0.76, blue: 0.99)
        case .amber:   return Color(red: 0.98, green: 0.78, blue: 0.32)
        }
    }

    var accentDark: Color {
        switch self {
        case .emerald: return Color(red: 0.11, green: 0.48, blue: 0.28)
        case .cobalt:  return Color(red: 0.12, green: 0.38, blue: 0.80)
        case .amber:   return Color(red: 0.76, green: 0.50, blue: 0.10)
        }
    }

    var accentMain: Color {
        switch self {
        case .emerald: return Color(red: 0.20, green: 0.74, blue: 0.44)
        case .cobalt:  return Color(red: 0.22, green: 0.60, blue: 0.96)
        case .amber:   return Color(red: 0.94, green: 0.68, blue: 0.18)
        }
    }

    /// WCAG >= 5:1 calibrated primary CTA gradient & foreground ink across all 3 themes
    var buttonTop: Color {
        switch self {
        case .emerald: return Color(red: 0.16, green: 0.66, blue: 0.39)
        case .cobalt:  return Color(red: 0.19, green: 0.54, blue: 0.95)
        case .amber:   return Color(red: 0.97, green: 0.75, blue: 0.26)
        }
    }

    var buttonBottom: Color {
        switch self {
        case .emerald: return Color(red: 0.10, green: 0.47, blue: 0.27)
        case .cobalt:  return Color(red: 0.11, green: 0.36, blue: 0.78)
        case .amber:   return Color(red: 0.84, green: 0.58, blue: 0.12)
        }
    }

    var buttonForeground: Color {
        switch self {
        case .emerald, .cobalt: return .white
        case .amber:            return Color(red: 0.08, green: 0.06, blue: 0.02)
        }
    }

    var statusDotNS: NSColor {
        switch self {
        case .emerald: return NSColor(red: 0.24, green: 0.84, blue: 0.50, alpha: 1.0)
        case .cobalt:  return NSColor(red: 0.28, green: 0.72, blue: 1.00, alpha: 1.0)
        case .amber:   return NSColor(red: 0.98, green: 0.74, blue: 0.24, alpha: 1.0)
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
    var disconnecting: String     { t("Отключение…", "Disconnecting…") }
    var connected: String         { t("Защита активна", "Protected") }

    var upload: String            { t("Отдача", "Upload") }
    var download: String          { t("Загрузка", "Download") }
    var unitKBps: String          { t("КБ/с", "KB/s") }
    var unitMBps: String          { t("МБ/с", "MB/s") }
    var unitMs: String            { t("мс", "ms") }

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
    var speedHintIdle: String     { t("Проверьте реальную скорость канала до Cloudflare Edge", "Measure your real throughput to Cloudflare Edge") }
    var speedFooterIdle: String   { t("Замер занимает около 10 секунд · пинг, загрузка и отдача", "Takes about 10 seconds · latency, download, and upload") }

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
    var pasteKeyBtn: String       { t("Вставить", "Paste") }
    var activateBtn: String       { t("Активировать ключ", "Activate Key") }
    var fillTestKey: String       { t("Вставить демо-ключ", "Use demo key") }
    var invalidKey: String        { t("Неверный ключ доступа. Проверьте символы и попробуйте снова", "Invalid access key. Check the characters and try again") }
    var congratsTitle: String     { t("Доступ открыт", "Access Ready") }
    var congratsSub: String       { t("Всё готово к быстрому и свободному интернету", "Everything is set for private, unrestricted access") }
    var openAppBtn: String        { t("Открыть Verge", "Open Verge") }

    // Locations & Hero Server Card
    var locationsTitle: String    { t("Локация подключения", "Server Location") }
    var locationsSub: String      { t("Регион определяется автоматически по IP", "Origin region is auto-detected by IP") }
    var originPrefix: String      { t("Вы", "You") }
    var refreshPing: String       { t("Обновить пинг", "Refresh Ping") }
    var heroActiveNode: String    { t("Основной сервер", "Primary Server") }
    var heroSelectedNode: String  { t("Выбран", "Selected") }
    var heroPingHistory: String   { t("Стабильность отклика", "Response Stability") }
    var heroPingMin: String       { t("Мин", "Min") }
    var heroPingAvg: String       { t("Сред", "Avg") }
    var heroPingNow: String       { t("Сейчас", "Now") }
    var heroRouteTitle: String    { t("Активный маршрут", "Active Route") }
    var heroEncryptedCh: String   { t("Шифрованный канал", "Encrypted Channel") }
    var heroDirectRu: String      { t("Сервисы РФ напрямую", "Local sites direct") }

    // Features (100% wired to engine)
    var featuresTitle: String     { t("Функции", "Features") }
    var featuresSub: String       { t("Каждый переключатель напрямую управляет работой соединения", "Every switch directly controls live connection behavior") }

    var smartModeTitle: String    { t("Умный режим (для России)", "Smart Split Mode") }
    var smartModeDesc: String     { t("Банки РФ, Ozon и Госуслуги идут напрямую, зарубеж - через туннель", "Russian banks and local sites go direct, global traffic via tunnel") }

    var whitelistTitle: String    { t("Единый транспорт (SNI-каскад)", "Unified Transport (SNI Cascade)") }
    var whitelistDesc: String     { t("Фрагментация SNI и каскад max.ru / vk.com для Wi-Fi, Ethernet и раздачи", "SNI fragmentation and max.ru / vk.com cascade across Wi-Fi, Ethernet & hotspot") }
    var whitelistBadge: String    { t("SNI-каскад", "SNI Cascade") }

    var adBlockTitle: String      { t("Блокировка рекламы", "Ad & Tracker Blocker") }
    var adBlockDesc: String       { t("Фильтрует баннеры и трекеры по базе 1 000+ доменов", "Blocks banners and hidden trackers across 1,000+ domains") }

    var tunModeTitle: String      { t("Все приложения (TUN)", "All Apps Mode (TUN)") }
    var tunModeDesc: String       { t("Весь трафик Mac: Antigravity, терминал, браузеры и игры", "Routes every app on Mac: Antigravity, terminal, and games") }

    var cleanDnsTitle: String     { t("Защита DNS (mapdns)", "In-Tunnel DNS (mapdns)") }
    var cleanDnsDesc: String      { t("Внутритуннельный DNS 198.18.0.2 и перехват IPv6 в режиме TUN", "In-tunnel DNS 198.18.0.2 and IPv6 capture in All Apps TUN mode") }

    var autoConnTitle: String     { t("Автоподключение", "Connect on Open") }
    var autoConnDesc: String      { t("Включает защиту автоматически при запуске Verge", "Connects automatically right when Verge opens") }

    var liveStatsAds: String      { t("Реклама", "Ads") }
    var liveStatsVpn: String      { t("Через VPN", "Via VPN") }
    var liveStatsDirect: String   { t("Напрямую", "Direct") }
    var tunActiveTag: String      { t("TUN активен", "TUN active") }
    var tunReadyTag: String       { t("Сервис готов", "Service ready") }
    var tunSetupTag: String       { t("Настройка 1 раз", "1-time setup") }
    var tunStandbyTag: String     { t("Прокси", "Proxy") }

    // 1-time TUN LaunchDaemon setup sheet
    var tunSheetTitle: String     { t("Режим всех приложений (TUN)", "All Apps Mode (TUN)") }
    var tunSheetSub: String       { t("Перехватывает весь трафик Mac: терминал, игры и приложения без поддержки прокси", "Routes all Mac traffic: terminal, games, and apps that ignore system proxy") }
    var tunSheetExplain: String   { t("macOS один раз запросит пароль администратора для установки системного сервиса Verge TUN. После этого подключение и отключение будут работать в 1 клик без запросов пароля.", "macOS will ask for your administrator password once to install the local Verge TUN service. After that, connecting and disconnecting work in 1 click with no password prompts.") }
    var tunSheetNoteProxy: String { t("Без TUN системный прокси покрывает браузеры (Safari, Chrome), но Antigravity, терминал, Discord и Go/CLI-приложения требуют режим TUN.", "Without TUN, system proxy covers browsers (Safari, Chrome), while Antigravity, terminal, Discord, and Go/CLI apps require TUN mode.") }
    var tunInstallBtn: String     { t("Установить сервис (1 раз)", "Install Service (Once)") }
    var tunInstallingBtn: String  { t("Устанавливаем…", "Installing…") }
    var toastTunInstalled: String { t("Сервис Verge TUN установлен. Пароль больше не потребуется", "Verge TUN service installed. No more password prompts") }
    var toastTunInstallFail: String { t("Установка TUN отменена. Verge продолжит работать через прокси", "TUN setup cancelled. Verge continues via system proxy") }

    // Settings
    var settingsTitle: String     { t("Настройки", "Settings") }
    var languageLabel: String     { t("Язык интерфейса", "Language") }
    var themeLabel: String        { t("Цветовая тема", "Color Theme") }
    var shortcutsLabel: String    { t("Горячие клавиши", "Keyboard Shortcuts") }
    var accessKeyLabel: String    { t("Ключ доступа", "Access Key") }
    var keyActive: String         { t("Активен", "Active") }
    var changeKeyBtn: String      { t("Сменить ключ", "Change Key") }
    var copyKeyHint: String       { t("Скопировать ключ", "Copy key") }

    // macOS Top Menu Bar & Popover
    var menuConnection: String    { t("Подключение", "Connection") }
    var menuNavigate: String      { t("Перейти", "Go") }
    var menuAppearance: String    { t("Вид", "View") }
    var menuModes: String         { t("Режимы", "Modes") }
    var menuOpenWindow: String    { t("Открыть окно Verge", "Open Verge Window") }
    var menuHideWindow: String    { t("Скрыть окно", "Hide Window") }
    var menuQuit: String          { t("Выйти из Verge", "Quit Verge") }
    var menuAbout: String         { t("О программе Verge", "About Verge") }
    var menuQuickModes: String    { t("Быстрые режимы", "Quick Modes") }
    var menuServer: String        { t("Сервер", "Server") }
    var menuNeedKey: String       { t("Введите ключ в окне Verge", "Activate key in Verge window") }

    // Quiet status toasts
    var toastKeyCopied: String    { t("Ключ доступа скопирован", "Access key copied") }
    var toastTunReady: String     { t("Все приложения защищены (TUN)", "All apps protected (TUN)") }
    var toastTunFallback: String  { t("Подключено через прокси (TUN не запущен)", "Connected via proxy (TUN unavailable)") }
    var toastProxyNeedsTun: String { t("Работает прокси. Для Antigravity и терминала включите TUN", "Proxy active. Enable TUN for Antigravity and terminal") }
    var toastEnableTunBtn: String  { t("Включить TUN", "Enable TUN") }
    var toastConnectFail: String  { t("Не удалось запустить канал. Сеть не изменена, проверьте доступность сервера", "Could not establish tunnel. Network unchanged, check server reachability") }
    var toastPortBusy: String     { t("Все локальные порты Verge заняты. Освободите порты и повторите", "All local Verge ports are busy. Free a port and retry") }
    var toastNoLiveCfg: String    { t("Отсутствует конфигурация сервера в сборке", "Server configuration is missing in this build") }
    var toastDaemonLost: String   { t("Соединение прервано. Системный прокси восстановлен", "Connection dropped. System proxy restored") }
    var toastProxySaved: String   { t("Свой прокси сохранён и применён", "Custom proxy saved and applied") }
    var toastCustomProxyFail: String { t("Свой прокси не отвечает. Отключите его для восстановления ИИ и сайтов", "Custom proxy is unreachable. Disable it to restore AI and sites") }
    var toastDisableProxyBtn: String { t("Отключить", "Disable") }
    var toastWhitelistOn: String  { t("Единый транспорт включён (SNI-каскад)", "Unified transport enabled (SNI cascade)") }
    var toastWhitelistOff: String { t("Базовый SNI без фрагментации", "Standard SNI without fragmentation") }
}
