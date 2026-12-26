import SwiftUI
import UIKit

public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case ru = "RU"
    case en = "EN"
    public var id: String { rawValue }
    public var displayName: String { self == .ru ? "Русский" : "English" }
}

public enum AppTheme: String, CaseIterable, Identifiable, Sendable {
    case emerald = "emerald"
    case cobalt  = "cobalt"
    case amber   = "amber"

    public var id: String { rawValue }

    public func name(_ lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.emerald, .ru): return "Изумруд"
        case (.emerald, .en): return "Emerald"
        case (.cobalt,  .ru): return "Космос"
        case (.cobalt,  .en): return "Cobalt"
        case (.amber,   .ru): return "Янтарь"
        case (.amber,   .en): return "Solar"
        }
    }

    public var accentLight: Color {
        switch self {
        case .emerald: return Color(red: 0.38, green: 0.88, blue: 0.58)
        case .cobalt:  return Color(red: 0.36, green: 0.78, blue: 0.99)
        case .amber:   return Color(red: 0.98, green: 0.78, blue: 0.34)
        }
    }

    public var accentDark: Color {
        switch self {
        case .emerald: return Color(red: 0.15, green: 0.58, blue: 0.34)
        case .cobalt:  return Color(red: 0.14, green: 0.44, blue: 0.86)
        case .amber:   return Color(red: 0.74, green: 0.46, blue: 0.10)
        }
    }

    public var accentMain: Color {
        switch self {
        case .emerald: return Color(red: 0.26, green: 0.80, blue: 0.49)
        case .cobalt:  return Color(red: 0.25, green: 0.65, blue: 0.98)
        case .amber:   return Color(red: 0.95, green: 0.68, blue: 0.20)
        }
    }

    public var alternateIconName: String? {
        switch self {
        case .emerald: return nil
        case .cobalt:  return "AppIconCobalt"
        case .amber:   return "AppIconAmber"
        }
    }
}

public enum TunnelState: Equatable, Sendable {
    case disconnected
    case connecting
    case connected
}

public enum SpeedTestPhase: Equatable, Sendable {
    case idle
    case ping
    case download
    case upload
    case done

    public var isRunning: Bool {
        self == .ping || self == .download || self == .upload
    }
}

public enum CustomProxyMode: String, CaseIterable, Identifiable, Sendable {
    case all = "all"
    case ai  = "ai"
    public var id: String { rawValue }
}

public enum ProxyCheckState: Equatable, Sendable {
    case idle
    case testing
    case success(ip: String, country: String, city: String, isp: String, pingMs: Int)
    case failed(String)
}

public enum ToastKind: Equatable, Sendable {
    case info
    case success
    case warning
}

public struct StatusToast: Equatable, Identifiable, Sendable {
    public let id = UUID()
    public let message: String
    public let kind: ToastKind

    public init(message: String, kind: ToastKind) {
        self.message = message
        self.kind = kind
    }
}

public enum NetworkTransportMode: String, CaseIterable, Identifiable, Sendable {
    case auto   = "auto"
    case wifi   = "wifi"
    case mobile = "mobile"

    public var id: String { rawValue }

    public func title(_ lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.auto,   .ru): return "Авто"
        case (.auto,   .en): return "Auto"
        case (.wifi,   .ru): return "Wi-Fi"
        case (.wifi,   .en): return "Wi-Fi"
        case (.mobile, .ru): return "Мобильный"
        case (.mobile, .en): return "Cellular"
        }
    }

    public var icon: String {
        switch self {
        case (.auto):   return "sparkles"
        case (.wifi):   return "wifi"
        case (.mobile): return "antenna.radiowaves.left.and.right"
        }
    }
}

public enum DetectedNetworkKind: String, Equatable, Sendable {
    case wifi     = "wifi"
    case cellular = "cellular"
    case other    = "other"
}

public enum OriginRegion: String, CaseIterable, Identifiable, Sendable {
    case crimea  = "crimea"
    case moscow  = "moscow"
    case spb     = "spb"
    case uk      = "uk"
    case germany = "germany"

    public var id: String { rawValue }

