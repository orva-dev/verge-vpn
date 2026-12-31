import Foundation
import SwiftUI
import Darwin
import CryptoKit

enum TunnelState: Equatable {
    case disconnected
    case connecting
    case connected
}

enum SpeedTestPhase: Equatable {
    case idle
    case ping
    case download
    case upload
    case done

    var isRunning: Bool {
        self == .ping || self == .download || self == .upload
    }
}

enum CustomProxyMode: String, CaseIterable, Identifiable {
    case all = "all"
    case ai  = "ai"
    var id: String { rawValue }
}

enum ProxyCheckState: Equatable {
    case idle
    case testing
    case success(ip: String, country: String, city: String, isp: String, pingMs: Int)
    case failed(String)
}

enum ToastKind: Equatable {
    case info
    case success
    case warning
}

struct StatusToast: Equatable, Identifiable {
    let id = UUID()
    let message: String
    let kind: ToastKind
    let actionTitle: String?
    let actionId: String?

    init(message: String, kind: ToastKind, actionTitle: String? = nil, actionId: String? = nil) {
        self.message = message
        self.kind = kind
        self.actionTitle = actionTitle
        self.actionId = actionId
    }
}

enum OriginRegion: String, CaseIterable, Identifiable {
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

    var id: String { rawValue }

    func title(_ lang: AppLanguage) -> String {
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

    /// Calibrated normalized coordinates for each Earth projection (840x630 canvas, offset y:+44)
    func mapPoint(for projection: GlobeProjection) -> CGPoint {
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

    var mapPoint: CGPoint { mapPoint(for: .atlantic) }
}

struct ServerNode: Identifiable, Equatable {
    let id: UUID
    let countryRu: String
    let countryEn: String
    let cityRu: String
    let cityEn: String
    let ip: String
    let port: Int
    let sni: String
    let code: CountryCode
    var pingMs: Int
    var bars: Int
    let atlanticPoint: CGPoint
    let eurasiaPoint: CGPoint

    func country(_ lang: AppLanguage) -> String { lang == .ru ? countryRu : countryEn }
    func city(_ lang: AppLanguage) -> String    { lang == .ru ? cityRu : cityEn }

    func mapPoint(for projection: GlobeProjection) -> CGPoint {
        switch projection {
        case .atlantic: return atlanticPoint
        case .eurasia:  return eurasiaPoint
        }
    }
}

private struct LiveCryptoConfig: Codable {
    let psk: String
    let srv_pub: String
    let cli_priv: String
    let server_ip: String?
    let server_port: Int?
    let sni: String?
    let access_key_sha256: String?
    let country_ru: String?
    let country_en: String?
    let city_ru: String?
    let city_en: String?
}

private struct LiveStatsPayload: Codable {
    let tx: UInt64
    let rx: UInt64
    let vpn: UInt64
    let direct: UInt64
    let ads: UInt64
    let active: Int?
    let pool_ready: Int?
    let mobile_bypass: Int?
    let active_sni: String?
    let custom_proxy_fail: UInt64?
}

/// Captures exact 1-RTT HTTP response latency (responseStart - requestStart) excluding cold TCP/TLS setup
private final class PingMetricsCollector: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var samplesMs: [Int] = []

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let tx = metrics.transactionMetrics.last,
              let reqStart = tx.requestStartDate,
              let respStart = tx.responseStartDate else { return }
        let dt = respStart.timeIntervalSince(reqStart)
        if dt > 0.001 && dt < 5.0 {
            let ms = max(1, Int((dt * 1000.0).rounded()))
            lock.lock()
            samplesMs.append(ms)
            lock.unlock()
        }
    }

    func latestAndMedian() -> Int? {
        lock.lock()
        let copy = samplesMs
        lock.unlock()
        guard !copy.isEmpty else { return nil }
        let sorted = copy.sorted()
        return sorted[sorted.count / 2]
    }
}

/// Count delivered chunks without iterating every byte or retaining the response.
private final class DownloadMeter: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: Int64 = 0
    func value() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        return bytes
    }

    private var stopped = false
    func stop() {
        lock.lock()
        stopped = true
        lock.unlock()
    }

    func start(_ session: URLSession, fallback: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return }
        let endpoint = fallback ? "https://mensura.cdn-apple.com/api/v1/gm/large"
                                : "https://speed.cloudflare.com/__down?bytes=100000000"
        var request = URLRequest(url: URL(string: endpoint)!)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if fallback { request.setValue("bytes=0-99999999", forHTTPHeaderField: "Range") }
        session.dataTask(with: request).resume()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let code = (response as? HTTPURLResponse)?.statusCode
        completionHandler(code == 200 || code == 206 ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        bytes += Int64(data.count)
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        // A large transfer can finish before the measurement window ends.
        let fallback = task.originalRequest?.url?.host == "mensura.cdn-apple.com"
        if error == nil && task.countOfBytesReceived > 0 {
            start(session, fallback: fallback)
        } else if !fallback && (error as? URLError)?.code != .cancelled {
            start(session, fallback: true)
        } else if !fallback, let http = task.response as? HTTPURLResponse, http.statusCode >= 400 {
            start(session, fallback: true)
        }
    }
}

@MainActor
final class KestrelEngine: ObservableObject {
    static let promoDemoKey = "VRG-DEMO-2026-KEY1"
    private static let liveKeyDefaultsKey = "verge_access_key_v2"
    private static let placeholderServerIP = "YOUR_SERVER_IP"

#if VERGE_PROMO
    let isPromoBuild: Bool = true
#else
    let isPromoBuild: Bool = false
#endif

    // Onboarding / Activation
    @Published var isActivated: Bool = false
    @Published var activeKey: String = ""
    @Published var showCelebration: Bool = false

