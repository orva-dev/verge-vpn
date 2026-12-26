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
    let mobile_bypass: Int?
    let active_sni: String?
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
    @Published var uploadUnit: String = "KB/S"
    @Published var downloadVal: Int = 0
    @Published var downloadUnit: String = "KB/S"
    @Published var downHistory: [Double] = Array(repeating: 0.08, count: 22)
    @Published var upHistory: [Double]   = Array(repeating: 0.08, count: 22)
    @Published var blockedAdsCount: UInt64 = 0
    @Published var vpnConnsCount: UInt64 = 0
    @Published var directConnsCount: UInt64 = 0
    @Published var activeConnsCount: Int = 0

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
    @Published var tunMode: Bool = true {
        didSet {
            UserDefaults.standard.set(tunMode, forKey: "verge_tun_mode")
            if isReadyForSideEffects && !isPromoBuild && state == .connected {
                applyLiveTunToggle()
            }
        }
    }
    @Published var tunActive: Bool = false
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
    @Published var whitelistBypass: Bool = false {
        didSet {
            guard oldValue != whitelistBypass else { return }
            UserDefaults.standard.set(whitelistBypass, forKey: "verge_whitelist_bypass")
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
    private var speedTask: Task<Void, Never>?
    private var proxyProc: Process?
    private var liveKeys: LiveCryptoConfig?
    private var lastTxBytes: UInt64 = 0
    private var lastRxBytes: UInt64 = 0
    private var activeNetService: String = "Wi-Fi"
    private let statsPath = "/tmp/verge_live_stats.json"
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
    private let socksPort = 10808
    private let httpPort  = 10809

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
        if ud.object(forKey: "verge_tun_mode") != nil {
            self.tunMode = ud.bool(forKey: "verge_tun_mode")
        }
        if ud.object(forKey: "verge_clean_dns") != nil {
            self.cleanDns = ud.bool(forKey: "verge_clean_dns")
        }
        if ud.object(forKey: "verge_auto_connect") != nil {
            self.autoConnect = ud.bool(forKey: "verge_auto_connect")
        }
        if ud.object(forKey: "verge_whitelist_bypass") != nil {
            self.whitelistBypass = ud.bool(forKey: "verge_whitelist_bypass")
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

            self.nodes = [
                ServerNode(id: UUID(), countryRu: cRu, countryEn: cEn, cityRu: cityRu, cityEn: cityEn, ip: effIP, port: effPort, sni: effSni, code: .us, pingMs: 144, bars: 4, atlanticPoint: CGPoint(x: 0.194, y: 0.776), eurasiaPoint: CGPoint(x: 0.068, y: 0.742))
            ]
            self.pingHistory = [144]
            loadSavedCustomProxy()
            detectActiveNetworkService()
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

    func showToast(_ message: String, kind: ToastKind = .info, duration: Double = 3.6) {
        toastTask?.cancel()
        withAnimation(.spring(duration: 0.28, bounce: 0)) {
            toast = StatusToast(message: message, kind: kind)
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

    private func applyNodeFromConfig(_ cfg: LiveCryptoConfig) {
        let effIP   = cfg.server_ip?.trimmingCharacters(in: .whitespacesAndNewlines) ?? Self.placeholderServerIP
        let effPort = cfg.server_port ?? 443
        let effSni  = (cfg.sni?.isEmpty == false) ? cfg.sni! : "dl.google.com"
        let cRu     = cfg.country_ru ?? "Свой сервер"
        let cEn     = cfg.country_en ?? "Custom VPS"
        let cityRu  = cfg.city_ru ?? effIP
        let cityEn  = cfg.city_en ?? effIP
        self.nodes = [
            ServerNode(id: UUID(), countryRu: cRu, countryEn: cEn, cityRu: cityRu, cityEn: cityEn,
                       ip: effIP, port: effPort, sni: effSni, code: .us, pingMs: 80, bars: 4,
                       atlanticPoint: CGPoint(x: 0.194, y: 0.776), eurasiaPoint: CGPoint(x: 0.068, y: 0.742))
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
        Task {
            let endpoints = ["https://ipwho.is/", "https://get.geojs.io/v1/ip/geo.json"]
            for rawUrl in endpoints {
                guard let url = URL(string: rawUrl) else { continue }
                var req = URLRequest(url: url, timeoutInterval: 3.5)
                req.cachePolicy = .reloadIgnoringLocalCacheData
                do {
                    let (data, _) = try await URLSession.shared.data(for: req)
                    if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        let lat: Double? = (json["latitude"] as? Double)
                            ?? (json["latitude"] as? String).flatMap(Double.init)
                        let lon: Double? = (json["longitude"] as? Double)
                            ?? (json["longitude"] as? String).flatMap(Double.init)
                        if let lat, let lon {
                            let mapped = Self.bucketRegion(lat: lat, lon: lon)
                            await MainActor.run {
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
        let testHttpPort = 18899
        let testSocksPort = 18898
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
            guard let bin, let keys else {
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
            if useWhitelist {
                env["KESTREL_MOBILE_BYPASS"] = "1"
                env["KESTREL_WHITELIST_SNI"] = "max.ru"
            }
            proc.environment = env
            proc.standardOutput = Pipe()
            proc.standardError = Pipe()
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

    private func startConnect() {
        connectTask?.cancel()
        withAnimation(.spring(duration: 0.28, bounce: 0)) {
            state = .connecting
            elapsedSeconds = 0
            uploadVal = 0; uploadUnit = "KB/S"
            downloadVal = 0; downloadUnit = "KB/S"
            blockedAdsCount = 0
            vpnConnsCount = 0
            directConnsCount = 0
            activeConnsCount = 0
        }

        if isPromoBuild {
            connectTask = Task {
                try? await Task.sleep(nanoseconds: 850_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.spring(duration: 0.42, bounce: 0)) {
                    state = .connected
                    tunActive = tunMode
                    activeTunnelSni = whitelistBypass ? "max.ru" : ""
                    uploadVal = 24; uploadUnit = "MB/S"
                    downloadVal = 300; downloadUnit = "MB/S"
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
                let ok = startLiveKestrelDaemon()
                if !ok {
                    showToast(l10n.toastConnectFail, kind: .warning)
                    disconnect()
                    return
                }
                let ready = await waitForLocalProxyReady(timeoutMs: 2500)
                guard !Task.isCancelled else { return }
                if !ready {
                    showToast(l10n.toastConnectFail, kind: .warning)
                    disconnect()
                    return
                }
                applyMacSystemProxy(enable: true)
                if tunMode {
                    let startedTun = await startLiveTunHelper()
                    self.tunActive = startedTun
                    if startedTun {
                        showToast(l10n.toastTunReady, kind: .success, duration: 3.0)
                    } else {
                        showToast(l10n.toastTunFallback, kind: .warning, duration: 4.5)
                    }
                } else {
                    self.tunActive = false
                }
                withAnimation(.spring(duration: 0.42, bounce: 0)) {
                    state = .connected
                    downHistory = Array(repeating: 0.08, count: 22)
                    upHistory   = Array(repeating: 0.08, count: 22)
                }
                startLiveTelemetry()
            }
        }
    }

    private func applyLiveTunToggle() {
        Task { [weak self] in
            guard let self, self.state == .connected, !self.isPromoBuild else { return }
            if self.tunMode {
                let ok = await self.startLiveTunHelper()
                self.tunActive = ok
                self.showToast(ok ? self.l10n.toastTunReady : self.l10n.toastTunFallback,
                               kind: ok ? .success : .warning)
            } else {
                self.stopLiveTunHelperIfNeeded()
                self.tunActive = false
            }
        }
    }

    func disconnect() {
        stopSpeedTest()
        connectTask?.cancel()
        timer?.invalidate()
        timer = nil
        if !isPromoBuild {
            stopLiveTunHelperIfNeeded()
            applyMacSystemProxy(enable: false)
            stopLiveKestrelDaemon()
        }
        tunActive = false
        activeTunnelSni = ""
        withAnimation(.spring(duration: 0.30, bounce: 0)) {
            state = .disconnected
            elapsedSeconds = 0
            uploadVal = 0; uploadUnit = "KB/S"
            downloadVal = 0; downloadUnit = "KB/S"
            activeConnsCount = 0
        }
    }

    func cleanupOnExit() {
        autoPingTimer?.invalidate()
        autoPingTimer = nil
        toastTask?.cancel()
        stopSpeedTest()
        if !isPromoBuild {
            stopLiveTunHelperIfNeeded()
            applyMacSystemProxy(enable: false)
            stopLiveKestrelDaemon()
        }
    }

    // MARK: - Built-in Speed Test (Cloudflare + automatic Hetzner US fallback)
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
                kCFNetworkProxiesHTTPPort as String: httpPort,
                kCFNetworkProxiesHTTPSEnable as String: 1,
                kCFNetworkProxiesHTTPSProxy as String: "127.0.0.1",
                kCFNetworkProxiesHTTPSPort as String: httpPort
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

        // Phase 2: Honest Download (3 parallel streams for ~4.2s; auto-fallback to Hetzner US if CF rate-limits)
        withAnimation(.easeOut(duration: 0.2)) {
            self.speedPhase = .download
            self.speedGaugeMbps = 0
        }

        final class ByteCounter: @unchecked Sendable {
            private let lock = NSLock()
            private var total: Int64 = 0
            func add(_ n: Int64) { lock.lock(); total += n; lock.unlock() }
            func value() -> Int64 { lock.lock(); let v = total; lock.unlock(); return v }
        }

        let downCounter = ByteCounter()
        let downStart = CFAbsoluteTimeGetCurrent()
        let cfDownURL = URL(string: "https://speed.cloudflare.com/__down?bytes=25000000")!
        let fallbackDownURL = URL(string: "https://ash-speed.hetzner.com/100MB.bin")!

        let workers: [Task<Void, Never>] = (0..<3).map { _ in
            Task.detached(priority: .userInitiated) {
                var req = URLRequest(url: cfDownURL)
                req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
                req.setValue("https://speed.cloudflare.com/", forHTTPHeaderField: "Referer")

                func stream(_ request: URLRequest) async -> Bool {
                    do {
                        let (bytes, resp) = try await session.bytes(for: request)
                        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                            return false
                        }
                        var chunkCount: Int64 = 0
                        for try await _ in bytes {
                            if Task.isCancelled { break }
                            chunkCount += 1
                            if chunkCount >= 16384 {
                                downCounter.add(chunkCount)
                                chunkCount = 0
                            }
                        }
                        if chunkCount > 0 { downCounter.add(chunkCount) }
                        return true
                    } catch {
                        return false
                    }
                }

                let ok = await stream(req)
                if !ok && !Task.isCancelled {
                    var fbReq = URLRequest(url: fallbackDownURL)
                    fbReq.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
                    fbReq.setValue("bytes=0-24999999", forHTTPHeaderField: "Range")
                    _ = await stream(fbReq)
                }
            }
        }

        var downSamples: [Double] = []
        var prevBytes: Int64 = 0
        var prevTime = downStart
        var smoothMbps: Double = 0
        var steadyStartBytes: Int64 = 0
        var steadyStartTime: Double = 0

        for tick in 1...40 {
            guard !Task.isCancelled else {
                workers.forEach { $0.cancel() }
                return
            }
            try? await Task.sleep(nanoseconds: 105_000_000)
            let now = CFAbsoluteTimeGetCurrent()
            let cur = downCounter.value()
            let dt = max(0.05, now - prevTime)
            let instMbps = Double(cur - prevBytes) * 8.0 / dt / 1_000_000.0
            prevBytes = cur
            prevTime = now

            if tick == 6 {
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
        workers.forEach { $0.cancel() }

        let finalDownTime = CFAbsoluteTimeGetCurrent()
        let finalDownBytes = downCounter.value()
        let avgDown: Double = {
            if steadyStartTime > 0 && finalDownTime > steadyStartTime + 0.5 && finalDownBytes > steadyStartBytes {
                return Double(finalDownBytes - steadyStartBytes) * 8.0 / (finalDownTime - steadyStartTime) / 1_000_000.0
            }
            return Double(finalDownBytes) * 8.0 / max(0.2, finalDownTime - downStart) / 1_000_000.0
        }()
        withAnimation(.easeOut(duration: 0.2)) {
            self.speedDownMbps = avgDown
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
        withAnimation(.spring(duration: 0.32, bounce: 0)) {
            selectedNodeIndex = index
        }
        if wasConnected {
            startConnect()
        }
    }

    private func restartLiveProxyIfConnected() {
        guard !isPromoBuild && state == .connected else { return }
        stopLiveKestrelDaemon()
        _ = startLiveKestrelDaemon()
    }

    // MARK: - Real Kestrel C99 Proxy Subprocess + macOS System Proxy
    private func startLiveKestrelDaemon() -> Bool {
        stopLiveKestrelDaemon()
        guard let bin = Bundle.main.url(forResource: "kestrel-proxy", withExtension: nil),
              let keys = liveKeys else {
            return false
        }
        try? FileManager.default.removeItem(atPath: statsPath)
        lastTxBytes = 0
        lastRxBytes = 0

        writeCustomProxyConfigFile()
        let node = selectedNode
        let proc = Process()
        proc.executableURL = bin
        let adListPath = Bundle.main.url(forResource: "adblock", withExtension: "list")?.path ?? "-"
        proc.arguments = [
            "client",
            "\(socksPort)",
            "\(httpPort)",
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
        // Bind outgoing kestrel sockets to the physical Wi-Fi/Ethernet interface (IP_BOUND_IF)
        // so L3 TUN mode (utun) NEVER loops server or DIRECT traffic!
        var env = ProcessInfo.processInfo.environment
        let (physIface, _) = Self.detectPhysicalInterfaceAndGateway()
        if !physIface.isEmpty {
            env["KESTREL_BIND_IF"] = physIface
        }
        if whitelistBypass {
            env["KESTREL_MOBILE_BYPASS"] = "1"
            env["KESTREL_WHITELIST_SNI"] = "max.ru"
        } else {
            env.removeValue(forKey: "KESTREL_MOBILE_BYPASS")
            env.removeValue(forKey: "KESTREL_WHITELIST_SNI")
        }
        proc.environment = env
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            self.proxyProc = proc
            return true
        } catch {
            return false
        }
    }

    private func waitForLocalProxyReady(timeoutMs: Int) async -> Bool {
        let port = UInt16(httpPort)
        let deadline = CFAbsoluteTimeGetCurrent() + Double(timeoutMs) / 1000.0
        while CFAbsoluteTimeGetCurrent() < deadline {
            if Task.isCancelled { return false }
            let alive = await Task.detached(priority: .userInitiated) {
                Self.tcpPingMs(host: "127.0.0.1", port: port, timeoutMs: 250) != nil
            }.value
            if alive { return true }
            try? await Task.sleep(nanoseconds: 60_000_000)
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
        p.standardError = Pipe()
        try? p.run()
        p.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private nonisolated static func detectPhysicalInterfaceAndGateway() -> (iface: String, gw: String) {
        let tbl = shellOut("/usr/sbin/netstat", ["-rn", "-f", "inet"])
        for line in tbl.split(separator: "\n") {
            let cols = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            if cols.count >= 4 && cols[0] == "default" && cols[3].hasPrefix("en") && !cols[1].hasPrefix("link#") {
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
                if v.hasPrefix("en") { iface = v }
            }
        }
        if iface.isEmpty {
            for candidate in ["en0", "en1", "en2", "en3"] {
                let ip = shellOut("/usr/sbin/ipconfig", ["getifaddr", candidate])
                if !ip.isEmpty && !ip.hasPrefix("169.254.") {
                    iface = candidate
                    break
                }
            }
        }
        return (iface, gw)
    }

    private func startLiveTunHelper() async -> Bool {
        guard let helper = Bundle.main.url(forResource: "verge_tun_helper", withExtension: "sh")?.path,
              let tunBin = Bundle.main.url(forResource: "hev-socks5-tunnel", withExtension: nil)?.path else {
            return false
        }
        let serverIP = selectedNode.ip
        let netSvc = activeNetService
        let socks = socksPort
        let dnsFlag = cleanDns ? "1" : "0"
        let (_, gw) = Self.detectPhysicalInterfaceAndGateway()

        return await Task.detached(priority: .userInitiated) {
            let cmd = "\"\(helper)\" start \(socks) \"\(serverIP)\" \"\(netSvc)\" \"\(gw)\" \"\(tunBin)\" \(dnsFlag)"
            let escaped = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", "do shell script \"\(escaped)\" with administrator privileges"]
            proc.standardOutput = Pipe()
            proc.standardError = Pipe()
            try? proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        }.value
    }

    private func stopLiveTunHelperIfNeeded() {
        guard tunActive || FileManager.default.fileExists(atPath: "/tmp/verge_tun.pid") else { return }
        guard let helper = Bundle.main.url(forResource: "verge_tun_helper", withExtension: "sh")?.path else { return }
        let cmd = "\"\(helper)\" stop"
        let escaped = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", "do shell script \"\(escaped)\" with administrator privileges"]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try? proc.run()
        proc.waitUntilExit()
    }

    private func stopLiveKestrelDaemon() {
        if let p = proxyProc, p.isRunning {
            p.terminate()
            p.waitUntilExit()
        }
        proxyProc = nil
        let killer = Process()
        killer.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        killer.arguments = ["-f", "kestrel-proxy client \(socksPort) \(httpPort)"]
        killer.standardOutput = Pipe()
        killer.standardError = Pipe()
        try? killer.run()
        killer.waitUntilExit()
    }

    private func detectActiveNetworkService() {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
        proc.arguments = ["-listallnetworkservices"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        try? proc.run()
        proc.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let lines = out.split(separator: "\n").map { String($0) }
        if lines.contains("Wi-Fi") {
            activeNetService = "Wi-Fi"
        } else if let first = lines.first(where: { !$0.hasPrefix("An asterisk") && !$0.hasPrefix("*") }) {
            activeNetService = first
        }
    }

    private func runNetSetup(_ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
        p.arguments = args
        p.standardOutput = Pipe()
        p.standardError = Pipe()
        try? p.run()
        p.waitUntilExit()
    }

    private func applyMacSystemProxy(enable: Bool) {
        let svc = activeNetService
        if enable {
            runNetSetup(["-setwebproxy", svc, "127.0.0.1", "\(httpPort)"])
            runNetSetup(["-setsecurewebproxy", svc, "127.0.0.1", "\(httpPort)"])
            runNetSetup(["-setsocksfirewallproxy", svc, "127.0.0.1", "\(socksPort)"])
            runNetSetup(["-setproxybypassdomains", svc, "localhost", "127.0.0.1", "::1", "192.168.0.0/16", "10.0.0.0/8", "172.16.0.0/12", "169.254.0.0/16", "*.local"])
            runNetSetup(["-setwebproxystate", svc, "on"])
            runNetSetup(["-setsecurewebproxystate", svc, "on"])
            runNetSetup(["-setsocksfirewallproxystate", svc, "on"])
        } else {
            runNetSetup(["-setwebproxystate", svc, "off"])
            runNetSetup(["-setsecurewebproxystate", svc, "off"])
            runNetSetup(["-setsocksfirewallproxystate", svc, "off"])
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
                    self.uploadVal = up; self.uploadUnit = "MB/S"
                    self.downloadVal = down; self.downloadUnit = "MB/S"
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

    private func startLiveTelemetry() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.state == .connected else { return }
                self.elapsedSeconds += 1
                var dTx: UInt64 = 0
                var dRx: UInt64 = 0
                if let data = try? Data(contentsOf: URL(fileURLWithPath: self.statsPath)),
                   let st = try? JSONDecoder().decode(LiveStatsPayload.self, from: data) {
                    dTx = st.tx >= self.lastTxBytes ? (st.tx - self.lastTxBytes) : 0
                    dRx = st.rx >= self.lastRxBytes ? (st.rx - self.lastRxBytes) : 0
                    self.lastTxBytes = st.tx
                    self.lastRxBytes = st.rx
                    self.blockedAdsCount = st.ads
                    self.vpnConnsCount = st.vpn
                    self.directConnsCount = st.direct
                    self.activeConnsCount = st.active ?? 0
                    if let sni = st.active_sni, !sni.isEmpty {
                        self.activeTunnelSni = sni
                    }
                }

                let (uVal, uUnit) = Self.formatRate(dTx)
                let (dVal, dUnit) = Self.formatRate(dRx)
                withAnimation(.easeOut(duration: 0.28)) {
                    self.uploadVal = uVal; self.uploadUnit = uUnit
                    self.downloadVal = dVal; self.downloadUnit = dUnit
                    self.upHistory.removeFirst()
                    self.upHistory.append(min(0.95, max(0.08, Double(dTx) / 1_500_000.0)))
                    self.downHistory.removeFirst()
                    self.downHistory.append(min(0.95, max(0.08, Double(dRx) / 6_000_000.0)))
                }
            }
        }
    }

    private static func formatRate(_ bytesPerSec: UInt64) -> (Int, String) {
        if bytesPerSec >= 1_048_576 {
            return (Int(bytesPerSec / 1_048_576), "MB/S")
        }
        return (Int(bytesPerSec / 1024), "KB/S")
    }
}