    public func title(_ lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.crimea,  .ru): return "Крым"
        case (.crimea,  .en): return "Crimea"
        case (.moscow,  .ru): return "Москва"
        case (.moscow,  .en): return "Moscow"
        case (.spb,     .ru): return "Санкт-Петербург"
        case (.spb,     .en): return "St. Petersburg"
        case (.uk,      .ru): return "Британия"
        case (.uk,      .en): return "Britain"
        case (.germany, .ru): return "Германия"
        case (.germany, .en): return "Germany"
        }
    }

    /// Calibrated normalized coordinates on portrait earth_geo.png backdrop
    public var mapPoint: CGPoint {
        switch self {
        case .crimea:  return CGPoint(x: 0.87, y: 0.77)
        case .moscow:  return CGPoint(x: 0.82, y: 0.67)
        case .spb:     return CGPoint(x: 0.76, y: 0.63)
        case .uk:      return CGPoint(x: 0.62, y: 0.69)
        case .germany: return CGPoint(x: 0.72, y: 0.71)
        }
    }
}

public struct ServerNode: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let countryRu: String
    public let countryEn: String
    public let cityRu: String
    public let cityEn: String
    public let ip: String
    public let port: Int
    public let sni: String
    public let code: CountryCode
    public var pingMs: Int
    public var bars: Int
    public let mapPoint: CGPoint

    public func country(_ lang: AppLanguage) -> String { lang == .ru ? countryRu : countryEn }
    public func city(_ lang: AppLanguage) -> String    { lang == .ru ? cityRu : cityEn }
}

/// Zero-lag UIImage asset cache loaded strictly from Bundle.main
public enum EarthAssetCache {
    public static let earthImage: UIImage? = {
        for name in ["earth_geo", "earth_wide"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "png"),
               let img = UIImage(contentsOfFile: url.path) {
                return img
            }
        }
        return nil
    }()

    public static let icons: [AppTheme: UIImage] = {
        var map: [AppTheme: UIImage] = [:]
        for theme in AppTheme.allCases {
            let name = "AppIcon_\(theme.rawValue)"
            if let url = Bundle.main.url(forResource: name, withExtension: "png"),
               let img = UIImage(contentsOfFile: url.path) {
                map[theme] = img
            }
        }
        return map
    }()

    public static func icon(for theme: AppTheme) -> UIImage? {
        icons[theme]
    }
}

public struct L10n: Sendable {
    public let lang: AppLanguage
    public init(lang: AppLanguage) { self.lang = lang }
    private func t(_ ru: String, _ en: String) -> String { lang == .ru ? ru : en }

    // Connection Status
    public var notConnected: String      { t("Не подключён", "Not Connected") }
    public var connecting: String        { t("Подключение…", "Connecting…") }
    public var connected: String         { t("Защита активна", "Protected") }

    public var upload: String            { t("Отдача", "Upload") }
    public var download: String          { t("Загрузка", "Download") }

    public var btnConnect: String        { t("Подключить", "Connect") }
    public var btnConnecting: String     { t("Подключаем", "Connecting") }
    public var btnDisconnect: String     { t("Отключить", "Disconnect") }

    // 4-tab mobile navigation
    public var tabHome: String           { t("Главная", "Home") }
    public var tabSpeed: String          { t("Скорость", "Speed") }
    public var tabFeatures: String       { t("Функции", "Features") }
    public var tabSettings: String       { t("Настройки", "Settings") }

    // Badges & Whitelist Bypass
    public var badgeAllApps: String      { t("Все приложения", "All Apps") }
    public var whitelistActiveBanner: String { t("Сейчас работает обход белых списков", "Whitelist bypass is active") }
    public var whitelistReadyBanner: String  { t("Обход белых списков готов (мобильная сеть)", "Whitelist bypass ready (cellular)") }
    public var wifiDirectBadge: String       { t("Режим Wi-Fi · максимальная скорость", "Wi-Fi mode · full speed") }
    public var mobileBypassFeatureTitle: String { t("Обход белых списков (Миранда / РФ)", "Mobile Whitelist Bypass") }
    public var mobileBypassFeatureDesc: String  { t("Фрагментация SNI, маскировка под max.ru / vk.com и DNS внутри туннеля для мобильной сети", "SNI fragmentation, Russian whitelist SNI masking, and in-tunnel DNS for cellular") }