    // Personalization (persisted)
    @Published var language: AppLanguage = .ru {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: "verge_lang") }
    }
    @Published var theme: AppTheme = .emerald {
        didSet {
            UserDefaults.standard.set(theme.rawValue, forKey: "verge_theme")
            EarthAssetCache.applyDockIcon(for: theme)
        }
    }

    // Deep-link tab request (e.g. from macOS Menu Bar or keyboard shortcuts)
    @Published var requestedTab: AppTab? = nil

    // Quiet status toast (replaces silent failures or intrusive modal alerts)
    @Published var toast: StatusToast? = nil

    // Origin detection (~250 km region)
    @Published var originRegion: OriginRegion = .moscow {
        didSet { UserDefaults.standard.set(originRegion.rawValue, forKey: "verge_origin") }
    }
    @Published var detectedRegionNote: String = ""

    // Connection state & live telemetry
    @Published var state: TunnelState = .disconnected
    @Published var elapsedSeconds: Int = 0
    @Published var uploadVal: Int = 0
    @Published var uploadIsMB: Bool = false
    @Published var downloadVal: Int = 0
    @Published var downloadIsMB: Bool = false
    @Published var downHistory: [Double] = Array(repeating: 0.08, count: 22)
    @Published var upHistory: [Double]   = Array(repeating: 0.08, count: 22)
    @Published var blockedAdsCount: UInt64 = 0
    @Published var vpnConnsCount: UInt64 = 0
    @Published var directConnsCount: UInt64 = 0
    @Published var activeConnsCount: Int = 0

    var uploadUnit: String   { uploadIsMB ? l10n.unitMBps : l10n.unitKBps }
    var downloadUnit: String { downloadIsMB ? l10n.unitMBps : l10n.unitKBps }

    // 100% Real, engine-wired controls (zero placebo toggles)
    @Published var smartRouting: Bool = true {
        didSet {
            UserDefaults.standard.set(smartRouting, forKey: "verge_smart_ru")
            if isReadyForSideEffects { restartLiveProxyIfConnected() }
        }
    }
    @Published var adBlock: Bool = true {
        didSet {
            UserDefaults.standard.set(adBlock, forKey: "verge_adblock")
            if isReadyForSideEffects { restartLiveProxyIfConnected() }
        }
    }
    @Published var tunMode: Bool = false {
        didSet {
            guard oldValue != tunMode else { return }
            if isReadyForSideEffects && !isPromoBuild && tunMode && !tunServiceInstalled {
                // Never throw a surprise macOS osascript prompt in the user's face!
                // Show our clean in-app 1-time LaunchDaemon setup dialog instead.
                tunMode = false
                withAnimation(.spring(duration: 0.26, bounce: 0)) {
                    showTunInstallPrompt = true
                }
                return
            }
            UserDefaults.standard.set(tunMode, forKey: "verge_tun_mode_v2")
            if isReadyForSideEffects && !isPromoBuild && state == .connected {
                applyLiveTunToggle()
            }
        }
    }
    @Published var tunActive: Bool = false
    @Published var tunServiceInstalled: Bool = false
    @Published var isInstallingTunService: Bool = false
    @Published var showTunInstallPrompt: Bool = false
    @Published var cleanDns: Bool = true {
        didSet {
            UserDefaults.standard.set(cleanDns, forKey: "verge_clean_dns")
            if isReadyForSideEffects && !isPromoBuild && state == .connected && tunActive {
                applyLiveTunToggle()
            }
        }
    }
    @Published var autoConnect: Bool = false {
        didSet {
            UserDefaults.standard.set(autoConnect, forKey: "verge_auto_connect")
        }
    }
    @Published var whitelistBypass: Bool = true {
        didSet {
            guard oldValue != whitelistBypass else { return }
            UserDefaults.standard.set(whitelistBypass, forKey: "verge_unified_transport_v1")
            if isReadyForSideEffects {
                if isPromoBuild {
                    activeTunnelSni = (state == .connected && whitelistBypass) ? "max.ru" : ""
                } else {
                    restartLiveProxyIfConnected()
                }
                showToast(whitelistBypass ? l10n.toastWhitelistOn : l10n.toastWhitelistOff,
                          kind: whitelistBypass ? .success : .info,
                          duration: 2.8)
            }
        }
    }
    @Published var activeTunnelSni: String = ""
    @Published var tunnelPoolReady: Int = 0

    // Custom Residential SOCKS5 Proxy Chain over VPN
    @Published var customProxyEnabled: Bool = false {
        didSet {
            UserDefaults.standard.set(customProxyEnabled, forKey: "verge_cproxy_enabled")
            writeCustomProxyConfigFile()
            if isReadyForSideEffects { restartLiveProxyIfConnected() }
        }
    }
    @Published var customProxyMode: CustomProxyMode = .ai {
        didSet {
            UserDefaults.standard.set(customProxyMode.rawValue, forKey: "verge_cproxy_mode")
            writeCustomProxyConfigFile()
            if isReadyForSideEffects { restartLiveProxyIfConnected() }
        }
    }
    @Published var customProxyHost: String = ""
    @Published var customProxyPort: String = ""
    @Published var customProxyUser: String = ""
    @Published var customProxyPass: String = ""
    @Published var proxyCheckState: ProxyCheckState = .idle
    @Published var showProxySheet: Bool = false

    @Published var nodes: [ServerNode] = []
    @Published var selectedNodeIndex: Int = 0
    @Published var isRefreshingPings: Bool = false
    @Published var pingHistory: [Int] = []

    // Speed Test state
    @Published var speedPhase: SpeedTestPhase = .idle
    @Published var speedGaugeMbps: Double = 0.0
    @Published var speedPingMs: Int? = nil
    @Published var speedDownMbps: Double? = nil
    @Published var speedUpMbps: Double? = nil
    @Published var speedDownSamples: [Double] = []
    @Published var speedUpSamples: [Double] = []
    @Published var speedWasViaVerge: Bool = false
    @Published var speedTestedLocation: String = ""

    private var isReadyForSideEffects = false
    private var timer: Timer?
    private var autoPingTimer: Timer?
    private var toastTask: Task<Void, Never>?
    private var isWindowActiveAndVisible: Bool = true
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var connectTask: Task<Void, Never>?
    private var disconnectTask: Task<Void, Never>?
    private var restartProxyTask: Task<Void, Never>?
    private var speedTask: Task<Void, Never>?
    private var proxyProc: Process?
    private let engineUpdates = EngineUpdates.configured()
    private var updateTask: Task<Void, Never>?
    private var proxyLogHandle: FileHandle?
    private var liveKeys: LiveCryptoConfig?
    private var lastTxBytes: UInt64 = 0
    private var lastRxBytes: UInt64 = 0
    private var health = TunnelHealth()
    private var tunChangeTask: Task<Void, Never>?
    private var retryAttempt = 0
    private var boundInterface = ""
    private var boundAddress: in_addr_t?
    private var activeNetService: String = "Wi-Fi"
    private var proxiedServices: Set<String> = []
    private let statsPath = "/tmp/verge_live_stats.json"
    private let kestrelPidPath = "/tmp/verge_kestrel.pid"
    private let kestrelLogPath: String = {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Verge", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("kestrel.log").path
    }()
    private let customProxyConfPath: String = {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Verge", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("custom_proxy.conf").path
    }()
    private let userLiveConfigPath: String = {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Verge", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("live_config.json").path
    }()
    private nonisolated static let vergePortRange = 10808...10899
    private var activeSocksPort: Int = 10808
    private var activeHttpPort: Int  = 10809

    var l10n: L10n { L10n(lang: language) }
    var selectedNode: ServerNode { nodes[min(selectedNodeIndex, max(0, nodes.count - 1))] }

    var activeGlobeProjection: GlobeProjection {
        if selectedNode.code == .jp { return .eurasia }
        if selectedNode.code != .us {
            switch originRegion {
            case .ural, .siberia, .farEast, .centralAsia:
                return .eurasia
            default:
                break
            }
        }
        return .atlantic
    }

    var formattedTimer: String {
        let h = elapsedSeconds / 3600
        let m = (elapsedSeconds % 3600) / 60
        let s = elapsedSeconds % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    init() {
        let ud = UserDefaults.standard
        if let rawLang = ud.string(forKey: "verge_lang"), let savedLang = AppLanguage(rawValue: rawLang) {
            self.language = savedLang
        }
        if let rawTheme = ud.string(forKey: "verge_theme"), let savedTheme = AppTheme(rawValue: rawTheme) {
            self.theme = savedTheme
        }
        if let rawOrig = ud.string(forKey: "verge_origin"), let savedOrig = OriginRegion(rawValue: rawOrig) {
            self.originRegion = savedOrig
        }
        if ud.object(forKey: "verge_smart_ru") != nil {
            self.smartRouting = ud.bool(forKey: "verge_smart_ru")
        }
        if ud.object(forKey: "verge_adblock") != nil {
            self.adBlock = ud.bool(forKey: "verge_adblock")
        }
        if ud.object(forKey: "verge_tun_mode_v2") != nil {
            self.tunMode = ud.bool(forKey: "verge_tun_mode_v2")
        } else if ud.object(forKey: "verge_tun_mode") != nil {
            self.tunMode = ud.bool(forKey: "verge_tun_mode")
        }
        if ud.object(forKey: "verge_clean_dns") != nil {
            self.cleanDns = ud.bool(forKey: "verge_clean_dns")
        }
        if ud.object(forKey: "verge_auto_connect") != nil {
            self.autoConnect = ud.bool(forKey: "verge_auto_connect")
        }
        if ud.object(forKey: "verge_unified_transport_v1") != nil {
            self.whitelistBypass = ud.bool(forKey: "verge_unified_transport_v1")
        } else {
            self.whitelistBypass = true
        }

        if isPromoBuild {
            self.nodes = [
                ServerNode(id: UUID(), countryRu: "США",            countryEn: "United States",  cityRu: "Нью-Йорк",  cityEn: "New York",  ip: "198.51.100.11", port: 443, sni: "dl.google.com", code: .us, pingMs: 76,  bars: 4, atlanticPoint: CGPoint(x: 0.194, y: 0.776), eurasiaPoint: CGPoint(x: 0.068, y: 0.742)),
                ServerNode(id: UUID(), countryRu: "Германия",       countryEn: "Germany",        cityRu: "Франкфурт", cityEn: "Frankfurt", ip: "198.51.100.22", port: 443, sni: "dl.google.com", code: .de, pingMs: 42,  bars: 4, atlanticPoint: CGPoint(x: 0.722, y: 0.678), eurasiaPoint: CGPoint(x: 0.145, y: 0.696)),
                ServerNode(id: UUID(), countryRu: "Финляндия",      countryEn: "Finland",        cityRu: "Хельсинки", cityEn: "Helsinki",  ip: "198.51.100.33", port: 443, sni: "dl.google.com", code: .fi, pingMs: 31,  bars: 4, atlanticPoint: CGPoint(x: 0.775, y: 0.596), eurasiaPoint: CGPoint(x: 0.252, y: 0.606)),
                ServerNode(id: UUID(), countryRu: "Великобритания", countryEn: "United Kingdom", cityRu: "Лондон",    cityEn: "London",    ip: "203.0.113.44",  port: 443, sni: "dl.google.com", code: .gb, pingMs: 54,  bars: 4, atlanticPoint: CGPoint(x: 0.656, y: 0.664), eurasiaPoint: CGPoint(x: 0.092, y: 0.698)),
                ServerNode(id: UUID(), countryRu: "Япония",         countryEn: "Japan",          cityRu: "Токио",     cityEn: "Tokyo",     ip: "203.0.113.55",  port: 443, sni: "dl.google.com", code: .jp, pingMs: 142, bars: 3, atlanticPoint: CGPoint(x: 0.922, y: 0.812), eurasiaPoint: CGPoint(x: 0.922, y: 0.812))
            ]
            self.pingHistory = [78, 76, 75, 77, 74, 76, 75, 76]
        } else {
            // Production Live build: server endpoint and access key hash are read from bundled live_config.json
            loadLiveKeys()
            let srvIP   = liveKeys?.server_ip?.trimmingCharacters(in: .whitespacesAndNewlines)
            let effIP   = (srvIP?.isEmpty == false) ? srvIP! : Self.placeholderServerIP
            let effPort = liveKeys?.server_port ?? 443
            let effSni  = (liveKeys?.sni?.isEmpty == false) ? liveKeys!.sni! : "dl.google.com"
            let cRu     = liveKeys?.country_ru ?? "США"
            let cEn     = liveKeys?.country_en ?? "United States"
            let cityRu  = liveKeys?.city_ru ?? "Нью-Йорк"
            let cityEn  = liveKeys?.city_en ?? "New York"

            let (code, atlPt, eurPt) = Self.inferCountryAndCoords(countryRu: cRu, countryEn: cEn)
            self.nodes = [
                ServerNode(id: UUID(), countryRu: cRu, countryEn: cEn, cityRu: cityRu, cityEn: cityEn, ip: effIP, port: effPort, sni: effSni, code: code, pingMs: 144, bars: 4, atlanticPoint: atlPt, eurasiaPoint: eurPt)
            ]
            self.pingHistory = [144]
            if let updates = engineUpdates {
                updateTask = Task.detached(priority: .utility) {
                    while !Task.isCancelled {
                        try? await updates.refresh()
                        try? await Task.sleep(for: .seconds(6 * 3600))
                    }
                }
            }
            loadSavedCustomProxy()
            recoverOrphanedSystemProxyAsync()
            refreshTunServiceStatusAsync()
            measureRealPings()
            if let saved = ud.string(forKey: Self.liveKeyDefaultsKey) {
                if FileManager.default.fileExists(atPath: userLiveConfigPath),
                   effIP != Self.placeholderServerIP,
                   saved.hasPrefix("VERGE-SELFHOST-") {
                    self.activeKey = saved
                    self.isActivated = true
                } else if let expectedHash = liveKeys?.access_key_sha256?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                          !expectedHash.isEmpty,
                          Self.sha256Hex(saved) == expectedHash {
                    self.activeKey = saved
                    self.isActivated = true
                }
            }
        }

        isReadyForSideEffects = true
        setupWindowLifecycleObservers()
        startAutoPingTimer()

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            EarthAssetCache.applyDockIcon(for: self.theme)
            if self.autoConnect && self.isActivated && self.state == .disconnected {
                self.startConnect()
            }
        }
        detectApproximateOrigin()
    }

    func showToast(_ message: String, kind: ToastKind = .info, duration: Double = 3.6,
                   actionTitle: String? = nil, actionId: String? = nil) {
        toastTask?.cancel()
        withAnimation(.spring(duration: 0.28, bounce: 0)) {
            toast = StatusToast(message: message, kind: kind, actionTitle: actionTitle, actionId: actionId)
        }
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.22)) {
                    self?.toast = nil
                }
            }
        }
    }

    func handleToastAction(_ actionId: String) {
        if actionId == "disable_custom_proxy" {
            customProxyEnabled = false
            withAnimation(.easeOut(duration: 0.2)) { toast = nil }
        } else if actionId == "install_tun" {
            withAnimation(.easeOut(duration: 0.2)) { toast = nil }
            if !isPromoBuild && !tunServiceInstalled {
                withAnimation(.spring(duration: 0.26, bounce: 0)) {
                    showTunInstallPrompt = true
                }
            } else {
                tunMode = true
            }
        }
    }

    private func loadLiveKeys() {
        let userURL = URL(fileURLWithPath: userLiveConfigPath)
        if let data = try? Data(contentsOf: userURL),
           let cfg = try? JSONDecoder().decode(LiveCryptoConfig.self, from: data),
           Self.isValidLiveConfig(cfg) {
            self.liveKeys = cfg
            return
        }
        guard let url = Bundle.main.url(forResource: "live_config", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let cfg = try? JSONDecoder().decode(LiveCryptoConfig.self, from: data) else {
            return
        }
        self.liveKeys = cfg
    }

    private static func isHex64(_ s: String) -> Bool {
        guard s.count == 64 else { return false }
        return s.unicodeScalars.allSatisfy {
            ($0.value >= 48 && $0.value <= 57) ||
            ($0.value >= 65 && $0.value <= 70) ||
            ($0.value >= 97 && $0.value <= 102)
        }
    }

    private static func isValidLiveConfig(_ cfg: LiveCryptoConfig) -> Bool {
        let ip = cfg.server_ip?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return isHex64(cfg.psk) && isHex64(cfg.srv_pub) && isHex64(cfg.cli_priv) &&
               !ip.isEmpty && ip != placeholderServerIP
    }

    /// Parses a self-hosted `verge://<base64url-json>` access link or raw JSON config
    private static func parseVergeConfigPayload(_ raw: String) -> LiveCryptoConfig? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let jsonData: Data?
        if trimmed.lowercased().hasPrefix("verge://") {
            let body = String(trimmed.dropFirst("verge://".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            var b64 = body
                .replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/")
            let rem = b64.count % 4
            if rem > 0 { b64 += String(repeating: "=", count: 4 - rem) }
            jsonData = Data(base64Encoded: b64)
        } else if trimmed.hasPrefix("{") && trimmed.hasSuffix("}") {
            jsonData = trimmed.data(using: .utf8)
        } else {
            return nil
        }

        guard let data = jsonData,
              let cfg = try? JSONDecoder().decode(LiveCryptoConfig.self, from: data),
              isValidLiveConfig(cfg) else {
            return nil
        }
        return cfg
    }

    private static func inferCountryAndCoords(countryRu: String, countryEn: String) -> (CountryCode, CGPoint, CGPoint) {
        let s = "\(countryRu) \(countryEn)".lowercased()
        if s.contains("япон") || s.contains("japan") || s.contains("tokyo") {
            return (.jp, CGPoint(x: 0.922, y: 0.812), CGPoint(x: 0.922, y: 0.812))
        }
        if s.contains("герм") || s.contains("german") || s.contains("frankfurt") {
            return (.de, CGPoint(x: 0.722, y: 0.678), CGPoint(x: 0.145, y: 0.696))
        }
        if s.contains("финл") || s.contains("finland") || s.contains("helsinki") {
            return (.fi, CGPoint(x: 0.775, y: 0.596), CGPoint(x: 0.252, y: 0.606))
        }
        if s.contains("брит") || s.contains("united kingdom") || s.contains("london") || s.contains("uk") {
            return (.gb, CGPoint(x: 0.656, y: 0.664), CGPoint(x: 0.092, y: 0.698))
        }
        if s.contains("швец") || s.contains("sweden") || s.contains("stockholm") {
            return (.se, CGPoint(x: 0.748, y: 0.598), CGPoint(x: 0.228, y: 0.610))
        }
        return (.us, CGPoint(x: 0.194, y: 0.776), CGPoint(x: 0.068, y: 0.742))
    }

    private func applyNodeFromConfig(_ cfg: LiveCryptoConfig) {
        let effIP   = cfg.server_ip?.trimmingCharacters(in: .whitespacesAndNewlines) ?? Self.placeholderServerIP
        let effPort = cfg.server_port ?? 443
        let effSni  = (cfg.sni?.isEmpty == false) ? cfg.sni! : "dl.google.com"
        let cRu     = cfg.country_ru ?? "Свой сервер"
        let cEn     = cfg.country_en ?? "Custom VPS"
        let cityRu  = cfg.city_ru ?? effIP
        let cityEn  = cfg.city_en ?? effIP
        let (code, atlPt, eurPt) = Self.inferCountryAndCoords(countryRu: cRu, countryEn: cEn)
        self.nodes = [
            ServerNode(id: UUID(), countryRu: cRu, countryEn: cEn, cityRu: cityRu, cityEn: cityEn,
                       ip: effIP, port: effPort, sni: effSni, code: code, pingMs: 80, bars: 4,
                       atlanticPoint: atlPt, eurasiaPoint: eurPt)
        ]
        self.selectedNodeIndex = 0
        self.pingHistory = [80]
        measureRealPings()
    }

    private static func sha256Hex(_ s: String) -> String {
        let digest = SHA256.hash(data: Data(s.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func activate(key raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !isPromoBuild, let imported = Self.parseVergeConfigPayload(trimmed) {
            if let encoded = try? JSONEncoder().encode(imported) {
                try? encoded.write(to: URL(fileURLWithPath: userLiveConfigPath), options: .atomic)
                chmod(userLiveConfigPath, 0o600)
            }
            self.liveKeys = imported
            applyNodeFromConfig(imported)
            let label = "VERGE-SELFHOST-\(imported.server_ip ?? "VPS")"
            activeKey = label
            UserDefaults.standard.set(label, forKey: Self.liveKeyDefaultsKey)
            withAnimation(.spring(duration: 0.45, bounce: 0)) {
                showCelebration = true
            }
            return true
        }

        let clean = trimmed.uppercased()
        if isPromoBuild {
            guard clean == Self.promoDemoKey || (clean.hasPrefix("VRG-") && clean.count >= 12) else {
                return false
            }
        } else {
            guard let expectedHash = liveKeys?.access_key_sha256?
                    .trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  !expectedHash.isEmpty,
                  Self.sha256Hex(clean) == expectedHash else {
                return false
            }
        }
        activeKey = clean
        if !isPromoBuild {
            UserDefaults.standard.set(clean, forKey: Self.liveKeyDefaultsKey)
        }
        withAnimation(.spring(duration: 0.45, bounce: 0)) {
            showCelebration = true
        }
        return true
    }

    func finishCelebration() {
        withAnimation(.spring(duration: 0.42, bounce: 0)) {
            showCelebration = false
            isActivated = true
        }
    }

    func resetKey() {
        disconnect()
        if !isPromoBuild {
            UserDefaults.standard.removeObject(forKey: Self.liveKeyDefaultsKey)
            if FileManager.default.fileExists(atPath: userLiveConfigPath) {
                try? FileManager.default.removeItem(atPath: userLiveConfigPath)
                liveKeys = nil
                loadLiveKeys()
            }
        }
        withAnimation(.spring(duration: 0.35, bounce: 0)) {
            isActivated = false
            showCelebration = false
            activeKey = ""
        }
    }

    func detectApproximateOrigin() {
        guard state == .disconnected else { return }
        Task {
            // Direct ephemeral session with proxy disabled so we never detect the VPN exit IP as user's origin
            let cfg = URLSessionConfiguration.ephemeral
            cfg.connectionProxyDictionary = [:]
            cfg.timeoutIntervalForRequest = 3.5
            cfg.timeoutIntervalForResource = 4.5
            let session = URLSession(configuration: cfg)
            defer { session.invalidateAndCancel() }

            let endpoints = ["https://ipwho.is/", "https://get.geojs.io/v1/ip/geo.json"]
            for rawUrl in endpoints {
                guard let url = URL(string: rawUrl) else { continue }
                var req = URLRequest(url: url, timeoutInterval: 3.5)
                req.cachePolicy = .reloadIgnoringLocalCacheData
                do {
                    let (data, _) = try await session.data(for: req)
                    if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        let lat: Double? = (json["latitude"] as? Double)
                            ?? (json["latitude"] as? String).flatMap(Double.init)
                        let lon: Double? = (json["longitude"] as? Double)
                            ?? (json["longitude"] as? String).flatMap(Double.init)
                        if let lat, let lon {
                            let mapped = Self.bucketRegion(lat: lat, lon: lon)
                            await MainActor.run {
                                guard self.state == .disconnected else { return }
                                self.originRegion = mapped
                                self.detectedRegionNote = "IP ~250 km"
                            }
                            return
                        }
                    }
                } catch {
                    continue
                }
            }
        }
    }

    private static func bucketRegion(lat: Double, lon: Double) -> OriginRegion {
        if lon < -30.0 { return .usa }
        if lat >= 44.0 && lat <= 46.6 && lon >= 32.0 && lon <= 36.8 { return .crimea }
        if lat >= 42.5 && lat <= 48.5 && lon >= 36.8 && lon <= 45.5 { return .southRu }
        if lat >= 36.0 && lat <= 42.5 && lon >= 26.0 && lon <= 45.0 { return .turkey }
        if lat >= 58.0 && lat <= 62.5 && lon >= 27.0 && lon <= 34.5 { return .spb }
        if lat >= 52.0 && lat <= 58.5 && lon >= 33.5 && lon <= 46.0 { return .moscow }
        if lat >= 49.5 && lat <= 60.5 && lon >= -10.5 && lon <= 2.5 { return .uk }
        if lat >= 42.0 && lat <= 56.5 && lon >= 2.5 && lon <= 26.0  { return .germany }
        if lat >= 40.0 && lat <= 52.0 && lon >= 46.5 && lon <= 88.0 { return .centralAsia }
        if lat >= 52.0 && lat <= 68.0 && lon >= 46.0 && lon <= 68.0 { return .ural }
        if lat >= 42.0 && lat <= 68.0 && lon >= 115.0 && lon <= 165.0 { return .farEast }
        if lat >= 50.0 && lat <= 72.0 && lon >= 68.0 && lon <= 115.0 { return .siberia }
        return .moscow
    }

    // MARK: - Native Ultra-Accurate TCP RTT Ping (Zero fork/exec overhead)
    private nonisolated static func tcpPingMs(host: String, port: UInt16, timeoutMs: Int32 = 2200) -> Int? {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, "\(port)", &hints, &res) == 0, let addr = res else { return nil }
        defer { freeaddrinfo(addr) }

        let fd = socket(addr.pointee.ai_family, addr.pointee.ai_socktype, addr.pointee.ai_protocol)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        let t0 = CFAbsoluteTimeGetCurrent()
        let r = connect(fd, addr.pointee.ai_addr, addr.pointee.ai_addrlen)
        if r == 0 {
            return max(1, Int((CFAbsoluteTimeGetCurrent() - t0) * 1000.0))
        }
        guard errno == EINPROGRESS else { return nil }

        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let pr = poll(&pfd, 1, timeoutMs)
        guard pr > 0 else { return nil }

        var err: Int32 = 0
        var elen = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &elen) == 0, err == 0 else { return nil }
        return max(1, Int((CFAbsoluteTimeGetCurrent() - t0) * 1000.0))
    }

    func measureRealPings(silent: Bool = false) {
        if !silent { isRefreshingPings = true }
        if isPromoBuild {
            Task {
                if !silent { try? await Task.sleep(nanoseconds: 420_000_000) }
                await MainActor.run {
                    for i in self.nodes.indices {
                        let jitter = Int.random(in: -2...2)
                        let next = max(18, min(180, self.nodes[i].pingMs + jitter))
                        self.nodes[i].pingMs = next
                        self.nodes[i].bars = next < 95 ? 4 : (next < 165 ? 3 : 2)
                    }
                    self.recordPingSample(self.selectedNode.pingMs)
                    if !silent { self.isRefreshingPings = false }
                }
            }
            return
        }
        let snapshot = nodes.enumerated().map { ($0.offset, $0.element.ip, UInt16($0.element.port)) }
        let group = DispatchGroup()
        for (idx, host, port) in snapshot {
            if host.isEmpty || host == Self.placeholderServerIP { continue }
            group.enter()
            DispatchQueue.global(qos: .background).async { [weak self] in
                defer { group.leave() }
                if let ms = Self.tcpPingMs(host: host, port: port, timeoutMs: 1200) {
                    Task { @MainActor in
                        guard let self, idx < self.nodes.count else { return }
                        self.nodes[idx].pingMs = ms
                        self.nodes[idx].bars = ms < 155 ? 4 : (ms < 210 ? 3 : 2)
                        if idx == self.selectedNodeIndex {
                            self.recordPingSample(ms)
                        }
                    }
                }
            }
        }
        if !silent {
            group.notify(queue: .main) { [weak self] in
                self?.isRefreshingPings = false
            }
        }
    }

    private func recordPingSample(_ ms: Int) {
        pingHistory.append(ms)
        if pingHistory.count > 16 {
            pingHistory.removeFirst(pingHistory.count - 16)
        }
    }

    // MARK: - 5-Second Lightweight Auto-Ping (Paused during Speed Test & when minimized/inactive)
    private func setupWindowLifecycleObservers() {
        let nc = NotificationCenter.default
        let obs1 = nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.isWindowActiveAndVisible = true
                if let self, self.isActivated, !self.speedPhase.isRunning {
                    self.measureRealPings(silent: true)
                }
            }
        }
        let obs2 = nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.isWindowActiveAndVisible = false }
        }
        let obs3 = nc.addObserver(forName: NSWindow.didMiniaturizeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.isWindowActiveAndVisible = false }
        }
        let obs4 = nc.addObserver(forName: NSWindow.didDeminiaturizeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.isWindowActiveAndVisible = true }
        }
        lifecycleObservers = [obs1, obs2, obs3, obs4]
    }

    private func startAutoPingTimer() {
        autoPingTimer?.invalidate()
        autoPingTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                guard self.isActivated,
                      self.isWindowActiveAndVisible,
                      !self.speedPhase.isRunning,
                      !self.isRefreshingPings else {
                    return
                }
                self.measureRealPings(silent: true)
            }
        }
    }

    // MARK: - Custom Residential SOCKS5 Proxy Management
    var hasValidCustomProxy: Bool {
        let h = customProxyHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = Int(customProxyPort.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        return !h.isEmpty && p >= 1 && p <= 65535
    }

    var customProxyShortSummary: String {
        guard hasValidCustomProxy else { return l10n.proxySubtitleOff }
        let modeText = customProxyMode == .all ? l10n.proxyModeAll : l10n.proxyModeAi
        if case .success(_, let country, _, _, let ping) = proxyCheckState {
            return "\(country) · \(customProxyHost):\(customProxyPort) · \(ping) \(l10n.speedUnitMs) · \(modeText)"
        }
        return "\(customProxyHost):\(customProxyPort) · \(modeText)"
    }

    private func loadSavedCustomProxy() {
        let ud = UserDefaults.standard
        self.customProxyHost = ud.string(forKey: "verge_cproxy_host") ?? ""
        self.customProxyPort = ud.string(forKey: "verge_cproxy_port") ?? ""
        self.customProxyUser = ud.string(forKey: "verge_cproxy_user") ?? ""
        self.customProxyPass = ud.string(forKey: "verge_cproxy_pass") ?? ""
        if let m = ud.string(forKey: "verge_cproxy_mode"), let mode = CustomProxyMode(rawValue: m) {
            self.customProxyMode = mode
        }
        self.customProxyEnabled = ud.bool(forKey: "verge_cproxy_enabled") && hasValidCustomProxy
        writeCustomProxyConfigFile()
    }

    func saveCustomProxy(host: String, port: String, user: String, pass: String, mode: CustomProxyMode, enable: Bool) {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = port.trimmingCharacters(in: .whitespacesAndNewlines)
        let u = user.trimmingCharacters(in: .whitespacesAndNewlines)
        let pw = pass.trimmingCharacters(in: .whitespacesAndNewlines)
        customProxyHost = h
        customProxyPort = p
        customProxyUser = u
        customProxyPass = pw
        let ud = UserDefaults.standard
        ud.set(h, forKey: "verge_cproxy_host")
        ud.set(p, forKey: "verge_cproxy_port")
        ud.set(u, forKey: "verge_cproxy_user")
        ud.set(pw, forKey: "verge_cproxy_pass")
        customProxyMode = mode
        customProxyEnabled = enable && hasValidCustomProxy
        writeCustomProxyConfigFile()
        restartLiveProxyIfConnected()
        showToast(l10n.toastProxySaved, kind: .success)
    }

    func clearCustomProxy() {
        customProxyHost = ""
        customProxyPort = ""
        customProxyUser = ""
        customProxyPass = ""
        proxyCheckState = .idle
        let ud = UserDefaults.standard
        ud.removeObject(forKey: "verge_cproxy_host")
        ud.removeObject(forKey: "verge_cproxy_port")
        ud.removeObject(forKey: "verge_cproxy_user")
        ud.removeObject(forKey: "verge_cproxy_pass")
        customProxyEnabled = false
        writeCustomProxyConfigFile()
    }

    static func parseProxyString(_ raw: String) -> (host: String, port: String, user: String, pass: String)? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        for prefix in ["socks5h://", "socks5://", "socks://", "http://", "https://"] {
            if s.lowercased().hasPrefix(prefix) {
                s = String(s.dropFirst(prefix.count))
                break
            }
        }
        if let slash = s.firstIndex(of: "/") {
            s = String(s[..<slash])
        }

        if let atIdx = s.lastIndex(of: "@") {
            let auth = String(s[..<atIdx])
            let addr = String(s[s.index(after: atIdx)...])
            let addrParts = addr.split(separator: ":", maxSplits: 1).map(String.init)
            guard addrParts.count == 2, let p = Int(addrParts[1]), p > 0, p <= 65535 else { return nil }
            let authParts = auth.split(separator: ":", maxSplits: 1).map(String.init)
            let user = authParts.first ?? ""
            let pass = authParts.count > 1 ? authParts[1] : ""
            return (addrParts[0], "\(p)", user, pass)
        }

        let parts = s.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 4, let p = Int(parts[1]), p > 0, p <= 65535 {
            return (parts[0], "\(p)", parts[2], parts[3])
        }
        if parts.count == 2, let p = Int(parts[1]), p > 0, p <= 65535 {
            return (parts[0], "\(p)", "", "")
        }
        return nil
    }

    private func writeCustomProxyConfigFile() {
        let modeStr = (customProxyEnabled && hasValidCustomProxy) ? customProxyMode.rawValue : "off"
        let content = """
        mode=\(modeStr)
        host=\(customProxyHost)
        port=\(customProxyPort)
        user=\(customProxyUser)
        pass=\(customProxyPass)
        """
        try? content.write(toFile: customProxyConfPath, atomically: true, encoding: .utf8)
        chmod(customProxyConfPath, 0o600)
    }

    func testCustomProxy(host: String, port: String, user: String, pass: String) {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let p = Int(port.trimmingCharacters(in: .whitespacesAndNewlines)), !h.isEmpty, p > 0, p <= 65535 else {
            proxyCheckState = .failed(l10n.proxyInvalidHint)
            return
        }
        proxyCheckState = .testing

        if isPromoBuild {
            Task {
                try? await Task.sleep(nanoseconds: 750_000_000)
                await MainActor.run {
                    self.proxyCheckState = .success(ip: h, country: self.language == .ru ? "США" : "United States",
                                                    city: "Washington DC", isp: "Residential US ISP", pingMs: 36)
                }
            }
            return
        }

        let testConf = "/tmp/verge_proxy_test_\(Int.random(in: 1000...9999)).conf"
        let cfgText = "mode=all\nhost=\(h)\nport=\(p)\nuser=\(user)\npass=\(pass)\n"
        try? cfgText.write(toFile: testConf, atomically: true, encoding: .utf8)
        chmod(testConf, 0o600)

        let node = selectedNode
        let keys = liveKeys
        let bin = Bundle.main.url(forResource: "kestrel-proxy", withExtension: nil)
        let failMsg = l10n.proxyTestFailed
        let useWhitelist = whitelistBypass

        Task.detached(priority: .userInitiated) {
            defer { try? FileManager.default.removeItem(atPath: testConf) }
            guard let bin, let keys,
                  let (testSocksPort, testHttpPort) = Self.allocateFreePortPair(startingAt: 18850, maxPort: 18950) else {
                await MainActor.run { self.proxyCheckState = .failed(failMsg) }
                return
            }

            let proc = Process()
            proc.executableURL = bin
            proc.arguments = [
                "client", "\(testSocksPort)", "\(testHttpPort)",
                node.ip, "\(node.port)", node.sni,
                keys.psk, keys.srv_pub, keys.cli_priv,
                "0", "0", "-", "-", testConf
            ]
            var env = ProcessInfo.processInfo.environment
            let (physIface, _) = Self.detectPhysicalInterfaceAndGateway()
            if !physIface.isEmpty {
                env["KESTREL_BIND_IF"] = physIface
            }
            env["KESTREL_MOBILE_BYPASS"] = useWhitelist ? "1" : "0"
            proc.environment = env
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            do {
                try proc.run()
            } catch {
                await MainActor.run { self.proxyCheckState = .failed(failMsg) }
                return
            }
            defer {
                if proc.isRunning { proc.terminate(); proc.waitUntilExit() }
            }

            try? await Task.sleep(nanoseconds: 450_000_000)

            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 9
            cfg.timeoutIntervalForResource = 11
            cfg.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPEnable as String: 1,
                kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
                kCFNetworkProxiesHTTPPort as String: testHttpPort,
                kCFNetworkProxiesHTTPSEnable as String: 1,
                kCFNetworkProxiesHTTPSProxy as String: "127.0.0.1",
                kCFNetworkProxiesHTTPSPort as String: testHttpPort
            ]
            let session = URLSession(configuration: cfg)
            defer { session.invalidateAndCancel() }

            let t0 = CFAbsoluteTimeGetCurrent()
            guard let url = URL(string: "https://ipwho.is/"),
                  let (data, resp) = try? await session.data(from: url),
                  let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let ip = json["ip"] as? String else {
                await MainActor.run { self.proxyCheckState = .failed(failMsg) }
                return
            }
            let rtt = max(1, Int((CFAbsoluteTimeGetCurrent() - t0) * 1000.0))
            let country = (json["country"] as? String) ?? (json["country_code"] as? String) ?? "US"
            let city = (json["city"] as? String) ?? (json["region"] as? String) ?? ""
            let conn = json["connection"] as? [String: Any]
            let isp = (conn?["isp"] as? String) ?? "ISP"

            await MainActor.run {
                self.proxyCheckState = .success(ip: ip, country: country, city: city, isp: isp, pingMs: rtt)
            }
        }
    }

    // MARK: - Connect / Disconnect
    func toggleConnection() {
        switch state {
        case .disconnected: startConnect()
        case .connecting, .connected: disconnect()
        }
    }

    private func startConnect(attempt: Int = 0) {
        connectTask?.cancel()
        restartProxyTask?.cancel()
        retryAttempt = attempt
        let cleanup = disconnectTask

        if !isPromoBuild {
            let node = selectedNode
            guard liveKeys != nil, !node.ip.isEmpty, node.ip != Self.placeholderServerIP else {
                showToast(l10n.toastNoLiveCfg, kind: .warning)
                return
            }
        }

        withAnimation(.spring(duration: 0.28, bounce: 0)) {
            state = .connecting
            elapsedSeconds = 0
            uploadVal = 0; uploadIsMB = false
            downloadVal = 0; downloadIsMB = false
            blockedAdsCount = 0
            vpnConnsCount = 0
            directConnsCount = 0
            activeConnsCount = 0
        }

        if isPromoBuild {
            connectTask = Task {
                try? await Task.sleep(nanoseconds: 820_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.spring(duration: 0.40, bounce: 0)) {
                    state = .connected
                    tunActive = tunMode
                    activeTunnelSni = whitelistBypass ? "max.ru" : ""
                    uploadVal = 24; uploadIsMB = true
                    downloadVal = 300; downloadIsMB = true
                    blockedAdsCount = 14
                    vpnConnsCount = 38
                    directConnsCount = 11
                    downHistory = [0.28,0.40,0.48,0.55,0.62,0.58,0.72,0.78,0.74,0.85,0.82,0.88,0.84,0.79,0.86,0.90,0.85,0.89,0.92,0.86,0.88,0.90]
                    upHistory   = [0.16,0.22,0.28,0.25,0.34,0.31,0.38,0.36,0.42,0.39,0.44,0.41,0.46,0.40,0.43,0.47,0.42,0.44,0.48,0.43,0.45,0.44]
                }
                startPromoTelemetry()
            }
        } else {
            connectTask = Task {
                // Detached teardown cannot be cancelled while modifying system settings.
                // Never hand its PID file, stats or ports to the next generation early.
                await cleanup?.value
                guard !Task.isCancelled else { return }
                disconnectTask = nil
                if attempt > 0 {
                    try? await Task.sleep(for: .seconds(TunnelHealth.delay(attempt: attempt)))
                    guard !Task.isCancelled else { return }
                }
                // Detect active network service & physical NIC off the main thread (zero UI freeze)
                let netInfo = await Task.detached(priority: .userInitiated) {
                    Self.detectActiveNetworkServiceAndInterface()
                }.value
                guard !Task.isCancelled else { return }
                if !netInfo.service.isEmpty {
                    self.activeNetService = netInfo.service
                }

                await stopLiveKestrelDaemonAsync()
                guard !Task.isCancelled else { return }

                // Allocate a guaranteed-free local port pair (10808..10899) with up to 3 race-safe attempts
                var startedDaemon = false
                var searchFrom = 10808
                for _ in 0..<3 {
                    guard !Task.isCancelled else { return }
                    let pair = await Task.detached(priority: .userInitiated) {
                        Self.allocateFreePortPair(startingAt: searchFrom, maxPort: 10899)
                    }.value
                    guard !Task.isCancelled else { return }
                    guard let pair else { break }
                    self.activeSocksPort = pair.socks
                    self.activeHttpPort = pair.http

                    if await launchEngine(physIface: netInfo.iface, timeoutMs: 9000) {
                        startedDaemon = true
                        break
                    }
                    guard !Task.isCancelled else { return }
                    if proxyProc?.isRunning == true { break }
                    searchFrom = pair.http + 1
                }

                guard !Task.isCancelled else { return }
                if !startedDaemon {
                    if autoConnect || attempt < 2 {
                        retryConnection()
                        return
                    }
                    showToast(proxyProc == nil ? l10n.toastPortBusy : l10n.toastConnectFail,
                              kind: .warning, duration: 4.5)
                    disconnect()
                    return
                }

                let svc = self.activeNetService
                let hPort = self.activeHttpPort
                let sPort = self.activeSocksPort
                var usePureTun = false

                if tunMode {
                    let daemonAlive = await Task.detached(priority: .userInitiated) {
                        Self.pingTunDaemonSync()
                    }.value
                    guard !Task.isCancelled else { return }
                    self.tunServiceInstalled = daemonAlive
                    if daemonAlive {
                        // Pure L3 TUN mode (like iOS NEPacketTunnel & Shadowrocket): keep System Proxy OFF
                        // so Electron/Antigravity/gRPC/browsers route cleanly via utun + mapdns with zero double-proxying.
                        await Task.detached(priority: .userInitiated) {
                            Self.disableAllVergeSystemProxiesSync(extraServices: [svc])
                        }.value
                        guard !Task.isCancelled else { return }
                        let startedTun = await startLiveTunHelper(physGateway: netInfo.gw)
                        guard !Task.isCancelled else { return }
                        if startedTun {
                            usePureTun = true
                            self.tunActive = true
                            self.proxiedServices.removeAll()
                            showToast(l10n.toastTunReady, kind: .success, duration: 3.0)
                        } else {
                            self.tunActive = false
                            showToast(l10n.toastTunFallback, kind: .warning, duration: 4.5)
                        }
                    } else {
                        self.tunActive = false
                        showToast(l10n.toastTunFallback, kind: .warning, duration: 4.5)
                    }
                } else {
                    self.tunActive = false
                }

                if !usePureTun {
                    self.proxiedServices.insert(svc)
                    await Task.detached(priority: .userInitiated) {
                        Self.applyMacSystemProxySync(services: [svc], httpPort: hPort, socksPort: sPort)
                    }.value
                    guard !Task.isCancelled else { return }
                    if !self.tunServiceInstalled {
                        showToast(
                            l10n.toastProxyNeedsTun,
                            kind: .info,
                            duration: 6.0,
                            actionTitle: l10n.toastEnableTunBtn,
                            actionId: "install_tun"
                        )
                    }
                }
                withAnimation(.spring(duration: 0.40, bounce: 0)) {
                    state = .connected
                    downHistory = Array(repeating: 0.08, count: 22)
                    upHistory   = Array(repeating: 0.08, count: 22)
                }
                startLiveTelemetry()
            }
        }
    }

    private func retryConnection() {
        let next = min(retryAttempt + 1, 5)
        disconnect()
        if next == 1 { showToast(l10n.toastRetry, kind: .warning) }
        startConnect(attempt: next)
    }

    private func applyLiveTunToggle() {
        let previous = tunChangeTask
        previous?.cancel()
        tunChangeTask = Task { [weak self] in
            await previous?.value
            guard !Task.isCancelled, let self, self.state == .connected, !self.isPromoBuild else { return }
            let netInfo = await Task.detached(priority: .userInitiated) {
                Self.detectActiveNetworkServiceAndInterface()
            }.value
            guard !Task.isCancelled, self.state == .connected else { return }
            if !netInfo.service.isEmpty { self.activeNetService = netInfo.service }
            let svc = self.activeNetService
            let hPort = self.activeHttpPort
            let sPort = self.activeSocksPort

            if self.tunMode {
                let ok = await self.startLiveTunHelper(physGateway: netInfo.gw)
                guard !Task.isCancelled, self.state == .connected else { return }
                self.tunActive = ok
                if ok {
                    let servicesToClean = self.proxiedServices.isEmpty ? [svc] : Array(self.proxiedServices)
                    self.proxiedServices.removeAll()
                    await Task.detached(priority: .userInitiated) {
                        Self.disableAllVergeSystemProxiesSync(extraServices: servicesToClean)
                    }.value
                    self.showToast(self.l10n.toastTunReady, kind: .success, duration: 3.2)
                } else {
                    self.tunMode = false
                    self.showToast(self.l10n.toastTunFallback, kind: .warning, duration: 4.5)
                }
            } else {
                await self.stopLiveTunHelperIfNeededAsync()
                guard !Task.isCancelled, self.state == .connected else { return }
                self.tunActive = false
                self.proxiedServices.insert(svc)
                await Task.detached(priority: .userInitiated) {
                    Self.applyMacSystemProxySync(services: [svc], httpPort: hPort, socksPort: sPort)
                }.value
            }
        }
    }

    func disconnect() {
        stopSpeedTest()
        let pending = [connectTask, restartProxyTask, tunChangeTask].compactMap { $0 }
        pending.forEach { $0.cancel() }
        connectTask = nil
        restartProxyTask = nil
        tunChangeTask = nil
        timer?.invalidate()
        timer = nil

        let wasTun = tunActive
        tunActive = false
        activeTunnelSni = ""
        tunnelPoolReady = 0
        health = TunnelHealth()
        withAnimation(.spring(duration: 0.28, bounce: 0)) {
            state = .disconnected
            elapsedSeconds = 0
            uploadVal = 0; uploadIsMB = false
            downloadVal = 0; downloadIsMB = false
            activeConnsCount = 0
        }

        if !isPromoBuild {
            let servicesToClean = proxiedServices.isEmpty ? [activeNetService] : Array(proxiedServices)
            proxiedServices.removeAll()
            let pidFile = kestrelPidPath
            let stFile = statsPath
            let existingProc = proxyProc
            proxyProc = nil
            try? proxyLogHandle?.close()
            proxyLogHandle = nil

            let previous = disconnectTask
            disconnectTask = Task.detached(priority: .userInitiated) {
                await previous?.value
                for task in pending { await task.value }
                if wasTun || FileManager.default.fileExists(atPath: "/tmp/verge_tun.pid") ||
                   FileManager.default.fileExists(atPath: "/tmp/verge_tun_state.env") {
                    Self.stopTunViaDaemonSync()
                }
                Self.disableAllVergeSystemProxiesSync(extraServices: servicesToClean)
                Self.terminateKestrelProcessSync(proc: existingProc, pidPath: pidFile, statsPath: stFile)
            }
        }
    }

    func cleanupOnExit() {
        updateTask?.cancel()
        autoPingTimer?.invalidate()
        autoPingTimer = nil
        toastTask?.cancel()
        connectTask?.cancel()
        restartProxyTask?.cancel()
        tunChangeTask?.cancel()
        stopSpeedTest()
        if !isPromoBuild {
            let servicesToClean = proxiedServices.isEmpty ? [activeNetService] : Array(proxiedServices)
            proxiedServices.removeAll()
            if tunActive || FileManager.default.fileExists(atPath: "/tmp/verge_tun.pid") ||
               FileManager.default.fileExists(atPath: "/tmp/verge_tun_state.env") {
                Self.stopTunViaDaemonSync()
            }
            Self.disableAllVergeSystemProxiesSync(extraServices: servicesToClean)
            Self.terminateKestrelProcessSync(proc: proxyProc,
                                             pidPath: kestrelPidPath, statsPath: statsPath)
            proxyProc = nil
            try? proxyLogHandle?.close()
            proxyLogHandle = nil
        }
    }

    // MARK: - Built-in Speed Test (Cloudflare + Apple CDN fallback)
    func toggleSpeedTest() {
        if speedPhase.isRunning {
            stopSpeedTest()
        } else {
            startSpeedTest()
        }
    }

    func stopSpeedTest() {
        speedTask?.cancel()
        speedTask = nil
        if speedPhase.isRunning {
            withAnimation(.easeOut(duration: 0.24)) {
                speedPhase = (speedDownMbps != nil || speedPingMs != nil) ? .done : .idle
                speedGaugeMbps = speedDownMbps ?? 0
            }
        }
    }

    func startSpeedTest() {
        speedTask?.cancel()
        let viaVerge = (state == .connected)
        let locLabel = viaVerge
            ? "\(selectedNode.country(language)), \(selectedNode.city(language))"
            : ""

        withAnimation(.easeOut(duration: 0.22)) {
            speedWasViaVerge = viaVerge
            speedTestedLocation = locLabel
            speedPhase = .ping
            speedGaugeMbps = 0
            speedPingMs = nil
            speedDownMbps = nil
            speedUpMbps = nil
            speedDownSamples = []
            speedUpSamples = []
        }

        if isPromoBuild {
            speedTask = Task { [weak self] in
                await self?.runPromoSpeedTest()
            }
        } else {
            speedTask = Task { [weak self] in
                await self?.runLiveSpeedTest(viaVerge: viaVerge)
            }
        }
    }

    private func runPromoSpeedTest() async {
        let basePing = max(18, min(95, selectedNode.pingMs - 14))
        let targetDown = selectedNode.code == .us ? 312.0 : (selectedNode.code == .fi ? 364.0 : 338.0)
        let targetUp   = selectedNode.code == .us ? 148.0 : 176.0

        for step in 0..<11 {
            guard !Task.isCancelled else { return }
            let jitter = Int.random(in: -3...4)
            let p = max(14, basePing + (step < 4 ? (12 - step * 3) : jitter))
            withAnimation(.easeOut(duration: 0.14)) {
                self.speedPingMs = p
            }
            try? await Task.sleep(nanoseconds: 95_000_000)
        }
        guard !Task.isCancelled else { return }

        withAnimation(.easeOut(duration: 0.2)) { self.speedPhase = .download }
        var downHist: [Double] = []
        for step in 1...28 {
            guard !Task.isCancelled else { return }
            let frac = Double(step) / 28.0
            let curve = 1.0 - exp(-frac * 4.4)
            let wave = sin(Double(step) * 0.65) * 9.0 + Double.random(in: -5.5...6.5)
            let val = max(12.0, targetDown * curve + wave * curve)
            downHist.append(min(1.0, val / 400.0))
            withAnimation(.easeOut(duration: 0.11)) {
                self.speedGaugeMbps = val
                self.speedDownMbps = val
                self.speedDownSamples = downHist
            }
            try? await Task.sleep(nanoseconds: 95_000_000)
        }
        guard !Task.isCancelled else { return }

        withAnimation(.easeOut(duration: 0.2)) {
            self.speedPhase = .upload
            self.speedGaugeMbps = 0
        }
        try? await Task.sleep(nanoseconds: 140_000_000)

        var upHist: [Double] = []
        for step in 1...22 {
            guard !Task.isCancelled else { return }
            let frac = Double(step) / 22.0
            let curve = 1.0 - exp(-frac * 4.0)
            let wave = cos(Double(step) * 0.7) * 6.0 + Double.random(in: -3.5...4.5)
            let val = max(8.0, targetUp * curve + wave * curve)
            upHist.append(min(1.0, val / 240.0))
            withAnimation(.easeOut(duration: 0.11)) {
                self.speedGaugeMbps = val
                self.speedUpMbps = val
                self.speedUpSamples = upHist
            }
            try? await Task.sleep(nanoseconds: 95_000_000)
        }
        guard !Task.isCancelled else { return }

        withAnimation(.spring(duration: 0.35, bounce: 0)) {
            self.speedPhase = .done
            self.speedGaugeMbps = self.speedDownMbps ?? targetDown
        }
    }

    private func makeSpeedSession(viaVerge: Bool, delegate: URLSessionDelegate? = nil) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.urlCache = nil
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 12
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        ]
        if viaVerge {
            cfg.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPEnable as String: 1,
                kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
                kCFNetworkProxiesHTTPPort as String: activeHttpPort,
                kCFNetworkProxiesHTTPSEnable as String: 1,
                kCFNetworkProxiesHTTPSProxy as String: "127.0.0.1",
                kCFNetworkProxiesHTTPSPort as String: activeHttpPort
            ]
        } else {
            cfg.connectionProxyDictionary = [:]
        }
        return URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
    }

    private func runLiveSpeedTest(viaVerge: Bool) async {
        let metricsCollector = PingMetricsCollector()
        let pingSession = makeSpeedSession(viaVerge: viaVerge, delegate: metricsCollector)
        let session = makeSpeedSession(viaVerge: viaVerge)
        defer {
            pingSession.invalidateAndCancel()
            session.invalidateAndCancel()
        }

        // Phase 1: Honest 1-RTT ping using URLSessionTaskTransactionMetrics (responseStart - requestStart)
        if let pingURL = URL(string: "https://speed.cloudflare.com/__down?bytes=0") {
            var pingReq = URLRequest(url: pingURL)
            pingReq.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            pingReq.setValue("https://speed.cloudflare.com/", forHTTPHeaderField: "Referer")
            pingReq.setValue("keep-alive", forHTTPHeaderField: "Connection")
            _ = try? await pingSession.data(for: pingReq)

            for _ in 0..<4 {
                guard !Task.isCancelled else { return }
                if let (_, resp) = try? await pingSession.data(for: pingReq),
                   let http = resp as? HTTPURLResponse, http.statusCode == 200,
                   let med = metricsCollector.latestAndMedian() {
                    withAnimation(.easeOut(duration: 0.14)) {
                        self.speedPingMs = med
                    }
                }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        guard !Task.isCancelled else { return }

        // Separate sessions prevent HTTP/2 from multiplexing every transfer onto one TCP window.
        withAnimation(.easeOut(duration: 0.2)) {
            self.speedPhase = .download
            self.speedGaugeMbps = 0
        }
        let downCounter = DownloadMeter()
        let downloads = (0..<6).map { _ in makeSpeedSession(viaVerge: viaVerge, delegate: downCounter) }
        func stopDownloads() {
            downCounter.stop()
            downloads.forEach { $0.invalidateAndCancel() }
        }
        let downStart = ProcessInfo.processInfo.systemUptime
        downloads.forEach { downCounter.start($0) }

        var downSamples: [Double] = []
        var prevBytes: Int64 = 0
        var prevTime = downStart
        var smoothMbps: Double = 0
        var steadyStartBytes: Int64 = 0
        var steadyStartTime: Double = 0

        // Two seconds for TCP slow start and CDN fallback, then six seconds of sustained transfer.
        for tick in 1...76 {
            guard !Task.isCancelled else { stopDownloads(); return }
            try? await Task.sleep(nanoseconds: 105_000_000)
            let now = ProcessInfo.processInfo.systemUptime
            let cur = downCounter.value()
            let dt = max(0.05, now - prevTime)
            let instMbps = Double(cur - prevBytes) * 8.0 / dt / 1_000_000.0
            prevBytes = cur
            prevTime = now

            if tick >= 19 && tick <= 41 && cur > 0 && steadyStartTime == 0 {
                steadyStartBytes = cur
                steadyStartTime = now
            }
            smoothMbps = (smoothMbps == 0) ? instMbps : (smoothMbps * 0.62 + instMbps * 0.38)
            let shown = max(0.0, smoothMbps)
            let maxScale = max(60.0, (downSamples.max() ?? 0.5) * 120.0, shown * 1.25)
            downSamples.append(min(1.0, max(0.06, shown / maxScale)))
            if downSamples.count > 28 { downSamples.removeFirst() }

            withAnimation(.easeOut(duration: 0.12)) {
                self.speedGaugeMbps = shown
                self.speedDownMbps = shown
                self.speedDownSamples = downSamples
            }
        }
        stopDownloads()

        let finalDownTime = ProcessInfo.processInfo.systemUptime
        let finalDownBytes = downCounter.value()
        let avgDown: Double = {
            if steadyStartTime > 0 && finalDownTime > steadyStartTime + 0.5 && finalDownBytes > steadyStartBytes {
                return Double(finalDownBytes - steadyStartBytes) * 8.0 / (finalDownTime - steadyStartTime) / 1_000_000.0
            }
            return Double(finalDownBytes) * 8.0 / max(0.2, finalDownTime - downStart) / 1_000_000.0
        }()
        withAnimation(.easeOut(duration: 0.2)) {
            self.speedDownMbps = finalDownBytes > 0 ? avgDown : nil
        }
        guard !Task.isCancelled else { return }

        // Phase 3: Honest Upload (1MB chunks via POST to Cloudflare __up for ~3.8s)
        withAnimation(.easeOut(duration: 0.2)) {
            self.speedPhase = .upload
            self.speedGaugeMbps = 0
        }
        try? await Task.sleep(nanoseconds: 140_000_000)

        let upURL = URL(string: "https://speed.cloudflare.com/__up")!
        let payload = Data(repeating: 0x5A, count: 1_048_576)
        var upSamples: [Double] = []
        var upRates: [Double] = []
        var smoothUp: Double = 0
        let upDeadline = CFAbsoluteTimeGetCurrent() + 3.8

        for _ in 0..<8 {
            guard !Task.isCancelled && CFAbsoluteTimeGetCurrent() < upDeadline else { break }
            var req = URLRequest(url: upURL)
            req.httpMethod = "POST"
            req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            req.setValue("https://speed.cloudflare.com/", forHTTPHeaderField: "Referer")
            let t0 = CFAbsoluteTimeGetCurrent()
            do {
                let (_, resp) = try await session.upload(for: req, from: payload)
                if let http = resp as? HTTPURLResponse, http.statusCode == 200 {
                    let dt = max(0.04, CFAbsoluteTimeGetCurrent() - t0)
                    let mbps = Double(payload.count) * 8.0 / dt / 1_000_000.0
                    upRates.append(mbps)
                    smoothUp = (smoothUp == 0) ? mbps : (smoothUp * 0.5 + mbps * 0.5)
                    let scale = max(40.0, smoothUp * 1.35)
                    upSamples.append(min(1.0, max(0.08, smoothUp / scale)))
                    withAnimation(.easeOut(duration: 0.16)) {
                        self.speedGaugeMbps = smoothUp
                        self.speedUpMbps = smoothUp
                        self.speedUpSamples = upSamples
                    }
                }
            } catch {
                break
            }
        }
        guard !Task.isCancelled else { return }

        let finalUp: Double? = upRates.isEmpty ? nil : (upRates.reduce(0, +) / Double(upRates.count))
        withAnimation(.spring(duration: 0.35, bounce: 0)) {
            if let u = finalUp { self.speedUpMbps = u }
            self.speedPhase = .done
            self.speedGaugeMbps = self.speedDownMbps ?? 0
        }
    }

    func selectNode(index: Int) {
        guard index >= 0 && index < nodes.count else { return }
        let wasConnected = (state == .connected)
        let basePing = nodes[index].pingMs
        withAnimation(.spring(duration: 0.32, bounce: 0)) {
            selectedNodeIndex = index
            pingHistory = [basePing - 1, basePing, basePing + 1, basePing]
        }
        if wasConnected {
            disconnect()
            startConnect()
        }
    }

    private func restartLiveProxyIfConnected(recovering: Bool = false) {
        guard !isPromoBuild && state == .connected else { return }
        let previous = restartProxyTask
        previous?.cancel()
        restartProxyTask = Task { [weak self] in
            await previous?.value
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, let self, self.state == .connected else { return }
            defer { if !Task.isCancelled { self.restartProxyTask = nil } }
            if recovering {
                self.stopSpeedTest()
                self.state = .connecting
                self.showToast(self.l10n.toastRetry, kind: .warning)
            }
            let expected: TunnelState = recovering ? .connecting : .connected
            let netInfo = await Task.detached(priority: .userInitiated) {
                Self.detectActiveNetworkServiceAndInterface()
            }.value
            guard !Task.isCancelled, self.state == expected else { return }
            if recovering && netInfo.iface != self.boundInterface {
                self.retryConnection()
                return
            }
            await self.stopLiveKestrelDaemonAsync()
            guard !Task.isCancelled, self.state == expected else { return }
            let ok = await self.launchEngine(physIface: netInfo.iface, timeoutMs: 9000)
            guard !Task.isCancelled, self.state == expected else { return }
            if !ok || (recovering && !Self.tunProcessAlive()) {
                self.retryConnection()
            } else if recovering {
                self.state = .connected
                self.showToast(self.l10n.toastTunReady, kind: .success)
            }
        }
    }

    // MARK: - Dynamic Free Local Port Allocator (Eliminates Address-Already-In-Use)
    private nonisolated static func isLocalPortFree(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port)).bigEndian
        inet_pton(AF_INET, "127.0.0.1", &addr.sin_addr)
        let res = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                bind(fd, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return res == 0
    }

    private nonisolated static func allocateFreePortPair(startingAt startPort: Int, maxPort: Int) -> (socks: Int, http: Int)? {
        var p = startPort
        while p + 1 <= maxPort {
            if isLocalPortFree(p) && isLocalPortFree(p + 1) {
                return (p, p + 1)
            }
            p += 2
        }
        return nil
    }

    // MARK: - Real Kestrel C99 Proxy Subprocess + macOS System Proxy
    private func openKestrelLogHandle() -> FileHandle? {
        FileManager.default.createFile(atPath: kestrelLogPath, contents: nil, attributes: nil)
        guard let fh = FileHandle(forWritingAtPath: kestrelLogPath) else { return nil }
        try? fh.truncate(atOffset: 0)
        return fh
    }

    private func launchEngine(physIface: String, timeoutMs: Int) async -> Bool {
        var failedRevision: Int?
        if let updates = engineUpdates, let candidate = updates.candidate() {
            if startLiveKestrelDaemon(physIface: physIface, bin: candidate.url),
               await waitForTunnelReady(timeoutMs: timeoutMs) { return true }
            guard !Task.isCancelled else { return false }
            failedRevision = candidate.revision
            await stopLiveKestrelDaemonAsync()
        }
        guard !Task.isCancelled,
              let bin = Bundle.main.url(forResource: "kestrel-proxy", withExtension: nil),
              startLiveKestrelDaemon(physIface: physIface, bin: bin) else { return false }
        let ready = await waitForTunnelReady(timeoutMs: timeoutMs)
        // A network outage can affect both binaries. Do not blacklist an update in that case.
        if ready, !Task.isCancelled, let failedRevision { engineUpdates?.reject(failedRevision) }
        return ready
    }

    private func startLiveKestrelDaemon(physIface: String, bin: URL) -> Bool {
        guard let keys = liveKeys else {
            return false
        }
        try? FileManager.default.removeItem(atPath: statsPath)
        lastTxBytes = 0
        lastRxBytes = 0
        health = TunnelHealth()

        writeCustomProxyConfigFile()
        let node = selectedNode
        let proc = Process()
        proc.executableURL = bin
        let adListPath = Bundle.main.url(forResource: "adblock", withExtension: "list")?.path ?? "-"
        proc.arguments = [
            "client",
            "\(activeSocksPort)",
            "\(activeHttpPort)",
            node.ip,
            "\(node.port)",
            node.sni,
            keys.psk,
            keys.srv_pub,
            keys.cli_priv,
            smartRouting ? "1" : "0",
            adBlock ? "1" : "0",
            statsPath,
            adListPath,
            customProxyConfPath
        ]
        // Bind outgoing kestrel sockets to the physical NIC (IP_BOUND_IF)
        // so L3 TUN mode (utun) NEVER loops server or DIRECT traffic!
        var env = ProcessInfo.processInfo.environment
        boundInterface = physIface
        boundAddress = Self.interfaceAddress(physIface)
        if !physIface.isEmpty {
            env["KESTREL_BIND_IF"] = physIface
        }
        // Unified Kestrel v6 Transport (3-segment SNI fragmentation + whitelist cascade) ON by default
        env["KESTREL_MOBILE_BYPASS"] = whitelistBypass ? "1" : "0"
        env.removeValue(forKey: "KESTREL_WHITELIST_SNI")
        proc.environment = env
        // Never use unread Pipe() here - a full 64KB pipe buffer blocks kestrel-proxy forever!
        proc.standardOutput = FileHandle.nullDevice
        try? proxyLogHandle?.close()
        proxyLogHandle = openKestrelLogHandle()
        proc.standardError = proxyLogHandle ?? FileHandle.nullDevice
        do {
            try proc.run()
            self.proxyProc = proc
            try? "\(proc.processIdentifier)\n".write(toFile: kestrelPidPath, atomically: true, encoding: .utf8)
            return true
        } catch {
            try? proxyLogHandle?.close()
            proxyLogHandle = nil
            return false
        }
    }

    /// Waits for kestrel-proxy to both listen locally AND complete at least one real encrypted
    /// handshake with the VPS (pool_ready > 0 in stats_file) BEFORE enabling macOS system proxy.
    private func waitForTunnelReady(timeoutMs: Int) async -> Bool {
        let port = UInt16(activeHttpPort)
        let stPath = statsPath
        let deadline = CFAbsoluteTimeGetCurrent() + Double(timeoutMs) / 1000.0
        var localListening = false

        while CFAbsoluteTimeGetCurrent() < deadline {
            if Task.isCancelled { return false }
            if let p = proxyProc, !p.isRunning { return false }

            if !localListening {
                localListening = await Task.detached(priority: .userInitiated) {
                    Self.tcpPingMs(host: "127.0.0.1", port: port, timeoutMs: 250) != nil
                }.value
            }

            if localListening,
               let data = try? Data(contentsOf: URL(fileURLWithPath: stPath)),
               let st = try? JSONDecoder().decode(LiveStatsPayload.self, from: data),
               let ready = st.pool_ready, ready > 0 {
                self.tunnelPoolReady = ready
                if let sni = st.active_sni, !sni.isEmpty {
                    self.activeTunnelSni = sni
                }
                return true
            }
            try? await Task.sleep(nanoseconds: 120_000_000)
        }
        return false
    }

    // MARK: - Native macOS All-Apps L3 TUN Mode (utun + SNI sniffing)
    private nonisolated static func shellOut(_ launchPath: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: launchPath)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
        } catch {
            return ""
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private nonisolated static func detectPhysicalInterfaceAndGateway() -> (iface: String, gw: String) {
        let tbl = shellOut("/usr/sbin/netstat", ["-rn", "-f", "inet"])
        for line in tbl.split(separator: "\n") {
            let cols = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            if cols.count >= 4 && cols[0] == "default"
                && !cols[3].hasPrefix("utun") && !cols[3].hasPrefix("lo")
                && !cols[1].hasPrefix("link#") {
                return (cols[3], cols[1])
            }
        }
        let out = shellOut("/sbin/route", ["-n", "get", "1.1.1.1"])
        var gw = ""
        var iface = ""
        for line in out.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("gateway:") {
                let v = trimmed.replacingOccurrences(of: "gateway:", with: "").trimmingCharacters(in: .whitespaces)
                if !v.isEmpty && !v.hasPrefix("link#") { gw = v }
            } else if trimmed.hasPrefix("interface:") {
                let v = trimmed.replacingOccurrences(of: "interface:", with: "").trimmingCharacters(in: .whitespaces)
                if !v.hasPrefix("utun") && !v.hasPrefix("lo") { iface = v }
            }
        }
        if iface.isEmpty {
            for candidate in ["en0", "en1", "en2", "en3", "en4", "en5", "en6", "en7"] {
                let ip = shellOut("/usr/sbin/ipconfig", ["getifaddr", candidate])
                if !ip.isEmpty && !ip.hasPrefix("169.254.") {
                    iface = candidate
                    break
                }
            }
        }
        return (iface, gw)
    }

    /// Maps the live physical NIC (Wi-Fi, iPhone USB, USB/Thunderbolt Ethernet, etc.) to its exact macOS networksetup service name.
    private nonisolated static func detectActiveNetworkServiceAndInterface() -> (service: String, iface: String, gw: String) {
        let (iface, gw) = detectPhysicalInterfaceAndGateway()
        let hwOut = shellOut("/usr/sbin/networksetup", ["-listallhardwareports"])
        let svcOut = shellOut("/usr/sbin/networksetup", ["-listallnetworkservices"])
        let enabledServices = Set(
            svcOut.split(separator: "\n")
                .map { String($0).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("An asterisk") && !$0.hasPrefix("*") }
        )

        var currentPort = ""
        if !iface.isEmpty {
            for line in hwOut.split(separator: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("Hardware Port:") {
                    currentPort = trimmed.replacingOccurrences(of: "Hardware Port:", with: "").trimmingCharacters(in: .whitespaces)
                } else if trimmed.hasPrefix("Device:") {
                    let dev = trimmed.replacingOccurrences(of: "Device:", with: "").trimmingCharacters(in: .whitespaces)
                    if dev == iface && enabledServices.contains(currentPort) {
                        return (currentPort, iface, gw)
                    }
                }
            }
        }

        if enabledServices.contains("Wi-Fi") {
            return ("Wi-Fi", iface, gw)
        }
        if let first = enabledServices.sorted().first {
            return (first, iface, gw)
        }
        return ("Wi-Fi", iface, gw)
    }

    /// Cleans up orphaned Verge system proxies (127.0.0.1:10808..10899) and stale TUN state left behind by an unclean crash or reboot.
    private func recoverOrphanedSystemProxyAsync() {
        let pidFile = kestrelPidPath
        let stFile = statsPath
        disconnectTask = Task.detached(priority: .utility) {
            let netInfo = Self.detectActiveNetworkServiceAndInterface()
            await MainActor.run {
                if !netInfo.service.isEmpty { self.activeNetService = netInfo.service }
            }

            // If a previous Verge kestrel-proxy died unexpectedly, clean up stale TUN + proxies across all services
            let hasLiveOwnKestrel: Bool = {
                guard let raw = try? String(contentsOfFile: pidFile, encoding: .utf8),
                      let pid = Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines)),
                      pid > 1 else {
                    return false
                }
                return Self.isKestrelProcess(pid)
            }()

            if !hasLiveOwnKestrel {
                if FileManager.default.fileExists(atPath: "/tmp/verge_tun.pid") ||
                   FileManager.default.fileExists(atPath: "/tmp/verge_tun_state.env") {
                    Self.stopTunViaDaemonSync()
                }
                Self.disableAllVergeSystemProxiesSync(extraServices: [])
                try? FileManager.default.removeItem(atPath: pidFile)
                try? FileManager.default.removeItem(atPath: stFile)
            }
        }
    }

    // MARK: - Passwordless L3 TUN Control via Installed LaunchDaemon (/var/run/verge_tun.sock)
    private nonisolated static let tunSocketPath = "/var/run/verge_tun.sock"

    private nonisolated static func sendTunDaemonCommandSync(_ command: String, timeoutSec: Int = 5) -> String? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var tv = timeval(tv_sec: timeoutSec, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(tunSocketPath.utf8CString)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxLen else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { rawBuf in
            for i in 0..<pathBytes.count {
                rawBuf[i] = UInt8(bitPattern: pathBytes[i])
            }
        }

        let connectRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                connect(fd, saPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connectRes == 0 else { return nil }

        let payload = Array((command + "\n").utf8)
        let sent = payload.withUnsafeBytes { ptr in
            write(fd, ptr.baseAddress, payload.count)
        }
        guard sent == payload.count else { return nil }

        var buf = [UInt8](repeating: 0, count: 128)
        let n = read(fd, &buf, buf.count - 1)
        guard n > 0 else { return nil }
        return String(bytes: buf[0..<n], encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private nonisolated static func pingTunDaemonSync() -> Bool {
        return sendTunDaemonCommandSync("PING", timeoutSec: 1) == "PONG"
    }

    private nonisolated static func stopTunViaDaemonSync() {
        _ = sendTunDaemonCommandSync("STOP", timeoutSec: 4)
    }

    func refreshTunServiceStatusAsync() {
        guard !isPromoBuild else {
            tunServiceInstalled = true
            return
        }
        Task.detached(priority: .utility) {
            let alive = Self.pingTunDaemonSync()
            await MainActor.run {
                self.tunServiceInstalled = alive
                if alive && UserDefaults.standard.object(forKey: "verge_tun_mode_v2") == nil {
                    self.tunMode = true
                }
            }
        }
    }

    /// One-time privileged installation of /Library/LaunchDaemons/io.verge.kestrel.tun.plist.
    /// After this single approval, all future TUN start/stop operations happen via UNIX socket with ZERO password prompts!
    func installTunService() {
        guard !isPromoBuild, !isInstallingTunService else { return }
        guard let daemonSrc = Bundle.main.url(forResource: "verge-tun-daemon", withExtension: nil)?.path,
              let helperSrc = Bundle.main.url(forResource: "verge_tun_helper", withExtension: "sh")?.path,
              let tunSrc    = Bundle.main.url(forResource: "hev-socks5-tunnel", withExtension: nil)?.path else {
            showToast(l10n.toastTunFallback, kind: .warning)
            showTunInstallPrompt = false
            return
        }

        isInstallingTunService = true
        Task {
            let installed = await Task.detached(priority: .userInitiated) { () -> Bool in
                let plistContent = """
                <?xml version="1.0" encoding="UTF-8"?>
                <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
                <plist version="1.0">
                <dict>
                    <key>Label</key>
                    <string>io.verge.kestrel.tun</string>
                    <key>ProgramArguments</key>
                    <array>
                        <string>/Library/Application Support/Verge/verge-tun-daemon</string>
                    </array>
                    <key>RunAtLoad</key>
                    <true/>
                    <key>KeepAlive</key>
                    <true/>
                </dict>
                </plist>
                """
                let tmpPlist = "/tmp/verge_tun_daemon_install.plist"
                try? plistContent.write(toFile: tmpPlist, atomically: true, encoding: .utf8)
                defer { try? FileManager.default.removeItem(atPath: tmpPlist) }

                let dstDir = "/Library/Application Support/Verge"
                let plistDst = "/Library/LaunchDaemons/io.verge.kestrel.tun.plist"
                let installCmd = """
                mkdir -p "\(dstDir)" && \
                cp "\(daemonSrc)" "\(dstDir)/verge-tun-daemon" && \
                cp "\(helperSrc)" "\(dstDir)/verge_tun_helper.sh" && \
                cp "\(tunSrc)" "\(dstDir)/hev-socks5-tunnel" && \
                chown root:wheel "\(dstDir)/verge-tun-daemon" "\(dstDir)/verge_tun_helper.sh" "\(dstDir)/hev-socks5-tunnel" && \
                chmod 755 "\(dstDir)/verge-tun-daemon" "\(dstDir)/verge_tun_helper.sh" "\(dstDir)/hev-socks5-tunnel" && \
                cp "\(tmpPlist)" "\(plistDst)" && \
                chown root:wheel "\(plistDst)" && chmod 644 "\(plistDst)" && \
                launchctl bootout system/io.verge.kestrel.tun 2>/dev/null || true; \
                launchctl bootstrap system "\(plistDst)"
                """
                let escaped = installCmd
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "\"", with: "\\\"")
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                proc.arguments = ["-e", "do shell script \"\(escaped)\" with administrator privileges"]
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = FileHandle.nullDevice
                try? proc.run()
                proc.waitUntilExit()
                guard proc.terminationStatus == 0 else { return false }

                // Wait up to 2.0s for launchd to start verge-tun-daemon and bind /var/run/verge_tun.sock
                for _ in 0..<20 {
                    if Self.pingTunDaemonSync() { return true }
                    usleep(100_000)
                }
                return false
            }.value

            self.isInstallingTunService = false
            self.tunServiceInstalled = installed
            withAnimation(.spring(duration: 0.24, bounce: 0)) {
                self.showTunInstallPrompt = false
            }
            if installed {
                self.tunMode = true
                if self.state != .connected {
                    self.showToast(self.l10n.toastTunInstalled, kind: .success, duration: 4.0)
                }
            } else {
                self.tunMode = false
                self.showToast(self.l10n.toastTunInstallFail, kind: .info, duration: 3.6)
            }
        }
    }

    private func startLiveTunHelper(physGateway: String) async -> Bool {
        let serverIP = selectedNode.ip
        let netSvc = activeNetService
        let socks = activeSocksPort
        let dnsFlag = cleanDns ? "1" : "0"
        let gwField = physGateway.isEmpty ? "-" : physGateway
        let cmd = "START\t\(socks)\t\(serverIP)\t\(dnsFlag)\t\(gwField)\t\(netSvc)"

        return await Task.detached(priority: .userInitiated) {
            Self.sendTunDaemonCommandSync(cmd, timeoutSec: 8) == "OK"
        }.value
    }

    private func stopLiveTunHelperIfNeededAsync() async {
        guard tunActive || FileManager.default.fileExists(atPath: "/tmp/verge_tun.pid") ||
              FileManager.default.fileExists(atPath: "/tmp/verge_tun_state.env") else { return }
        await Task.detached(priority: .userInitiated) {
            Self.stopTunViaDaemonSync()
        }.value
    }

    private func stopLiveKestrelDaemonAsync() async {
        let existing = proxyProc
        proxyProc = nil
        try? proxyLogHandle?.close()
        proxyLogHandle = nil
        let pidFile = kestrelPidPath
        let stFile = statsPath
        await Task.detached(priority: .userInitiated) {
            Self.terminateKestrelProcessSync(proc: existing, pidPath: pidFile, statsPath: stFile)
        }.value
    }

    private nonisolated static func isKestrelProcess(_ pid: Int32) -> Bool {
        guard pid > 1 else { return false }
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return false }
        let executable = String(cString: path)
        let bundled = Bundle.main.url(forResource: "kestrel-proxy", withExtension: nil)?.path
        let updated = URL.applicationSupportDirectory.appending(path: "Verge/Engine/kestrel-proxy").path
        return executable == bundled || executable == updated
    }

    private nonisolated static func terminateKestrelProcessSync(proc: Process?, pidPath: String, statsPath: String) {
        // An old PID may belong to another app after reboot. Never match command lines.
        let saved = (try? String(contentsOfFile: pidPath, encoding: .utf8))
            .flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        if let pid = proc?.processIdentifier ?? saved, isKestrelProcess(pid) {
            _ = kill(pid, SIGTERM)
            for _ in 0..<30 {
                if kill(pid, 0) != 0 { break }
                usleep(50_000)
            }
            if isKestrelProcess(pid) { _ = kill(pid, SIGKILL) }
        }
        try? FileManager.default.removeItem(atPath: pidPath)
        try? FileManager.default.removeItem(atPath: statsPath)
    }

    private nonisolated static func runNetSetupSync(_ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return }
        p.waitUntilExit()
    }

    private nonisolated static func proxyOutputMatchesVerge(_ out: String) -> Bool {
        let lines = out.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.contains("Enabled: Yes"), lines.contains("Server: 127.0.0.1") else { return false }
        for line in out.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("Port:") {
                let pStr = trimmed.replacingOccurrences(of: "Port:", with: "").trimmingCharacters(in: .whitespaces)
                if let p = Int(pStr), vergePortRange.contains(p) {
                    return true
                }
            }
        }
        return false
    }

    /// Teardown must not disable a different proxy on the same network service.
    private nonisolated static func disableAllVergeSystemProxiesSync(extraServices: [String]) {
        let svcOut = shellOut("/usr/sbin/networksetup", ["-listallnetworkservices"])
        let services = svcOut.split(separator: "\n")
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("An asterisk") && !$0.hasPrefix("*") }
        for svc in Set(services + extraServices) where !svc.isEmpty {
            for kind in ["webproxy", "securewebproxy", "socksfirewallproxy"] {
                let current = shellOut("/usr/sbin/networksetup", ["-get" + kind, svc])
                if proxyOutputMatchesVerge(current) {
                    runNetSetupSync(["-set" + kind + "state", svc, "off"])
                }
            }
        }
    }

    private nonisolated static func applyMacSystemProxySync(services: [String], httpPort: Int, socksPort: Int) {
        for svc in services where !svc.isEmpty {
            runNetSetupSync(["-setwebproxy", svc, "127.0.0.1", "\(httpPort)"])
            runNetSetupSync(["-setsecurewebproxy", svc, "127.0.0.1", "\(httpPort)"])
            runNetSetupSync(["-setsocksfirewallproxy", svc, "127.0.0.1", "\(socksPort)"])
            runNetSetupSync(["-setproxybypassdomains", svc, "localhost", "127.0.0.1", "127.0.0.0/8", "::1", "192.168.0.0/16", "10.0.0.0/8", "172.16.0.0/12", "169.254.0.0/16", "*.local", "<local>"])
            runNetSetupSync(["-setwebproxystate", svc, "on"])
            runNetSetupSync(["-setsecurewebproxystate", svc, "on"])
            runNetSetupSync(["-setsocksfirewallproxystate", svc, "on"])
        }
    }

    // MARK: - Telemetry Loops
    private func startPromoTelemetry() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.state == .connected else { return }
                withAnimation(.easeOut(duration: 0.30)) {
                    self.elapsedSeconds += 1
                    let up = Int.random(in: 19...35)
                    let down = Int.random(in: 255...335)
                    self.uploadVal = up; self.uploadIsMB = true
                    self.downloadVal = down; self.downloadIsMB = true
                    self.downHistory.removeFirst(); self.downHistory.append(Double(down) / 360.0)
                    self.upHistory.removeFirst(); self.upHistory.append(Double(up) / 60.0)
                    if self.elapsedSeconds % 4 == 0 {
                        self.blockedAdsCount += UInt64(Int.random(in: 1...3))
                        self.vpnConnsCount += UInt64(Int.random(in: 2...5))
                    }
                }
            }
        }
    }

    // Kestrel binds sockets to the physical interface. Its IPv4 address can
    // change after roaming or waking up even when macOS keeps the same en0.
    private nonisolated static func interfaceAddress(_ name: String) -> in_addr_t? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard !name.isEmpty, getifaddrs(&head) == 0, let head else { return nil }
        defer { freeifaddrs(head) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = head
        while let entry = cursor?.pointee {
            cursor = entry.ifa_next
            guard let addr = entry.ifa_addr, addr.pointee.sa_family == AF_INET,
                  entry.ifa_flags & UInt32(IFF_UP) != 0, String(cString: entry.ifa_name) == name else { continue }
            return addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
        }
        return nil
    }

    private nonisolated static func tunProcessAlive() -> Bool {
        guard let raw = try? String(contentsOfFile: "/tmp/verge_tun.pid", encoding: .utf8),
              let pid = Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM // The helper runs as root.
    }

    private func startLiveTelemetry() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.state == .connected else { return }

                guard self.restartProxyTask == nil else { return }
                let previousVPN = self.vpnConnsCount
                var fresh = false
                self.elapsedSeconds += 1
                var dTx: UInt64 = 0
                var dRx: UInt64 = 0
                if let data = try? Data(contentsOf: URL(fileURLWithPath: self.statsPath)),
                   let st = try? JSONDecoder().decode(LiveStatsPayload.self, from: data) {
                    let modified = try? URL(fileURLWithPath: self.statsPath)
                        .resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                    fresh = (modified?.timeIntervalSinceNow ?? -10) > -3
                    dTx = st.tx >= self.lastTxBytes ? (st.tx - self.lastTxBytes) : 0
                    dRx = st.rx >= self.lastRxBytes ? (st.rx - self.lastRxBytes) : 0
                    self.lastTxBytes = st.tx
                    self.lastRxBytes = st.rx
                    self.blockedAdsCount = st.ads
                    self.vpnConnsCount = st.vpn
                    self.directConnsCount = st.direct
                    self.activeConnsCount = st.active ?? 0
                    self.tunnelPoolReady = st.pool_ready ?? 0
                    if let sni = st.active_sni, !sni.isEmpty {
                        self.activeTunnelSni = sni
                    }
                    if self.customProxyEnabled && self.hasValidCustomProxy,
                       let cpFail = st.custom_proxy_fail,
                       self.health.warnAboutProxy(total: cpFail, second: self.elapsedSeconds) {
                        self.showToast(
                            self.l10n.toastCustomProxyFail,
                            kind: .warning,
                            duration: 7.0,
                            actionTitle: self.l10n.toastDisableProxyBtn,
                            actionId: "disable_custom_proxy"
                        )
                    }
                }

                let sameNetwork = self.boundAddress == nil ||
                    Self.interfaceAddress(self.boundInterface) == self.boundAddress
                let tunOK = !self.tunActive || Self.tunProcessAlive()
                if self.health.needsRecovery(running: self.proxyProc?.isRunning == true,
                                             tunOK: sameNetwork && tunOK,
                                             fresh: fresh, ready: self.tunnelPoolReady,
                                             received: dRx, newTunnels: self.vpnConnsCount > previousVPN) {
                    // Keep the routes and DNS installed while replacing a dead engine on the same port.
                    if self.tunActive && tunOK && sameNetwork {
                        self.restartLiveProxyIfConnected(recovering: true)
                    } else {
                        self.retryConnection()
                    }
                    return
                }
                if self.elapsedSeconds >= 30 && fresh && self.tunnelPoolReady > 0 { self.retryAttempt = 0 }
                let (uVal, uIsMB) = Self.formatRate(dTx)
                let (dVal, dIsMB) = Self.formatRate(dRx)
                withAnimation(.easeOut(duration: 0.28)) {
                    self.uploadVal = uVal; self.uploadIsMB = uIsMB
                    self.downloadVal = dVal; self.downloadIsMB = dIsMB
                    self.upHistory.removeFirst()
                    self.upHistory.append(min(0.95, max(0.08, Double(dTx) / 1_500_000.0)))
                    self.downHistory.removeFirst()
                    self.downHistory.append(min(0.95, max(0.08, Double(dRx) / 6_000_000.0)))
                }
            }
        }
    }

    private static func formatRate(_ bytesPerSec: UInt64) -> (Int, Bool) {
        if bytesPerSec >= 1_048_576 {
            return (Int(bytesPerSec / 1_048_576), true)
        }
        return (Int(bytesPerSec / 1024), false)
    }
}
