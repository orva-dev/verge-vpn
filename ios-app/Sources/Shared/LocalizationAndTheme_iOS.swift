import SwiftUI
import UIKit

/// Unified neutral graphite/obsidian surface ramp (ORVA Design / Unslop standard, synced with macOS v1.4.0).
/// Surfaces stay neutral so all three themes (Emerald / Cobalt / Amber) remain crisp and harmonious.
public enum VergePalette {
    public static let canvas          = Color(red: 0.024, green: 0.027, blue: 0.032) // #060708 deep space obsidian
    public static let surface         = Color(red: 0.075, green: 0.082, blue: 0.094) // #131518 calm graphite card
    public static let surfaceElevated = Color(red: 0.106, green: 0.114, blue: 0.129) // #1B1D21 raised panel / sheet
    public static let controlFill     = Color.white.opacity(0.065)
    public static let controlHover    = Color.white.opacity(0.105)
    public static let hairline        = Color.white.opacity(0.085)
    public static let hairlineStrong  = Color.white.opacity(0.16)

    // Strictly 3 text roles
    public static let textPrimary     = Color.white.opacity(0.95)
    public static let textSecondary   = Color.white.opacity(0.62)
    public static let textMuted       = Color.white.opacity(0.40)

    // Semantic feedback
    public static let warning         = Color(red: 0.96, green: 0.75, blue: 0.28)
    public static let danger          = Color(red: 0.96, green: 0.42, blue: 0.42)
}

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
        case .emerald: return Color(red: 0.34, green: 0.86, blue: 0.56)
        case .cobalt:  return Color(red: 0.38, green: 0.76, blue: 0.99)
        case .amber:   return Color(red: 0.98, green: 0.78, blue: 0.32)
        }
    }

    public var accentDark: Color {
        switch self {
        case .emerald: return Color(red: 0.11, green: 0.48, blue: 0.28)
        case .cobalt:  return Color(red: 0.12, green: 0.38, blue: 0.80)
        case .amber:   return Color(red: 0.76, green: 0.50, blue: 0.10)
        }
    }

    public var accentMain: Color {
        switch self {
        case .emerald: return Color(red: 0.20, green: 0.74, blue: 0.44)
        case .cobalt:  return Color(red: 0.22, green: 0.60, blue: 0.96)
        case .amber:   return Color(red: 0.94, green: 0.68, blue: 0.18)
        }
    }

    /// WCAG >= 5:1 calibrated primary CTA gradient & foreground ink across all 3 themes
    public var buttonTop: Color {
        switch self {
        case .emerald: return Color(red: 0.16, green: 0.66, blue: 0.39)
        case .cobalt:  return Color(red: 0.19, green: 0.54, blue: 0.95)
        case .amber:   return Color(red: 0.97, green: 0.75, blue: 0.26)
        }
    }

    public var buttonBottom: Color {
        switch self {
        case .emerald: return Color(red: 0.10, green: 0.47, blue: 0.27)
        case .cobalt:  return Color(red: 0.11, green: 0.36, blue: 0.78)
        case .amber:   return Color(red: 0.84, green: 0.58, blue: 0.12)
        }
    }

    public var buttonForeground: Color {
        switch self {
        case .emerald, .cobalt: return .white
        case .amber:            return Color(red: 0.078, green: 0.059, blue: 0.020) // #140F05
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

public enum GlobeProjection: String, Equatable, Sendable {
    case atlantic
    case eurasia
}

/// Shared geometric projection between portrait Earth backdrop image (1152x864, 4:3)
/// and EarthRouteArcView markers so pins stay locked to real continents on every iPhone size (375x812 .. 430x932).
public enum EarthBackdropProjection {
    /// Both earth_geo.png and earth_asia.png are 1152x864 (4:3, height/width = 0.75).
    /// macOS coordinates were calibrated on an 840x630 canvas with y-offset +44pt (44 / 630 = 0.06984).
    private static let macOffsetFractionY: CGFloat = 44.0 / 630.0
    private static let widthScale: CGFloat = 1.12
    private static let aspectHOverW: CGFloat = 0.75

    public static func imageRect(in screenSize: CGSize) -> CGRect {
        let imgW = screenSize.width * widthScale
        let imgH = imgW * aspectHOverW
        let x = (screenSize.width - imgW) * 0.5
        // Place lower horizon cleanly above Location card & tab bar while keeping US + Europe/Asia visible
        let bottomY = screenSize.height * 0.895
        let y = bottomY - imgH
        return CGRect(x: x, y: y, width: imgW, height: imgH)
    }

    public static func screenPoint(for calibratedPoint: CGPoint, in screenSize: CGSize) -> CGPoint {
        let rect = imageRect(in: screenSize)
        let imgU = calibratedPoint.x
        let imgV = calibratedPoint.y - macOffsetFractionY
        let sx = rect.minX + imgU * rect.width
        let sy = rect.minY + imgV * rect.height
        return CGPoint(
            x: min(max(sx, 26), screenSize.width - 26),
            y: min(max(sy, screenSize.height * 0.48), screenSize.height * 0.82)
        )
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
    public let actionTitle: String?
    public let actionId: String?

    public init(message: String, kind: ToastKind, actionTitle: String? = nil, actionId: String? = nil) {
        self.message = message
        self.kind = kind
        self.actionTitle = actionTitle
        self.actionId = actionId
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
        case (.auto):   return "arrow.triangle.branch"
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

/// 12 auto-detected user origin regions (synced 1:1 with macOS v1.4.0)
public enum OriginRegion: String, CaseIterable, Identifiable, Sendable {
    case crimea      = "crimea"
    case moscow      = "moscow"
    case spb         = "spb"
    case southRu     = "south_ru"
    case ural        = "ural"
    case siberia     = "siberia"
    case farEast     = "far_east"
    case uk          = "uk"
    case germany     = "germany"
    case turkey      = "turkey"
    case centralAsia = "central_asia"
    case usa         = "usa"

    public var id: String { rawValue }

    public func title(_ lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.crimea,      .ru): return "Крым"
        case (.crimea,      .en): return "Crimea"
        case (.moscow,      .ru): return "Москва"
        case (.moscow,      .en): return "Moscow"
        case (.spb,         .ru): return "Санкт-Петербург"
        case (.spb,         .en): return "St. Petersburg"
        case (.southRu,     .ru): return "Юг России"
        case (.southRu,     .en): return "Southern Russia"
        case (.ural,        .ru): return "Урал"
        case (.ural,        .en): return "Ural"
        case (.siberia,     .ru): return "Сибирь"
        case (.siberia,     .en): return "Siberia"
        case (.farEast,     .ru): return "Дальний Восток"
        case (.farEast,     .en): return "Far East"
        case (.uk,          .ru): return "Британия"
        case (.uk,          .en): return "Britain"
        case (.germany,     .ru): return "Германия"
        case (.germany,     .en): return "Germany"
        case (.turkey,      .ru): return "Турция"
        case (.turkey,      .en): return "Turkey"
        case (.centralAsia, .ru): return "Казахстан"
        case (.centralAsia, .en): return "Kazakhstan"
        case (.usa,         .ru): return "США"
        case (.usa,         .en): return "United States"
        }
    }

    /// Calibrated coordinates for each Earth projection (transformed via EarthBackdropProjection on iPhone)
    public func mapPoint(for projection: GlobeProjection) -> CGPoint {
        switch projection {
        case .atlantic:
            switch self {
            case .crimea:      return CGPoint(x: 0.906, y: 0.742)
            case .moscow:      return CGPoint(x: 0.858, y: 0.652)
            case .spb:         return CGPoint(x: 0.798, y: 0.602)
            case .southRu:     return CGPoint(x: 0.928, y: 0.732)
            case .ural:        return CGPoint(x: 0.928, y: 0.668)
            case .siberia:     return CGPoint(x: 0.936, y: 0.678)
            case .farEast:     return CGPoint(x: 0.942, y: 0.708)
            case .uk:          return CGPoint(x: 0.656, y: 0.664)
            case .germany:     return CGPoint(x: 0.722, y: 0.678)
            case .turkey:      return CGPoint(x: 0.892, y: 0.792)
            case .centralAsia: return CGPoint(x: 0.942, y: 0.728)
            case .usa:         return CGPoint(x: 0.194, y: 0.776)
            }
        case .eurasia:
            switch self {
            case .crimea:      return CGPoint(x: 0.242, y: 0.748)
            case .moscow:      return CGPoint(x: 0.292, y: 0.658)
            case .spb:         return CGPoint(x: 0.270, y: 0.612)
            case .southRu:     return CGPoint(x: 0.278, y: 0.735)
            case .ural:        return CGPoint(x: 0.405, y: 0.630)
            case .siberia:     return CGPoint(x: 0.555, y: 0.632)
            case .farEast:     return CGPoint(x: 0.848, y: 0.728)
            case .uk:          return CGPoint(x: 0.092, y: 0.698)
            case .germany:     return CGPoint(x: 0.145, y: 0.696)
            case .turkey:      return CGPoint(x: 0.225, y: 0.798)
            case .centralAsia: return CGPoint(x: 0.468, y: 0.718)
            case .usa:         return CGPoint(x: 0.068, y: 0.742)
            }
        }
    }

    public var mapPoint: CGPoint { mapPoint(for: .atlantic) }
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
    public let atlanticPoint: CGPoint
    public let eurasiaPoint: CGPoint

    public func country(_ lang: AppLanguage) -> String { lang == .ru ? countryRu : countryEn }
    public func city(_ lang: AppLanguage) -> String    { lang == .ru ? cityRu : cityEn }

    public func mapPoint(for projection: GlobeProjection) -> CGPoint {
        switch projection {
        case .atlantic: return atlanticPoint
        case .eurasia:  return eurasiaPoint
        }
    }
}

/// Zero-lag UIImage asset cache loaded strictly from Bundle.main
public enum EarthAssetCache {
    public static let wideEarth: UIImage? = {
        for name in ["earth_geo", "earth_wide"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "png"),
               let img = UIImage(contentsOfFile: url.path) {
                return img
            }
        }
        return nil
    }()

    public static let asiaEarth: UIImage? = {
        if let url = Bundle.main.url(forResource: "earth_asia", withExtension: "png"),
           let img = UIImage(contentsOfFile: url.path) {
            return img
        }
        return nil
    }()

    public static func earth(for projection: GlobeProjection) -> UIImage? {
        switch projection {
        case .atlantic: return wideEarth
        case .eurasia:  return asiaEarth ?? wideEarth
        }
    }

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
    public var unitKBps: String          { t("КБ/с", "KB/s") }
    public var unitMBps: String          { t("МБ/с", "MB/s") }
    public var unitMs: String            { t("мс", "ms") }

    public var btnConnect: String        { t("Подключить", "Connect") }
    public var btnConnecting: String     { t("Подключаем", "Connecting") }
    public var btnDisconnect: String     { t("Отключить", "Disconnect") }

    // 4-tab mobile navigation
    public var tabHome: String           { t("Главная", "Home") }
    public var tabSpeed: String          { t("Скорость", "Speed") }
    public var tabFeatures: String       { t("Функции", "Features") }
    public var tabSettings: String       { t("Настройки", "Settings") }

    // Badges & Unified Transport
    public var badgeAllApps: String      { t("Все приложения", "All Apps") }
    public var whitelistActiveBanner: String { t("Единый протокол активен", "Unified transport active") }
    public var whitelistReadyBanner: String  { t("Единый протокол · Wi-Fi и 5G", "Unified transport · Wi-Fi & 5G") }
    public var mobileBypassFeatureTitle: String { t("Единый протокол", "Unified Transport") }
    public var mobileBypassFeatureDesc: String  { t("Фрагментация SNI, авто-каскад, mapdns и защита IPv6 работают одинаково на Wi-Fi и 5G/LTE", "SNI fragmentation, auto-cascade, mapdns, and IPv6 protection across Wi-Fi and 5G/LTE") }
    public var channelDiagnosticsBtn: String { t("Диагностика канала", "Channel Diagnostics") }
    public var alwaysActiveTag: String   { t("Всегда активно", "Always active") }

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
    public var speedHintIdle: String     { t("Замер занимает около 10 секунд · пинг, загрузка и отдача", "Takes about 10 seconds · latency, download, and upload") }
    public var speedMeasuring: String    { t("Идёт живой замер канала…", "Measuring live connection…") }
    public var speedFailedToast: String  { t("Не удалось замерить скорость. Проверьте сеть", "Speed test could not reach servers. Check connection") }

    // Custom SOCKS5 Proxy over VPN
    public var proxyTitle: String        { t("Свой прокси поверх VPN", "Custom Proxy over VPN") }
    public var proxyCardTitle: String    { t("Свой прокси", "Custom Proxy") }
    public var proxySubtitleOff: String  { t("Личный резидентский SOCKS5 (чистый US ISP IP)", "Chain your own residential SOCKS5 proxy (clean ISP IP)") }
    public var proxyConfigure: String    { t("Настроить", "Configure") }
    public var proxyBadge: String        { t("Свой прокси", "Custom Proxy") }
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
    public var proxyModeAiDesc: String   { t("Claude, ChatGPT, Gemini и Google AI через прокси", "Claude, ChatGPT, Gemini, and Google AI via proxy") }
    public var proxyUnreachableTag: String { t("Не отвечает", "Unreachable") }
    public var proxyTestBtn: String      { t("Проверить прокси", "Test Proxy") }
    public var proxyTesting: String      { t("Проверяем…", "Testing…") }
    public var proxySaveBtn: String      { t("Сохранить и включить", "Save & Enable") }
    public var proxyCancelBtn: String    { t("Отмена", "Cancel") }
    public var proxyClearBtn: String     { t("Сбросить", "Clear") }
    public var proxyInvalidHint: String  { t("Введите корректный адрес и порт (1-65535)", "Enter a valid host and port (1-65535)") }
    public var proxyTestFailed: String   { t("Подключите Verge и проверьте адрес, порт и логин", "Connect Verge first or check host, port, and credentials") }
    public var keyboardDoneBtn: String   { t("Готово", "Done") }

    // Onboarding
    public var welcomeTitle: String      { t("Добро пожаловать в Verge", "Welcome to Verge") }
    public var welcomeSubtitle: String   { t("Введите ключ доступа или вставьте ссылку verge:// от вашего VPS", "Enter your access key or paste a verge:// link from your VPS") }
    public var keyPlaceholder: String    { t("Ключ или verge://...", "Key or verge://...") }
    public var pasteKeyBtn: String       { t("Вставить", "Paste") }
    public var activateBtn: String       { t("Активировать ключ", "Activate Key") }
    public var invalidKey: String        { t("Неверный ключ или ссылка verge://. Проверьте и попробуйте снова", "Invalid key or verge:// link. Check and try again") }
    public var congratsTitle: String     { t("Доступ открыт", "Access Ready") }
    public var congratsSub: String       { t("Разрешите VPN-профиль iOS и пользуйтесь интернетом без ограничений", "Allow the iOS VPN profile and enjoy unrestricted access") }
    public var openAppBtn: String        { t("Открыть Verge", "Open Verge") }

    // Location & Channel Diagnostics Sheet
    public var locationsTitle: String    { t("Сервер и канал", "Server & Channel") }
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

    public var diagTitle: String         { t("Диагностика канала", "Channel Diagnostics") }
    public var diagInterface: String     { t("Интерфейс", "Interface") }
    public var diagActiveSni: String     { t("Активный SNI", "Active SNI") }
    public var diagDnsMode: String       { t("Режим DNS", "DNS Mode") }
    public var diagMemory: String        { t("Память туннеля", "Tunnel RAM") }
    public var diagPoolReady: String     { t("Пул сокетов", "Warm Pool") }
    public var diagSniPrefTitle: String  { t("Приоритетный белый SNI", "Preferred Whitelist SNI") }
    public var diagSniAuto: String       { t("Авто", "Auto") }
    public var diagResetPoolBtn: String  { t("Сбросить пул и переподключить сокеты", "Flush Pool & Reconnect Sockets") }
    public var diagResetToast: String    { t("Пул сокетов сброшен, SNI обновлён", "Socket pool flushed, SNI refreshed") }

    // Features (3-tier hierarchy synced with macOS v1.4.0)
    public var featuresTitle: String     { t("Функции", "Features") }
    public var featuresSub: String       { t("Каждый переключатель напрямую управляет туннелем", "Every switch directly controls the live tunnel") }

    public var smartModeTitle: String    { t("Умный режим (для России)", "Smart Split Mode") }
    public var smartModeDesc: String     { t("Банки РФ, Госуслуги и Ozon идут напрямую, зарубеж - через туннель", "Russian banks and local sites go direct, global traffic via tunnel") }

    public var adBlockTitle: String      { t("Блокировка рекламы", "Ad & Tracker Blocker") }
    public var adBlockDesc: String       { t("Фильтрует баннеры и трекеры по базе 1 000+ доменов", "Blocks banners and hidden trackers across 1,000+ domains") }

    public var liveStatsAds: String      { t("Реклама", "Ads") }
    public var liveStatsVpn: String      { t("VPN", "VPN") }
    public var liveStatsDirect: String   { t("Напрямую", "Direct") }
    public var liveStatsRam: String      { t("Память", "RAM") }

    // Settings
    public var settingsTitle: String     { t("Настройки", "Settings") }
    public var settingsSub: String       { t("Оформление, ключ доступа и профиль iOS", "Appearance, access key, and iOS profile") }
    public var languageLabel: String     { t("Язык интерфейса", "Language") }
    public var themeLabel: String        { t("Тема и иконка приложения", "Theme & Home Screen Icon") }
    public var accessKeyLabel: String    { t("Ключ доступа", "Access Key") }
    public var keyActive: String         { t("Активен", "Active") }
    public var changeKeyBtn: String      { t("Сменить ключ", "Change Key") }
    public var copyKeyHint: String       { t("Скопировать ключ", "Copy key") }
    public var reinstallProfileBtn: String { t("Переустановить VPN-профиль iOS", "Reinstall iOS VPN Profile") }

    // Toasts & Errors
    public var toastKeyCopied: String    { t("Ключ доступа скопирован", "Access key copied") }
    public var toastConnected: String    { t("Защита активна", "Protection active") }
    public var toastConnectFail: String  { t("Не удалось запустить VPN. Проверьте сеть и разрешение iOS", "Could not start VPN. Check network and iOS VPN permission") }
    public var toastMissingConfig: String { t("Нет конфигурации сервера. Введите ключ или ссылку verge://", "Missing server configuration. Enter key or verge:// link") }
    public var toastProxySaved: String   { t("Свой прокси сохранён и применён", "Custom proxy saved and applied") }
    public var toastProfileReady: String { t("VPN-профиль iOS обновлён", "iOS VPN profile updated") }
    public var toastNeedCertNE: String   { t("Сертификату подписи нужен entitlement Network Extension", "Signing certificate requires Network Extension entitlement") }
    public var toastConfigImported: String { t("Конфигурация verge:// импортирована", "verge:// configuration imported") }
    public var toastCustomProxyFail: String { t("Свой прокси не отвечает. Отключите его", "Custom proxy unreachable. Disable it") }
    public var toastDisableProxyBtn: String { t("Отключить", "Disable") }

    // QR Scanner & Android TV Pairing
    public var tvCardTitle: String          { t("Android TV", "Android TV") }
    public var tvCardDesc: String           { t("Отправьте ключ на телевизор по QR-коду в одной сети Wi-Fi", "Send your key to a TV via QR code on the same Wi-Fi") }
    public var tvScanBtn: String            { t("Сканировать QR", "Scan QR Code") }
    public var qrTitle: String              { t("Сканировать QR", "Scan QR Code") }
    public var qrHint: String               { t("Наведите камеру на QR-код с экрана Android TV или ключ verge://", "Point camera at the Android TV QR code or a verge:// key") }
    public var qrPermissionTitle: String    { t("Нужен доступ к камере", "Camera Access Needed") }
    public var qrPermissionDesc: String     { t("Разрешите доступ к камере в Настройках iOS, чтобы сканировать QR-коды", "Allow camera access in iOS Settings to scan QR codes") }
    public var qrOpenSettingsBtn: String    { t("Открыть Настройки", "Open Settings") }
    public var qrConfirmTVTitle: String     { t("Передать ключ на ТВ?", "Send Key to TV?") }
    public var qrConfirmTVSend: String      { t("Передать ключ", "Send Key") }
    public var qrConfirmTVCancel: String    { t("Отмена", "Cancel") }
    public var qrSendingTV: String          { t("Передача ключа...", "Sending key...") }
    public var qrSentTVSuccess: String      { t("Ключ передан на ТВ", "Key sent to TV") }
    public var qrUnknownCode: String        { t("Это не QR-код Verge", "Not a Verge QR code") }
    public var qrNoActiveKey: String        { t("Сначала активируйте ключ на телефоне", "Activate a key on your phone first") }
    public var qrLocalOnlyError: String     { t("QR-код указывает не на локальную сеть", "QR code does not point to a local network") }
    public var qrTVUnreachable: String      { t("Телевизор не отвечает. Проверьте, что оба устройства в одной сети Wi-Fi", "TV unreachable. Make sure both devices are on the same Wi-Fi") }
    public var qrTVRejected: String         { t("Телевизор отклонил код. Обновите QR на экране ТВ", "TV rejected pairing. Refresh the QR on TV") }
}