    // Speed Test
    public var speedTitle: String        { t("Тест скорости", "Speed Test") }
    public var speedViaVerge: String     { t("Через Verge", "Via Verge") }
    public var speedDirect: String       { t("Прямое соединение", "Direct connection") }
    public var speedReady: String        { t("Готов к проверке", "Ready to test") }
    public var speedPhasePing: String    { t("Проверяем отклик…", "Checking response…") }
    public var speedPhaseDown: String    { t("Замеряем загрузку…", "Testing download…") }
    public var speedPhaseUp: String      { t("Замеряем отдачу…", "Testing upload…") }
    public var speedPhaseDone: String    { t("Замер завершён", "Test complete") }
    public var speedStartBtn: String     { t("Начать тест", "Start Test") }
    public var speedRetryBtn: String     { t("Повторить", "Test Again") }
    public var speedStopBtn: String      { t("Остановить", "Stop") }
    public var speedPingLabel: String    { t("Пинг", "Ping") }
    public var speedDownLabel: String    { t("Загрузка", "Download") }
    public var speedUpLabel: String      { t("Отдача", "Upload") }
    public var speedUnitMbps: String     { t("Мбит/с", "Mbps") }
    public var speedUnitMs: String       { t("мс", "ms") }
    public var speedVerdictFast: String  { t("Отлично для 4K-видео, звонков и работы без задержек", "Great for 4K streaming, calls, and instant browsing") }
    public var speedVerdictGood: String  { t("Хватит для HD-видео, соцсетей и стабильных звонков", "Smooth HD video, social apps, and stable calls") }
    public var speedVerdictBasic: String { t("Соединение стабильно для сайтов, почты и мессенджеров", "Steady connection for browsing, mail, and messaging") }
    public var speedHintIdle: String     { t("Проверьте реальную скорость интернета прямо сейчас", "Measure your real connection speed in a few seconds") }

    // Custom SOCKS5 Proxy over VPN
    public var proxyTitle: String        { t("Свой прокси поверх VPN", "Custom Proxy over VPN") }
    public var proxySubtitleOff: String  { t("Личный резидентский SOCKS5 (чистый US ISP IP)", "Chain your own residential SOCKS5 proxy (clean ISP IP)") }
    public var proxyConfigure: String    { t("Настроить", "Configure") }
    public var proxyBadge: String        { t("US ISP", "US ISP") }
    public var proxySheetSub: String     { t("Трафик идёт по шифрованному каналу Verge и выходит через ваш SOCKS5", "Traffic rides encrypted through Verge and exits via your SOCKS5") }
    public var proxyQuickPaste: String   { t("Быстрая вставка строкой", "Quick Paste") }
    public var proxyPasteBtn: String     { t("Вставить", "Paste") }
    public var proxyQuickHint: String    { t("socks5://user:pass@ip:port или ip:port:user:pass", "socks5://user:pass@ip:port or ip:port:user:pass") }
    public var proxyHostLabel: String    { t("Адрес (IP или домен)", "Host (IP or domain)") }
    public var proxyPortLabel: String    { t("Порт", "Port") }
    public var proxyUserLabel: String    { t("Логин (если нужен)", "Username (optional)") }
    public var proxyPassLabel: String    { t("Пароль", "Password") }
    public var proxyModeLabel: String    { t("Куда применять прокси", "Routing scope") }
    public var proxyModeAll: String      { t("Весь зарубежный трафик", "All VPN traffic") }
    public var proxyModeAllDesc: String  { t("Все сайты видят чистый IP вашего прокси", "Every site sees your clean residential IP") }
    public var proxyModeAi: String       { t("Только ИИ и сервисы", "AI & sensitive only") }
    public var proxyModeAiDesc: String   { t("Claude, ChatGPT, Gemini - через прокси", "Claude, ChatGPT, Gemini via proxy") }
    public var proxyTestBtn: String      { t("Проверить прокси", "Test Proxy") }
    public var proxyTesting: String      { t("Проверяем…", "Testing…") }
    public var proxySaveBtn: String      { t("Сохранить и включить", "Save & Enable") }
    public var proxyCancelBtn: String    { t("Отмена", "Cancel") }
    public var proxyClearBtn: String     { t("Сбросить", "Clear") }
    public var proxyInvalidHint: String  { t("Введите корректный адрес и порт (1-65535)", "Enter a valid host and port (1-65535)") }
    public var proxyTestFailed: String   { t("Подключите Verge и проверьте адрес, порт и логин", "Connect Verge first or check host, port, and credentials") }

    // Onboarding
    public var welcomeTitle: String      { t("Добро пожаловать в Verge", "Welcome to Verge") }
    public var welcomeSubtitle: String   { t("Введите ключ доступа, чтобы открыть свободный и быстрый интернет", "Enter your access key to start a private, fast connection") }
    public var keyPlaceholder: String    { t("VRG-XXXX-XXXX-XXXX", "VRG-XXXX-XXXX-XXXX") }
    public var pasteKeyBtn: String       { t("Вставить", "Paste") }
    public var activateBtn: String       { t("Активировать ключ", "Activate Key") }
    public var invalidKey: String        { t("Неверный ключ доступа. Проверьте символы и попробуйте снова", "Invalid access key. Check the characters and try again") }
    public var congratsTitle: String     { t("Доступ открыт", "Access Ready") }
    public var congratsSub: String       { t("Разрешите VPN-профиль iOS и пользуйтесь интернетом без ограничений", "Allow the iOS VPN profile and enjoy unrestricted access") }
    public var openAppBtn: String        { t("Открыть Verge", "Open Verge") }

    // Location Sheet
    public var locationsTitle: String    { t("Сервер подключения", "Server Location") }
    public var originPrefix: String      { t("Вы", "You") }
    public var refreshPing: String       { t("Обновить", "Refresh") }
    public var heroActiveNode: String    { t("Основной сервер", "Primary Server") }
    public var heroPingHistory: String   { t("Стабильность отклика", "Response Stability") }
    public var heroPingMin: String       { t("Мин", "Min") }
    public var heroPingAvg: String       { t("Сред", "Avg") }
    public var heroPingNow: String       { t("Сейчас", "Now") }
    public var heroRouteTitle: String    { t("Активный маршрут", "Active Route") }
    public var heroEncryptedCh: String   { t("Verge v1 · TLS 1.3", "Verge v1 · TLS 1.3") }
    public var heroDirectRu: String      { t("Сервисы РФ напрямую", "Local sites direct") }

    // Features
    public var featuresTitle: String     { t("Функции", "Features") }
    public var featuresSub: String       { t("Каждый переключатель напрямую управляет туннелем", "Every switch directly controls the live tunnel") }

    public var smartModeTitle: String    { t("Умный режим (для России)", "Smart Split Mode") }
    public var smartModeDesc: String     { t("Банки РФ, Госуслуги, Ozon и VK идут напрямую, зарубеж - через США", "Russian banks and local services go direct, global traffic via US") }

    public var adBlockTitle: String      { t("Блокировка рекламы", "Ad & Tracker Blocker") }
    public var adBlockDesc: String       { t("Режет баннеры и трекеры по базе 1 000+ доменов внутри туннеля", "Blocks banners and trackers across 1,000+ domains in-tunnel") }

    public var cleanDnsTitle: String     { t("Чистый DNS (1.1.1.1)", "Clean DNS (1.1.1.1)") }
    public var cleanDnsDesc: String      { t("Прямое разрешение адресов без подмены и FakeIP", "Unpoisoned DNS resolution without FakeIP overhead") }

    public var onDemandTitle: String     { t("Автоподключение (Wi-Fi)", "On-Demand Auto-Connect") }
    public var onDemandDesc: String      { t("Сам поднимает защиту в Wi-Fi и при выходе из сна", "Automatically engages on Wi-Fi and after wake") }

    public var liveStatsAds: String      { t("Реклама", "Ads") }
    public var liveStatsVpn: String      { t("VPN", "VPN") }
    public var liveStatsDirect: String   { t("Напрямую", "Direct") }
    public var liveStatsRam: String      { t("Память", "RAM") }

    // Settings
    public var settingsTitle: String     { t("Настройки", "Settings") }
    public var languageLabel: String     { t("Язык интерфейса", "Language") }
    public var themeLabel: String        { t("Тема и иконка приложения", "Theme & Home Screen Icon") }
    public var originLabel: String       { t("Ваш регион на карте (~250 км)", "Your Map Region (~250 km)") }
    public var accessKeyLabel: String    { t("Ключ доступа", "Access Key") }
    public var keyActive: String         { t("Активен", "Active") }
    public var changeKeyBtn: String      { t("Сменить ключ", "Change Key") }
    public var autoDetectBtn: String     { t("По IP", "Auto IP") }
    public var copyKeyHint: String       { t("Скопировать ключ", "Copy key") }
    public var reinstallProfileBtn: String { t("Переустановить VPN-профиль iOS", "Reinstall iOS VPN Profile") }

    // Toasts
    public var toastKeyCopied: String    { t("Ключ доступа скопирован", "Access key copied") }
    public var toastConnected: String    { t("Защита активна · США, Нью-Йорк", "Protected · US, New York") }
    public var toastConnectFail: String  { t("Не удалось запустить VPN. Проверьте разрешение профиля iOS", "Could not start VPN. Check iOS VPN permission") }
    public var toastProxySaved: String   { t("Свой прокси сохранён и применён", "Custom proxy saved and applied") }
    public var toastProfileReady: String { t("VPN-профиль iOS обновлён", "iOS VPN profile updated") }
    public var toastNeedCertNE: String   { t("Сертификату подписи нужен entitlement Network Extension", "Signing certificate requires Network Extension entitlement") }
}
