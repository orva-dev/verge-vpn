import Foundation
import SwiftUI
import UIKit
import NetworkExtension
import Network
import CryptoKit
import Darwin
#if canImport(ActivityKit)
import ActivityKit
#endif
#if canImport(WidgetKit)
import WidgetKit
#endif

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

/// Captures honest 1-RTT HTTP response latency (responseStart - requestStart)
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

    func medianMs() -> Int? {
        lock.lock()
        let copy = samplesMs
        lock.unlock()
        guard !copy.isEmpty else { return nil }
        let sorted = copy.sorted()
        return sorted[sorted.count / 2]
    }
}

/// Zero-copy chunked download byte counter for iOS Speed Test (avoids 1-byte AsyncBytes overhead)
private final class SpeedDownloadCollector: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var totalBytes: Int64 = 0
    private var completedTasks: Int = 0
    private var failedTasks: Int = 0
    private let fallbackURL: URL?
    private weak var sessionRef: URLSession?
    private var usedFallback: Set<Int> = []

    init(fallbackURL: URL?) {
        self.fallbackURL = fallbackURL
    }

    func attach(session: URLSession) {
        lock.lock()
        sessionRef = session
        lock.unlock()
    }

    func value() -> Int64 {
        lock.lock()
        let v = totalBytes
        lock.unlock()
        return v
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            completionHandler(.cancel)
            startFallbackIfNeeded(for: dataTask)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let count = Int64(data.count)
        lock.lock()
        totalBytes += count
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let err = error as NSError?, err.code != NSURLErrorCancelled {
            startFallbackIfNeeded(for: task)
            lock.lock()
            failedTasks += 1
            lock.unlock()
        } else {
            lock.lock()
            completedTasks += 1
            lock.unlock()
        }
    }

    private func startFallbackIfNeeded(for task: URLSessionTask) {
        guard let fbURL = fallbackURL else { return }
        lock.lock()
        let already = usedFallback.contains(task.taskIdentifier)
        if !already { usedFallback.insert(task.taskIdentifier) }
        let sess = sessionRef
        lock.unlock()
        guard !already, let sess else { return }

        var fbReq = URLRequest(url: fbURL)
        fbReq.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        fbReq.setValue("bytes=0-24999999", forHTTPHeaderField: "Range")
        let fbTask = sess.dataTask(with: fbReq)
        lock.lock()
        usedFallback.insert(fbTask.taskIdentifier)
        lock.unlock()
        fbTask.resume()
    }
}

@MainActor
final class VergeIOSEngine: ObservableObject {
    static let promoDemoKey = "VRG-DEMO-2026-KEY1"
    private static let keyDefaultsStorage = "verge_ios_access_key_v1"

#if VERGE_PROMO
    let isPromoBuild: Bool = true
#else
    let isPromoBuild: Bool = false
#endif

    // Onboarding
    @Published var isActivated: Bool = false
    @Published var activeKey: String = ""
    @Published var showCelebration: Bool = false

    // Preferences
    @Published var language: AppLanguage = .ru {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: "verge_lang")
            syncWidgetSnapshot()
        }
    }
    @Published var theme: AppTheme = .emerald {
        didSet {
            UserDefaults.standard.set(theme.rawValue, forKey: "verge_theme")
            applyAlternateAppIcon(for: theme)
            syncWidgetSnapshot()
        }
    }
    @Published var originRegion: OriginRegion = .moscow {
        didSet { UserDefaults.standard.set(originRegion.rawValue, forKey: "verge_origin") }
    }

    // Toast & Sheets
    @Published var toast: StatusToast? = nil
    @Published var showProxySheet: Bool = false
    @Published var showLocationSheet: Bool = false
    @Published var showQRScannerSheet: Bool = false

    // VPN State & Telemetry
    @Published var state: TunnelState = .disconnected
    @Published var elapsedSeconds: Int = 0
    @Published var uploadVal: Int = 0
    @Published var uploadIsMB: Bool = false
    @Published var downloadVal: Int = 0
    @Published var downloadIsMB: Bool = false
    @Published var downHistory: [Double] = Array(repeating: 0.08, count: 22)
    @Published var upHistory: [Double] = Array(repeating: 0.08, count: 22)
    @Published var blockedAdsCount: UInt64 = 0
    @Published var vpnConnsCount: UInt64 = 0
    @Published var directConnsCount: UInt64 = 0
    @Published var activeConnsCount: Int = 0
    @Published var extensionMemoryMB: Double = 0.0
    @Published var activeBindInterface: String = ""
    @Published var tunnelDnsMode: String = "mapdns"
    @Published var tunnelPoolReady: Int = 0

    var uploadUnit: String   { uploadIsMB ? l10n.unitMBps : l10n.unitKBps }
    var downloadUnit: String { downloadIsMB ? l10n.unitMBps : l10n.unitKBps }

    // Auto Wi-Fi / Cellular Detection & Mobile Whitelist Bypass (Miranda / RF TSPU)
    @Published var networkMode: NetworkTransportMode = .auto {
        didSet {
            guard oldValue != networkMode else { return }
            UserDefaults.standard.set(networkMode.rawValue, forKey: "verge_net_mode")
            if isReady {
                pushRuntimeSettingsToTunnel()
                syncWidgetSnapshot()
            }
        }
    }
    @Published var detectedNetwork: DetectedNetworkKind = .wifi
    @Published var mobileBypassActiveInTunnel: Bool = false
    @Published var activeTunnelSni: String = ""
    /// Empty string "" means Auto cascade (max.ru -> vk.com -> yandex.ru -> miranda-media.ru -> ozon.ru -> gosuslugi.ru)
    @Published var mobileWhitelistSni: String = "" {
        didSet {
            guard oldValue != mobileWhitelistSni else { return }
            UserDefaults.standard.set(mobileWhitelistSni, forKey: "verge_mobile_sni")
            if isReady { pushRuntimeSettingsToTunnel() }
        }
    }

    var isMobileBypassEffective: Bool {
        // Unified Kestrel v6 Transport works identically on both 5G/LTE and Wi-Fi
        return true
    }

    // Real tunnel controls
    @Published var smartRouting: Bool = true {
        didSet {
            guard oldValue != smartRouting else { return }
            UserDefaults.standard.set(smartRouting, forKey: "verge_smart_ru")
            if isReady { pushRuntimeSettingsToTunnel() }
        }
    }
    @Published var adBlock: Bool = true {
        didSet {
            guard oldValue != adBlock else { return }
            UserDefaults.standard.set(adBlock, forKey: "verge_adblock")
            if isReady { pushRuntimeSettingsToTunnel() }
        }
    }

    // Custom SOCKS5 Proxy over VPN
    @Published var customProxyEnabled: Bool = false {
        didSet {
            guard oldValue != customProxyEnabled else { return }
            UserDefaults.standard.set(customProxyEnabled, forKey: "verge_cproxy_enabled")
            customProxyFailCount = 0
            lastCustomProxyFailNotified = 0
            if isReady {
                pushRuntimeSettingsToTunnel()
                syncWidgetSnapshot()
            }
        }
    }
    @Published var customProxyFailCount: UInt64 = 0
    @Published var customProxyMode: CustomProxyMode = .ai {
        didSet {
            guard oldValue != customProxyMode else { return }
            UserDefaults.standard.set(customProxyMode.rawValue, forKey: "verge_cproxy_mode")
            if isReady { pushRuntimeSettingsToTunnel() }
        }
    }
    @Published var customProxyHost: String = ""
    @Published var customProxyPort: String = ""
    @Published var customProxyUser: String = ""
    @Published var customProxyPass: String = ""
    @Published var proxyCheckState: ProxyCheckState = .idle

    // Server & Ping
    @Published var nodes: [ServerNode] = []
    @Published var selectedNodeIndex: Int = 0
    @Published var isRefreshingPings: Bool = false
    @Published var pingHistory: [Int] = []

    // Speed Test
    @Published var speedPhase: SpeedTestPhase = .idle
    @Published var speedGaugeMbps: Double = 0.0
    @Published var speedPingMs: Int? = nil
    @Published var speedDownMbps: Double? = nil
    @Published var speedUpMbps: Double? = nil
    @Published var speedDownSamples: [Double] = []
    @Published var speedUpSamples: [Double] = []
    @Published var speedWasViaVerge: Bool = false
    @Published var speedTestedLocation: String = ""

    private var isReady = false
    private var isSceneActive = true
    private var liveKeys: LiveCryptoConfig?
    private var tunnelManager: NETunnelProviderManager?
    private var statusObserver: NSObjectProtocol?
    private var appPathMonitor: NWPathMonitor?
    private let appPathQueue = DispatchQueue(label: "io.verge.kestrel.app-path", qos: .utility)
    private var telemetryTimer: Timer?
    private var autoPingTimer: Timer?
    private var toastTask: Task<Void, Never>?
    private var connectTask: Task<Void, Never>?
    private var speedTask: Task<Void, Never>?
    private var activeSpeedSessions: [URLSession] = []

    private var lastTxBytes: UInt64 = 0
    private var lastRxBytes: UInt64 = 0
    private var lastCustomProxyFailNotified: UInt64 = 0
    private var lastOriginDetectAt: TimeInterval = 0
    private var connectedDate: Date?
    private var lastLiveActivityUpdate: TimeInterval = 0

    private let userLiveConfigPath: String = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("Verge", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("live_config.json").path
    }()

    #if canImport(ActivityKit)
    private var currentActivity: Activity<VergeTunnelActivityAttributes>?
    #endif

    var l10n: L10n { L10n(lang: language) }
    var selectedNode: ServerNode { nodes[min(selectedNodeIndex, max(0, nodes.count - 1))] }

    var appVersionShort: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.4.0"
    }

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

    var hasValidCustomProxy: Bool {
        let h = customProxyHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = Int(customProxyPort.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        return !h.isEmpty && p >= 1 && p <= 65535
    }

    var customProxyShortSummary: String {
        guard hasValidCustomProxy else { return l10n.proxySubtitleOff }
        let modeText = customProxyMode == .all ? l10n.proxyModeAll : l10n.proxyModeAi
        if case .success(_, let country, _, _, let ping) = proxyCheckState {
            return "\(country) · \(customProxyHost):\(customProxyPort) · \(ping) \(l10n.unitMs) · \(modeText)"
        }
        return "\(customProxyHost):\(customProxyPort) · \(modeText)"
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
        if let rawMode = ud.string(forKey: "verge_net_mode"), let m = NetworkTransportMode(rawValue: rawMode) {
            self.networkMode = m
        }
        if let savedSni = ud.string(forKey: "verge_mobile_sni") {
            self.mobileWhitelistSni = savedSni
        }

        loadLiveKeys()
        rebuildNodesFromCurrentKeys(resetHistory: true)
        loadSavedCustomProxy()

        if let saved = ud.string(forKey: Self.keyDefaultsStorage) {
            let effIP = liveKeys?.server_ip?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if FileManager.default.fileExists(atPath: userLiveConfigPath),
               !effIP.isEmpty,
               effIP != VergeSharedConstants.defaultServerHost,
               saved.hasPrefix("VERGE-SELFHOST-") {
                self.activeKey = saved
                self.isActivated = true
            } else if let expectedHash = liveKeys?.access_key_sha256?
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               !expectedHash.isEmpty,
               Self.sha256Hex(saved) == expectedHash {
                self.activeKey = saved
                self.isActivated = true
            }
        }

        isReady = true
        startAppNetworkMonitor()
        observeVPNStatus()
        Task {
            await loadOrRefreshVPNManager()
            measureRealPings(silent: true)
            // Detect user origin ONLY after VPN status is loaded, and only when disconnected
            if self.state == .disconnected {
                detectApproximateOrigin()
            }
        }
        startAutoPingTimer()
    }

    // MARK: - Scene Phase Lifecycle (Saves battery: zero background IPC polling or auto-ping)

    func handleScenePhaseChange(_ phase: ScenePhase) {
        switch phase {
        case .active:
            isSceneActive = true
            startAppNetworkMonitor()
            startAutoPingTimer()
            Task {
                await loadOrRefreshVPNManager()
                if self.state == .connected {
                    self.startTelemetryLoop()
                    self.pollTunnelStats()
                } else if self.state == .disconnected {
                    self.detectApproximateOrigin()
                }
                if self.isActivated && !self.speedPhase.isRunning {
                    self.measureRealPings(silent: true)
                }
            }

        case .inactive:
            break

        case .background:
            isSceneActive = false
            stopTelemetryLoop()
            stopAutoPingTimer()
            appPathMonitor?.cancel()
            appPathMonitor = nil
            if state == .connected {
                startOrUpdateLiveActivity(force: true)
            }

        @unknown default:
            break
        }
    }

    // MARK: - Haptics

    func hapticImpact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .medium) {
        let gen = UIImpactFeedbackGenerator(style: style)
        gen.prepare()
        gen.impactOccurred()
    }

    func hapticNotification(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        let gen = UINotificationFeedbackGenerator()
        gen.prepare()
        gen.notificationOccurred(type)
    }

    func hapticSelection() {
        let gen = UISelectionFeedbackGenerator()
        gen.prepare()
        gen.selectionChanged()
    }

    // MARK: - Toasts

    func showToast(_ message: String, kind: ToastKind = .info, duration: Double = 3.2,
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
            hapticImpact(.light)
            customProxyEnabled = false
            withAnimation(.easeOut(duration: 0.2)) { toast = nil }
        }
    }

    // MARK: - Live Keys, verge:// Self-Hosting & Activation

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
               !ip.isEmpty && ip != VergeSharedConstants.defaultServerHost
    }

    /// Parses a self-hosted `verge://<base64url-json>` access link or raw JSON config (synced 1:1 with macOS)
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

    private func rebuildNodesFromCurrentKeys(resetHistory: Bool) {
        let srvHost = liveKeys?.server_ip?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effIP   = (srvHost?.isEmpty == false) ? srvHost! : VergeSharedConstants.defaultServerHost
        let srvPort = liveKeys?.server_port ?? VergeSharedConstants.defaultServerPort
        let srvSni  = (liveKeys?.sni?.isEmpty == false) ? liveKeys!.sni! : VergeSharedConstants.defaultSNI
        let cRu     = liveKeys?.country_ru ?? "США"
        let cEn     = liveKeys?.country_en ?? "United States"
        let cityRu  = liveKeys?.city_ru ?? "Нью-Йорк"
        let cityEn  = liveKeys?.city_en ?? "New York"
        let (code, atlPt, eurPt) = Self.inferCountryAndCoords(countryRu: cRu, countryEn: cEn)

        self.nodes = [
            ServerNode(
                id: UUID(),
                countryRu: cRu, countryEn: cEn,
                cityRu: cityRu, cityEn: cityEn,
                ip: effIP, port: srvPort, sni: srvSni,
                code: code, pingMs: 144, bars: 4,
                atlanticPoint: atlPt,
                eurasiaPoint: eurPt
            )
        ]
        self.selectedNodeIndex = 0
        if resetHistory {
            self.pingHistory = []
        }
    }

    private func applyNodeFromImportedConfig(_ cfg: LiveCryptoConfig) {
        let effIP   = cfg.server_ip?.trimmingCharacters(in: .whitespacesAndNewlines) ?? VergeSharedConstants.defaultServerHost
        let effPort = cfg.server_port ?? VergeSharedConstants.defaultServerPort
        let effSni  = (cfg.sni?.isEmpty == false) ? cfg.sni! : VergeSharedConstants.defaultSNI
        let cRu     = cfg.country_ru ?? "Свой сервер"
        let cEn     = cfg.country_en ?? "Custom VPS"
        let cityRu  = cfg.city_ru ?? effIP
        let cityEn  = cfg.city_en ?? effIP
        let (code, atlPt, eurPt) = Self.inferCountryAndCoords(countryRu: cRu, countryEn: cEn)

        self.nodes = [
            ServerNode(
                id: UUID(),
                countryRu: cRu, countryEn: cEn,
                cityRu: cityRu, cityEn: cityEn,
                ip: effIP, port: effPort, sni: effSni,
                code: code, pingMs: 80, bars: 4,
                atlanticPoint: atlPt,
                eurasiaPoint: eurPt
            )
        ]
        self.selectedNodeIndex = 0
        self.pingHistory = []
        measureRealPings(silent: true)
    }

    private static func sha256Hex(_ s: String) -> String {
        let digest = SHA256.hash(data: Data(s.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func normalizeAccessKey(_ raw: String) -> String {
        let cyrillicToLatin: [Character: Character] = [
            "А": "A", "В": "B", "С": "C", "Е": "E", "Н": "H",
            "К": "K", "М": "M", "О": "O", "Р": "P", "Т": "T", "Х": "X"
        ]
        var alnum = ""
        alnum.reserveCapacity(16)
        for ch in raw.uppercased() {
            let mapped = cyrillicToLatin[ch] ?? ch
            if let ascii = mapped.asciiValue,
               (ascii >= 65 && ascii <= 90) || (ascii >= 48 && ascii <= 57) {
                alnum.append(mapped)
            }
        }
        // Canonical VRG-XXXX-XXXX-XXXX (15 ASCII alphanumerics)
        if alnum.count == 15 && alnum.hasPrefix("VRG") {
            let idx3 = alnum.index(alnum.startIndex, offsetBy: 3)
            let idx7 = alnum.index(alnum.startIndex, offsetBy: 7)
            let idx11 = alnum.index(alnum.startIndex, offsetBy: 11)
            return "VRG-\(alnum[idx3..<idx7])-\(alnum[idx7..<idx11])-\(alnum[idx11...])"
        }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    var hasLoadedLiveConfigHash: Bool {
        guard let h = liveKeys?.access_key_sha256?.trimmingCharacters(in: .whitespacesAndNewlines), !h.isEmpty else {
            return false
        }
        return true
    }

    /// Handles 1-click `verge://...` links opened from Safari / Telegram / Files
    func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == "verge" else { return }
        let raw = url.absoluteString
        let wasActivated = isActivated
        if state != .disconnected {
            disconnect()
        }
        if activate(key: raw) {
            if wasActivated {
                showCelebration = false
                isActivated = true
                Task { await prepareVPNProfile(showToastOnResult: false) }
                showToast(l10n.toastConfigImported, kind: .success)
            }
        } else {
            showToast(l10n.invalidKey, kind: .warning)
        }
    }

    // MARK: - Android TV Local Wi-Fi Pairing & QR Export

    struct TVPairTarget: Equatable {
        let host: String
        let port: Int
        let token: String
        let deviceName: String
    }

    enum TVPairError: Error {
        case noActiveKey
        case nonLocalHost
        case unreachable
        case rejected
    }

    private struct VergeExportPayload: Codable {
        let psk: String
        let srv_pub: String
        let cli_priv: String
        let server_ip: String
        let server_port: Int
        let sni: String
        let country_ru: String?
        let country_en: String?
        let city_ru: String?
        let city_en: String?
    }

    /// Exports the currently active tunnel configuration as a `verge://<base64url-json>` URI
    /// suitable for Android TV or another Verge client (never includes `access_key_sha256`).
    func exportCurrentVergeURI() -> String? {
        guard let keys = liveKeys, Self.isValidLiveConfig(keys) else { return nil }
        let node = selectedNode
        let host = (keys.server_ip?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? keys.server_ip!.trimmingCharacters(in: .whitespacesAndNewlines)
            : node.ip
        let payload = VergeExportPayload(
            psk: keys.psk,
            srv_pub: keys.srv_pub,
            cli_priv: keys.cli_priv,
            server_ip: host,
            server_port: keys.server_port ?? node.port,
            sni: (keys.sni?.isEmpty == false) ? keys.sni! : node.sni,
            country_ru: keys.country_ru ?? node.countryRu,
            country_en: keys.country_en ?? node.countryEn,
            city_ru: keys.city_ru ?? node.cityRu,
            city_en: keys.city_en ?? node.cityEn
        )
        guard let data = try? JSONEncoder().encode(payload) else { return nil }
        let b64url = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "verge://\(b64url)"
    }

    /// Validates that an IPv4 address belongs to a private LAN / link-local subnet so keys can never be sent over the public internet.
    static func isPrivateLANIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, parts.allSatisfy({ $0 >= 0 && $0 <= 255 }) else { return false }
        let (a, b) = (parts[0], parts[1])
        if a == 10 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 192 && b == 168 { return true }
        if a == 169 && b == 254 { return true }
        return false
    }

    /// Parses a `verge-tv://pair?host=...&port=...&token=...&name=...` QR payload.
    static func parseTVPairPayload(_ raw: String) -> TVPairTarget? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let comps = URLComponents(string: trimmed),
              comps.scheme?.lowercased() == "verge-tv",
              comps.host?.lowercased() == "pair",
              let items = comps.queryItems else {
            return nil
        }
        let map = Dictionary(uniqueKeysWithValues: items.compactMap { item -> (String, String)? in
            guard let val = item.value else { return nil }
            return (item.name.lowercased(), val)
        })
        guard let host = map["host"], !host.isEmpty,
              let portStr = map["port"], let port = Int(portStr), (1024...65535).contains(port),
              let token = map["token"], token.count >= 8 else {
            return nil
        }
        let name = map["name"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return TVPairTarget(
            host: host,
            port: port,
            token: token,
            deviceName: (name?.isEmpty == false) ? name! : "Android TV"
        )
    }

    /// Sends the active `verge://` configuration to an Android TV waiting on the local Wi-Fi network.
    func sendConfigToTV(_ target: TVPairTarget) async -> Result<String, TVPairError> {
        guard Self.isPrivateLANIPv4(target.host) else {
            return .failure(.nonLocalHost)
        }
        guard let uri = exportCurrentVergeURI() else {
            return .failure(.noActiveKey)
        }
        guard let url = URL(string: "http://\(target.host):\(target.port)/pair") else {
            return .failure(.unreachable)
        }
        let bodyDict: [String: String] = [
            "token": target.token,
            "verge_uri": uri
        ]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyDict) else {
            return .failure(.unreachable)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = bodyData
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 8

        let cfg = URLSessionConfiguration.ephemeral
        cfg.waitsForConnectivity = false
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 10
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }

        do {
            let (_, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.unreachable)
            }
            if (200...299).contains(http.statusCode) {
                hapticNotification(.success)
                showToast(l10n.qrSentTVSuccess, kind: .success, duration: 3.0)
                return .success(target.deviceName)
            }
            return .failure(.rejected)
        } catch {
            return .failure(.unreachable)
        }
    }

    func activate(key raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Self-hosted verge:// link or raw JSON config (zero rebuild required!)
        if !isPromoBuild, let imported = Self.parseVergeConfigPayload(trimmed) {
            if let encoded = try? JSONEncoder().encode(imported) {
                try? encoded.write(to: URL(fileURLWithPath: userLiveConfigPath), options: .atomic)
                chmod(userLiveConfigPath, 0o600)
            }
            self.liveKeys = imported
            applyNodeFromImportedConfig(imported)
            let label = "VERGE-SELFHOST-\(imported.server_ip ?? "VPS")"
            activeKey = label
            UserDefaults.standard.set(label, forKey: Self.keyDefaultsStorage)
            hapticNotification(.success)
            syncWidgetSnapshot()
            withAnimation(.spring(duration: 0.45, bounce: 0)) {
                showCelebration = true
            }
            return true
        }

        // 2. Classic VRG-XXXX-XXXX-XXXX access key
        let clean = Self.normalizeAccessKey(trimmed)
        if isPromoBuild {
            guard clean == Self.promoDemoKey || (clean.hasPrefix("VRG-") && clean.count >= 12) else {
                hapticNotification(.error)
                return false
            }
        } else {
            guard let expectedHash = liveKeys?.access_key_sha256?
                    .trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  !expectedHash.isEmpty,
                  Self.sha256Hex(clean) == expectedHash else {
                hapticNotification(.error)
                return false
            }
        }
        activeKey = clean
        UserDefaults.standard.set(clean, forKey: Self.keyDefaultsStorage)
        hapticNotification(.success)
        withAnimation(.spring(duration: 0.45, bounce: 0)) {
            showCelebration = true
        }
        return true
    }

    func finishCelebration() {
        hapticImpact(.light)
        withAnimation(.spring(duration: 0.42, bounce: 0)) {
            showCelebration = false
            isActivated = true
        }
        Task {
            await prepareVPNProfile(showToastOnResult: false)
        }
    }

    func resetKey() {
        disconnect()
        UserDefaults.standard.removeObject(forKey: Self.keyDefaultsStorage)
        if FileManager.default.fileExists(atPath: userLiveConfigPath) {
            try? FileManager.default.removeItem(atPath: userLiveConfigPath)
            liveKeys = nil
            loadLiveKeys()
            rebuildNodesFromCurrentKeys(resetHistory: true)
            measureRealPings(silent: true)
        }
        withAnimation(.spring(duration: 0.35, bounce: 0)) {
            isActivated = false
            showCelebration = false
            activeKey = ""
        }
        syncWidgetSnapshot()
    }

    // MARK: - Alternate Home Screen App Icon

    private func applyAlternateAppIcon(for theme: AppTheme) {
        guard UIApplication.shared.supportsAlternateIcons else { return }
        let target = theme.alternateIconName
        if UIApplication.shared.alternateIconName == target { return }
        UIApplication.shared.setAlternateIconName(target) { _ in }
    }

    // MARK: - Dynamic PacketTunnel Extension Discovery (Bulletproof for re-signed IPAs!)

    private func discoverPacketTunnelBundleID() -> String {
        if let pluginsURL = Bundle.main.builtInPlugInsURL,
           let items = try? FileManager.default.contentsOfDirectory(at: pluginsURL, includingPropertiesForKeys: nil) {
            for item in items where item.pathExtension == "appex" {
                let plistURL = item.appendingPathComponent("Info.plist")
                if let dict = NSDictionary(contentsOf: plistURL) as? [String: Any],
                   let ext = dict["NSExtension"] as? [String: Any],
                   let point = ext["NSExtensionPointIdentifier"] as? String,
                   point == "com.apple.networkextension.packet-tunnel",
                   let bid = dict["CFBundleIdentifier"] as? String, !bid.isEmpty {
                    return bid
                }
            }
        }
        let mainID = Bundle.main.bundleIdentifier ?? VergeSharedConstants.defaultMainBundleID
        return "\(mainID)\(VergeSharedConstants.packetTunnelExtensionSuffix)"
    }

    // MARK: - NETunnelProviderManager Lifecycle

    private func observeVPNStatus() {
        statusObserver = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let conn = notification.object as? NEVPNConnection else { return }
            Task { @MainActor in
                self.handleVPNStatusChange(conn.status, connectedDate: conn.connectedDate)
            }
        }
    }

    private func handleVPNStatusChange(_ status: NEVPNStatus, connectedDate: Date?) {
        let prevState = self.state
        switch status {
        case .connected:
            self.connectedDate = connectedDate ?? Date()
            if prevState != .connected {
                hapticNotification(.success)
                showToast("\(l10n.toastConnected) · \(selectedNode.country(language)), \(selectedNode.city(language))",
                          kind: .success, duration: 2.6)
            }
            withAnimation(.spring(duration: 0.36, bounce: 0)) {
                state = .connected
            }
            if isSceneActive {
                startTelemetryLoop()
                pollTunnelStats()
            }
            startOrUpdateLiveActivity(force: true)
            syncWidgetSnapshot()

        case .connecting, .reasserting:
            withAnimation(.spring(duration: 0.26, bounce: 0)) {
                state = .connecting
            }

        case .disconnecting, .disconnected, .invalid:
            stopTelemetryLoop()
            endLiveActivity()
            self.connectedDate = nil
            withAnimation(.spring(duration: 0.28, bounce: 0)) {
                state = .disconnected
                elapsedSeconds = 0
                uploadVal = 0; uploadIsMB = false
                downloadVal = 0; downloadIsMB = false
                activeConnsCount = 0
                extensionMemoryMB = 0
                tunnelPoolReady = 0
                mobileBypassActiveInTunnel = false
                activeTunnelSni = ""
                customProxyFailCount = 0
            }
            syncWidgetSnapshot()

        @unknown default:
            break
        }
    }

    private func loadOrRefreshVPNManager() async {
        do {
            let managers = try await NETunnelProviderManager.loadAllFromPreferences()
            let expectedBundleID = discoverPacketTunnelBundleID()
            if let existing = managers.first(where: {
                ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == expectedBundleID
            }) ?? managers.first(where: {
                $0.localizedDescription == "Verge"
            }) ?? managers.first {
                self.tunnelManager = existing
                handleVPNStatusChange(existing.connection.status, connectedDate: existing.connection.connectedDate)
            }
        } catch {
            // Will create profile on first connect
        }
    }

    private func buildCurrentTunnelConfig() -> VergeTunnelConfig? {
        guard let keys = liveKeys else { return nil }
        let node = selectedNode
        guard !node.ip.isEmpty, node.ip != VergeSharedConstants.defaultServerHost else { return nil }
        let cPort = Int(customProxyPort.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        return VergeTunnelConfig(
            serverHost: node.ip,
            serverPort: node.port,
            sni: node.sni,
            psk: keys.psk,
            srvPub: keys.srv_pub,
            cliPriv: keys.cli_priv,
            splitRu: smartRouting,
            adBlock: adBlock,
            cleanDns: true,
            customProxyEnabled: customProxyEnabled && hasValidCustomProxy,
            customProxyMode: customProxyMode.rawValue,
            customProxyHost: customProxyHost.trimmingCharacters(in: .whitespacesAndNewlines),
            customProxyPort: cPort,
            customProxyUser: customProxyUser.trimmingCharacters(in: .whitespacesAndNewlines),
            customProxyPass: customProxyPass.trimmingCharacters(in: .whitespacesAndNewlines),
            socksPort: VergeSharedConstants.defaultSocksPort,
            httpPort: VergeSharedConstants.defaultHttpPort,
            mtu: VergeSharedConstants.defaultMTU,
            networkMode: networkMode.rawValue,
            mobileWhitelistSni: mobileWhitelistSni
        )
    }

    private func startAppNetworkMonitor() {
        guard appPathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let kind: DetectedNetworkKind = {
                if path.usesInterfaceType(.cellular) && !path.usesInterfaceType(.wifi) {
                    return .cellular
                }
                if path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet) {
                    return .wifi
                }
                if path.availableInterfaces.contains(where: { $0.type == .cellular }) &&
                   !path.availableInterfaces.contains(where: { $0.type == .wifi }) {
                    return .cellular
                }
                return .wifi
            }()
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.detectedNetwork != kind {
                    withAnimation(.spring(duration: 0.28, bounce: 0)) {
                        self.detectedNetwork = kind
                    }
                }
            }
        }
        monitor.start(queue: appPathQueue)
        self.appPathMonitor = monitor
    }

    private func configureManager(_ manager: NETunnelProviderManager, with cfg: VergeTunnelConfig) {
        let proto = (manager.protocolConfiguration as? NETunnelProviderProtocol) ?? NETunnelProviderProtocol()
        proto.providerBundleIdentifier = discoverPacketTunnelBundleID()
        proto.serverAddress = "\(cfg.serverHost):\(cfg.serverPort)"
        proto.providerConfiguration = cfg.toProviderConfiguration()
        proto.disconnectOnSleep = false
        manager.protocolConfiguration = proto
        manager.localizedDescription = "Verge"
        manager.isEnabled = true
        manager.onDemandRules = []
        manager.isOnDemandEnabled = false
    }

    private func friendlyVPNErrorMessage(_ error: Error) -> String {
        let nsErr = error as NSError
        if nsErr.domain == NEVPNErrorDomain {
            switch NEVPNError.Code(rawValue: nsErr.code) {
            case .configurationReadWriteFailed:
                return l10n.toastNeedCertNE
            case .configurationInvalid, .configurationDisabled:
                return l10n.toastConnectFail
            default:
                return l10n.toastConnectFail
            }
        }
        return l10n.toastConnectFail
    }

    @discardableResult
    func prepareVPNProfile(showToastOnResult: Bool = true) async -> NETunnelProviderManager? {
        guard let cfg = buildCurrentTunnelConfig() else {
            if showToastOnResult { showToast(l10n.toastMissingConfig, kind: .warning) }
            return nil
        }

        let manager: NETunnelProviderManager
        if let existing = self.tunnelManager {
            manager = existing
        } else {
            let loaded = (try? await NETunnelProviderManager.loadAllFromPreferences()) ?? []
            let expectedBundleID = discoverPacketTunnelBundleID()
            manager = loaded.first(where: {
                ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == expectedBundleID
            }) ?? loaded.first(where: {
                $0.localizedDescription == "Verge"
            }) ?? loaded.first ?? NETunnelProviderManager()
        }

        configureManager(manager, with: cfg)

        do {
            try await manager.saveToPreferences()
            try await manager.loadFromPreferences()
            self.tunnelManager = manager
            if showToastOnResult {
                showToast(l10n.toastProfileReady, kind: .success)
            }
            return manager
        } catch {
            showToast(friendlyVPNErrorMessage(error), kind: .warning, duration: 4.2)
            return nil
        }
    }

    private func savePreferencesOnly() async {
        guard let manager = tunnelManager, let cfg = buildCurrentTunnelConfig() else { return }
        configureManager(manager, with: cfg)
        try? await manager.saveToPreferences()
        try? await manager.loadFromPreferences()
    }

    func toggleConnection() {
        hapticImpact(.medium)
        switch state {
        case .disconnected:
            startConnect()
        case .connecting, .connected:
            disconnect()
        }
    }

    func startConnect() {
        connectTask?.cancel()

        guard buildCurrentTunnelConfig() != nil else {
            hapticNotification(.error)
            showToast(l10n.toastMissingConfig, kind: .warning, duration: 4.0)
            return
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
            tunnelPoolReady = 0
            customProxyFailCount = 0
            downHistory = Array(repeating: 0.08, count: 22)
            upHistory = Array(repeating: 0.08, count: 22)
        }
        lastTxBytes = 0
        lastRxBytes = 0
        lastCustomProxyFailNotified = 0

        connectTask = Task { [weak self] in
            guard let self else { return }
            guard let manager = await self.prepareVPNProfile(showToastOnResult: false) else {
                guard !Task.isCancelled else { return }
                self.hapticNotification(.error)
                withAnimation(.easeOut(duration: 0.2)) { self.state = .disconnected }
                return
            }
            guard !Task.isCancelled else { return }
            do {
                try manager.connection.startVPNTunnel()
            } catch {
                guard !Task.isCancelled else { return }
                self.hapticNotification(.error)
                self.showToast(self.friendlyVPNErrorMessage(error), kind: .warning, duration: 4.0)
                withAnimation(.easeOut(duration: 0.2)) { self.state = .disconnected }
            }
        }
    }

    func disconnect() {
        connectTask?.cancel()
        connectTask = nil
        stopSpeedTest()
        if let manager = tunnelManager {
            if manager.isOnDemandEnabled {
                manager.isOnDemandEnabled = false
                Task { try? await manager.saveToPreferences() }
            }
            manager.connection.stopVPNTunnel()
        }
        stopTelemetryLoop()
        endLiveActivity()
        withAnimation(.spring(duration: 0.28, bounce: 0)) {
            state = .disconnected
            elapsedSeconds = 0
            uploadVal = 0; uploadIsMB = false
            downloadVal = 0; downloadIsMB = false
            activeConnsCount = 0
            extensionMemoryMB = 0
            tunnelPoolReady = 0
            mobileBypassActiveInTunnel = false
            activeTunnelSni = ""
            customProxyFailCount = 0
        }
        syncWidgetSnapshot()
    }

    // MARK: - Live IPC Telemetry & Runtime Controls

    private func pushRuntimeSettingsToTunnel() {
        Task { await savePreferencesOnly() }
        guard state == .connected,
              let session = tunnelManager?.connection as? NETunnelProviderSession else { return }

        let req = TunnelIPCRequest(
            action: .updateRuntime,
            splitRu: smartRouting,
            adBlock: adBlock,
            customProxyEnabled: customProxyEnabled && hasValidCustomProxy,
            customProxyMode: customProxyMode.rawValue,
            customProxyHost: customProxyHost.trimmingCharacters(in: .whitespacesAndNewlines),
            customProxyPort: Int(customProxyPort.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
            customProxyUser: customProxyUser.trimmingCharacters(in: .whitespacesAndNewlines),
            customProxyPass: customProxyPass.trimmingCharacters(in: .whitespacesAndNewlines),
            networkMode: networkMode.rawValue,
            mobileWhitelistSni: mobileWhitelistSni
        )
        guard let data = try? JSONEncoder().encode(req) else { return }
        try? session.sendProviderMessage(data) { [weak self] _ in
            Task { @MainActor in
                self?.pollTunnelStats()
            }
        }
    }

    func resetTunnelPool() {
        hapticImpact(.medium)
        guard state == .connected,
              let session = tunnelManager?.connection as? NETunnelProviderSession,
              let payload = try? JSONEncoder().encode(TunnelIPCRequest(action: .resetPool)) else { return }
        try? session.sendProviderMessage(payload) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.hapticNotification(.success)
                self.showToast(self.l10n.diagResetToast, kind: .success, duration: 2.4)
                self.pollTunnelStats()
            }
        }
    }

    private func startTelemetryLoop() {
        guard isSceneActive else { return }
        telemetryTimer?.invalidate()
        telemetryTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pollTunnelStats()
            }
        }
    }

    private func stopTelemetryLoop() {
        telemetryTimer?.invalidate()
        telemetryTimer = nil
    }

    private func pollTunnelStats() {
        guard state == .connected, isSceneActive else { return }
        if let since = connectedDate {
            elapsedSeconds = max(0, Int(Date().timeIntervalSince(since)))
        } else {
            elapsedSeconds += 1
        }

        guard let session = tunnelManager?.connection as? NETunnelProviderSession,
              let payload = try? JSONEncoder().encode(TunnelIPCRequest(action: .getStats)) else { return }

        try? session.sendProviderMessage(payload) { [weak self] data in
            guard let self, let data,
                  let st = try? JSONDecoder().decode(TunnelIPCStatsResponse.self, from: data) else { return }
            Task { @MainActor in
                guard self.state == .connected else { return }
                let dTx = st.txBytes >= self.lastTxBytes ? (st.txBytes - self.lastTxBytes) : 0
                let dRx = st.rxBytes >= self.lastRxBytes ? (st.rxBytes - self.lastRxBytes) : 0
                self.lastTxBytes = st.txBytes
                self.lastRxBytes = st.rxBytes

                let prevBypass = self.mobileBypassActiveInTunnel
                let prevSni = self.activeTunnelSni

                self.blockedAdsCount = st.blockedAds
                self.vpnConnsCount = st.vpnConns
                self.directConnsCount = st.directConns
                self.activeConnsCount = Int(st.activeConns)
                self.activeBindInterface = st.bindInterface
                self.extensionMemoryMB = Double(st.memoryFootprintBytes) / (1024.0 * 1024.0)
                self.mobileBypassActiveInTunnel = st.mobileBypassActive
                self.tunnelPoolReady = Int(st.poolReady)
                self.tunnelDnsMode = st.dnsMode
                self.customProxyFailCount = st.customProxyFail
                if !st.activeSni.isEmpty {
                    self.activeTunnelSni = st.activeSni
                }
                if self.customProxyEnabled && self.hasValidCustomProxy &&
                   st.customProxyFail >= self.lastCustomProxyFailNotified + 2 {
                    self.lastCustomProxyFailNotified = st.customProxyFail
                    self.showToast(
                        self.l10n.toastCustomProxyFail,
                        kind: .warning,
                        duration: 6.5,
                        actionTitle: self.l10n.toastDisableProxyBtn,
                        actionId: "disable_custom_proxy"
                    )
                }
                if let net = DetectedNetworkKind(rawValue: st.detectedNetwork), net != .other {
                    self.detectedNetwork = net
                }
                if st.connectedSince > 0 {
                    self.connectedDate = Date(timeIntervalSince1970: st.connectedSince)
                }

                let (uVal, uMB) = Self.formatRate(dTx)
                let (dVal, dMB) = Self.formatRate(dRx)
                withAnimation(.easeOut(duration: 0.25)) {
                    self.uploadVal = uVal; self.uploadIsMB = uMB
                    self.downloadVal = dVal; self.downloadIsMB = dMB
                    self.upHistory.removeFirst()
                    self.upHistory.append(min(0.95, max(0.08, Double(dTx) / 1_200_000.0)))
                    self.downHistory.removeFirst()
                    self.downHistory.append(min(0.95, max(0.08, Double(dRx) / 5_000_000.0)))
                }

                // Update Live Activity at most every 10s or when bypass/SNI changes (never spam WidgetKit budget!)
                let now = Date().timeIntervalSinceReferenceDate
                if prevBypass != self.mobileBypassActiveInTunnel || prevSni != self.activeTunnelSni {
                    self.startOrUpdateLiveActivity(force: true)
                    self.syncWidgetSnapshot()
                } else if now - self.lastLiveActivityUpdate >= 10.0 {
                    self.startOrUpdateLiveActivity(force: false)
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

    // MARK: - Live Activity (Dynamic Island + Lock Screen) & Widget / Control Center Sync

    private func startOrUpdateLiveActivity(force: Bool = false) {
        #if canImport(ActivityKit)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let now = Date().timeIntervalSinceReferenceDate
        if !force && (now - lastLiveActivityUpdate) < 8.0 { return }
        lastLiveActivityUpdate = now

        // Re-adopt existing Live Activity after app relaunch to prevent duplicates
        if currentActivity == nil {
            currentActivity = Activity<VergeTunnelActivityAttributes>.activities.first
        }

        let node = selectedNode
        let proxyLabel: String? = (customProxyEnabled && hasValidCustomProxy) ? l10n.proxyBadge : nil
        let contentState = VergeTunnelActivityAttributes.ContentState(
            isConnected: state == .connected,
            connectedSince: connectedDate ?? Date(),
            pingMs: node.pingMs,
            customProxyLabel: proxyLabel,
            downloadText: "\(downloadVal) \(downloadUnit)",
            uploadText: "\(uploadVal) \(uploadUnit)",
            blockedAds: blockedAdsCount,
            mobileBypassActive: isMobileBypassEffective,
            activeSni: activeTunnelSni
        )

        if let act = currentActivity {
            Task {
                await act.update(ActivityContent(state: contentState, staleDate: nil))
            }
        } else if state == .connected {
            let attrs = VergeTunnelActivityAttributes(
                serverCountry: node.country(language),
                serverCity: node.city(language),
                themeRaw: theme.rawValue,
                langRaw: language.rawValue
            )
            currentActivity = try? Activity.request(
                attributes: attrs,
                content: ActivityContent(state: contentState, staleDate: nil),
                pushType: nil
            )
        }
        #endif
    }

    private func endLiveActivity() {
        #if canImport(ActivityKit)
        let all = Activity<VergeTunnelActivityAttributes>.activities
        currentActivity = nil
        guard !all.isEmpty else { return }
        let finalState = VergeTunnelActivityAttributes.ContentState(
            isConnected: false,
            connectedSince: Date(),
            pingMs: selectedNode.pingMs,
            customProxyLabel: nil,
            downloadText: "0 \(l10n.unitKBps)",
            uploadText: "0 \(l10n.unitKBps)",
            blockedAds: blockedAdsCount,
            mobileBypassActive: false,
            activeSni: ""
        )
        Task {
            for act in all {
                await act.end(ActivityContent(state: finalState, staleDate: nil), dismissalPolicy: .immediate)
            }
        }
        #endif
    }

    private func syncWidgetSnapshot() {
        let node = selectedNode
        let snap = VergeWidgetSnapshot(
            isConnected: state == .connected,
            serverCountry: node.country(language),
            serverCity: node.city(language),
            pingMs: node.pingMs,
            themeRaw: theme.rawValue,
            langRaw: language.rawValue,
            connectedSince: connectedDate?.timeIntervalSince1970 ?? 0,
            customProxyActive: customProxyEnabled && hasValidCustomProxy,
            blockedAds: blockedAdsCount,
            mobileBypassActive: isMobileBypassEffective,
            activeSni: activeTunnelSni
        )
        snap.save()
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        if #available(iOS 18.0, *) {
            ControlCenter.shared.reloadAllControls()
        }
        #endif
    }

    // MARK: - Custom SOCKS5 Proxy Persistence & Native RFC 1928/1929 Test

    private func loadSavedCustomProxy() {
        let ud = UserDefaults.standard
        customProxyHost = ud.string(forKey: "verge_cproxy_host") ?? ""
        customProxyPort = ud.string(forKey: "verge_cproxy_port") ?? ""
        customProxyUser = ud.string(forKey: "verge_cproxy_user") ?? ""
        customProxyPass = ud.string(forKey: "verge_cproxy_pass") ?? ""
        if let m = ud.string(forKey: "verge_cproxy_mode"), let mode = CustomProxyMode(rawValue: m) {
            customProxyMode = mode
        }
        customProxyEnabled = ud.bool(forKey: "verge_cproxy_enabled") && hasValidCustomProxy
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
        customProxyFailCount = 0
        lastCustomProxyFailNotified = 0
        customProxyEnabled = enable && hasValidCustomProxy
        pushRuntimeSettingsToTunnel()
        syncWidgetSnapshot()
        hapticNotification(.success)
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
        pushRuntimeSettingsToTunnel()
        syncWidgetSnapshot()
    }

    func testCustomProxy(host: String, port: String, user: String, pass: String) {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let p = Int(port.trimmingCharacters(in: .whitespacesAndNewlines)), !h.isEmpty, p > 0, p <= 65535 else {
            proxyCheckState = .failed(l10n.proxyInvalidHint)
            return
        }
        proxyCheckState = .testing
        let failMsg = l10n.proxyTestFailed

        Task.detached(priority: .userInitiated) {
            let t0 = CFAbsoluteTimeGetCurrent()
            guard let jsonBytes = Self.socks5HttpGet(proxyHost: h, proxyPort: UInt16(p), user: user, pass: pass,
                                                     targetHost: "ip-api.com", targetPort: 80, path: "/json/"),
                  let json = try? JSONSerialization.jsonObject(with: jsonBytes) as? [String: Any],
                  let ip = json["query"] as? String else {
                await MainActor.run { self.proxyCheckState = .failed(failMsg) }
                return
            }
            let rtt = max(1, Int((CFAbsoluteTimeGetCurrent() - t0) * 1000.0))
            let country = (json["country"] as? String) ?? (json["countryCode"] as? String) ?? "US"
            let city = (json["city"] as? String) ?? (json["regionName"] as? String) ?? ""
            let isp = (json["isp"] as? String) ?? "ISP"
            await MainActor.run {
                self.hapticNotification(.success)
                self.proxyCheckState = .success(ip: ip, country: country, city: city, isp: isp, pingMs: rtt)
            }
        }
    }

    /// Lightweight pure-POSIX RFC 1928/1929 SOCKS5 test (works inside iOS sandbox without external libs)
    private nonisolated static func socks5HttpGet(proxyHost: String, proxyPort: UInt16,
                                                  user: String, pass: String,
                                                  targetHost: String, targetPort: UInt16,
                                                  path: String) -> Data? {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(proxyHost, "\(proxyPort)", &hints, &res) == 0, let addr = res else { return nil }
        defer { freeaddrinfo(addr) }

        let fd = socket(addr.pointee.ai_family, addr.pointee.ai_socktype, addr.pointee.ai_protocol)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var tv = timeval(tv_sec: 7, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        guard connect(fd, addr.pointee.ai_addr, addr.pointee.ai_addrlen) == 0 else { return nil }

        func writeAll(_ bytes: [UInt8]) -> Bool {
            var sent = 0
            while sent < bytes.count {
                let n = bytes.withUnsafeBytes { ptr in
                    send(fd, ptr.baseAddress!.advanced(by: sent), bytes.count - sent, 0)
                }
                if n <= 0 { return false }
                sent += n
            }
            return true
        }
        func readExact(_ count: Int) -> [UInt8]? {
            var buf = [UInt8](repeating: 0, count: count)
            var got = 0
            while got < count {
                let n = buf.withUnsafeMutableBytes { ptr in
                    recv(fd, ptr.baseAddress!.advanced(by: got), count - got, 0)
                }
                if n <= 0 { return nil }
                got += n
            }
            return buf
        }

        let greet: [UInt8] = user.isEmpty ? [0x05, 0x01, 0x00] : [0x05, 0x02, 0x00, 0x02]
        guard writeAll(greet), let mrep = readExact(2), mrep[0] == 0x05 else { return nil }

        if mrep[1] == 0x02 {
            let ub = Array(user.utf8), pb = Array(pass.utf8)
            guard ub.count <= 255, pb.count <= 255 else { return nil }
            let auth: [UInt8] = [0x01, UInt8(ub.count)] + ub + [UInt8(pb.count)] + pb
            guard writeAll(auth), let arep = readExact(2), arep[1] == 0x00 else { return nil }
        } else if mrep[1] != 0x00 {
            return nil
        }

        let hb = Array(targetHost.utf8)
        guard hb.count <= 255 else { return nil }
        let creq: [UInt8] = [0x05, 0x01, 0x00, 0x03, UInt8(hb.count)] + hb + [UInt8(targetPort >> 8), UInt8(targetPort & 0xFF)]
        guard writeAll(creq), let chdr = readExact(4), chdr[0] == 0x05, chdr[1] == 0x00 else { return nil }
        switch chdr[3] {
        case 0x01: guard readExact(6) != nil else { return nil }
        case 0x04: guard readExact(18) != nil else { return nil }
        case 0x03:
            guard let dl = readExact(1), readExact(Int(dl[0]) + 2) != nil else { return nil }
        default: return nil
        }

        let httpReq = "GET \(path) HTTP/1.1\r\nHost: \(targetHost)\r\nConnection: close\r\n\r\n"
        guard writeAll(Array(httpReq.utf8)) else { return nil }

        var raw = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while raw.count < 32768 {
            let n = recv(fd, &chunk, chunk.count, 0)
            if n <= 0 { break }
            raw.append(contentsOf: chunk[0..<n])
        }
        guard let str = String(data: raw, encoding: .utf8),
              let range = str.range(of: "\r\n\r\n") else { return nil }
        let body = String(str[range.upperBound...])
        return body.data(using: .utf8)
    }

    // MARK: - Background Origin Detection (12 Regions, only when disconnected, ipwho.is -> get.geojs.io)

    func detectApproximateOrigin(force: Bool = false) {
        guard state == .disconnected else { return }
        let now = Date().timeIntervalSinceReferenceDate
        if !force && lastOriginDetectAt > 0 && (now - lastOriginDetectAt) < 300.0 {
            return
        }
        lastOriginDetectAt = now
        Task {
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

    /// 12-region bucketing synced 1:1 with macOS KestrelEngine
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

    // MARK: - Native Non-Blocking TCP Ping

    private nonisolated static func tcpPingMs(host: String, port: UInt16, timeoutMs: Int32 = 1800) -> Int? {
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
        guard poll(&pfd, 1, timeoutMs) > 0 else { return nil }

        var err: Int32 = 0
        var elen = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &elen) == 0, err == 0 else { return nil }
        return max(1, Int((CFAbsoluteTimeGetCurrent() - t0) * 1000.0))
    }

    func measureRealPings(silent: Bool = false) {
        if !silent { isRefreshingPings = true }
        let snapshot = nodes.enumerated().map { ($0.offset, $0.element.ip, UInt16($0.element.port)) }
        let group = DispatchGroup()
        for (idx, host, port) in snapshot {
            if host.isEmpty || host == VergeSharedConstants.defaultServerHost { continue }
            group.enter()
            DispatchQueue.global(qos: .background).async { [weak self] in
                defer { group.leave() }
                if let ms = Self.tcpPingMs(host: host, port: port, timeoutMs: 1400) {
                    Task { @MainActor in
                        guard let self, idx < self.nodes.count else { return }
                        self.nodes[idx].pingMs = ms
                        self.nodes[idx].bars = ms < 155 ? 4 : (ms < 210 ? 3 : 2)
                        if idx == self.selectedNodeIndex {
                            self.pingHistory.append(ms)
                            if self.pingHistory.count > 16 {
                                self.pingHistory.removeFirst(self.pingHistory.count - 16)
                            }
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

    private func startAutoPingTimer() {
        guard isSceneActive else { return }
        autoPingTimer?.invalidate()
        autoPingTimer = Timer.scheduledTimer(withTimeInterval: 8.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isSceneActive, self.isActivated, !self.speedPhase.isRunning, !self.isRefreshingPings else { return }
                self.measureRealPings(silent: true)
            }
        }
    }

    private func stopAutoPingTimer() {
        autoPingTimer?.invalidate()
        autoPingTimer = nil
    }

    // MARK: - Honest High-Efficiency Speed Test (Chunked URLSessionDataDelegate, Zero Leaks)

    func toggleSpeedTest() {
        hapticImpact(.light)
        if speedPhase.isRunning {
            stopSpeedTest()
        } else {
            startSpeedTest()
        }
    }

    func stopSpeedTest() {
        speedTask?.cancel()
        speedTask = nil
        for s in activeSpeedSessions {
            s.invalidateAndCancel()
        }
        activeSpeedSessions.removeAll()
        if speedPhase.isRunning {
            withAnimation(.easeOut(duration: 0.24)) {
                speedPhase = (speedDownMbps != nil || speedPingMs != nil) ? .done : .idle
                speedGaugeMbps = speedDownMbps ?? 0
            }
        }
    }

    func startSpeedTest() {
        stopSpeedTest()
        let viaVerge = (state == .connected)
        let locLabel = viaVerge ? "\(selectedNode.country(language)), \(selectedNode.city(language))" : ""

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

        speedTask = Task { [weak self] in
            await self?.runLiveSpeedTest()
        }
    }

    private func makeSpeedSession(delegate: URLSessionDelegate? = nil, timeout: TimeInterval = 8) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.urlCache = nil
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 3
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        ]
        let sess = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        activeSpeedSessions.append(sess)
        return sess
    }

    private func runLiveSpeedTest() async {
        let collector = PingMetricsCollector()
        let pingSession = makeSpeedSession(delegate: collector, timeout: 3.5)
        let fallbackDownURL = URL(string: "https://ash-speed.hetzner.com/100MB.bin")
        let downCollector = SpeedDownloadCollector(fallbackURL: fallbackDownURL)
        let downSession = makeSpeedSession(delegate: downCollector, timeout: 8.5)
        downCollector.attach(session: downSession)
        let upSession = makeSpeedSession(timeout: 7.5)

        defer {
            pingSession.invalidateAndCancel()
            downSession.invalidateAndCancel()
            upSession.invalidateAndCancel()
            activeSpeedSessions.removeAll { $0 === pingSession || $0 === downSession || $0 === upSession }
        }

        // Phase 1: 1-RTT HTTP Ping (Cloudflare with gstatic fallback for restricted cellular links)
        let pingCandidates = [
            "https://speed.cloudflare.com/__down?bytes=0",
            "https://cp.cloudflare.com/generate_204",
            "https://www.gstatic.com/generate_204"
        ]
        var activePingURL: URL? = nil
        for raw in pingCandidates {
            guard !Task.isCancelled, let u = URL(string: raw) else { break }
            var req = URLRequest(url: u)
            req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            if raw.contains("cloudflare") {
                req.setValue("https://speed.cloudflare.com/", forHTTPHeaderField: "Referer")
            }
            if let (_, resp) = try? await pingSession.data(for: req),
               let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                activePingURL = u
                if let med = collector.medianMs() {
                    withAnimation(.easeOut(duration: 0.14)) { self.speedPingMs = med }
                }
                break
            }
        }
        if let pingURL = activePingURL {
            var pingReq = URLRequest(url: pingURL)
            pingReq.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            if pingURL.host?.contains("cloudflare") == true {
                pingReq.setValue("https://speed.cloudflare.com/", forHTTPHeaderField: "Referer")
            }
            for _ in 0..<3 {
                guard !Task.isCancelled else { return }
                if let (_, resp) = try? await pingSession.data(for: pingReq),
                   let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                   let med = collector.medianMs() {
                    withAnimation(.easeOut(duration: 0.14)) {
                        self.speedPingMs = med
                    }
                }
                try? await Task.sleep(nanoseconds: 55_000_000)
            }
        }
        guard !Task.isCancelled else { return }

        // Phase 2: 3-stream chunked Download (URLSessionDataDelegate - zero 1-byte overhead)
        withAnimation(.easeOut(duration: 0.2)) {
            self.speedPhase = .download
            self.speedGaugeMbps = 0
        }

        let downStart = CFAbsoluteTimeGetCurrent()
        let cfDownURL = URL(string: "https://speed.cloudflare.com/__down?bytes=25000000")!
        var downTasks: [URLSessionDataTask] = []
        for _ in 0..<3 {
            var req = URLRequest(url: cfDownURL)
            req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            req.setValue("https://speed.cloudflare.com/", forHTTPHeaderField: "Referer")
            let t = downSession.dataTask(with: req)
            downTasks.append(t)
            t.resume()
        }

        var downSamples: [Double] = []
        var prevBytes: Int64 = 0
        var prevTime = downStart
        var smoothMbps: Double = 0
        var steadyStartBytes: Int64 = 0
        var steadyStartTime: Double = 0

        for tick in 1...38 {
            guard !Task.isCancelled else {
                downTasks.forEach { $0.cancel() }
                return
            }
            try? await Task.sleep(nanoseconds: 105_000_000)
            let now = CFAbsoluteTimeGetCurrent()
            let cur = downCollector.value()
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
            if downSamples.count > 26 { downSamples.removeFirst() }

            withAnimation(.easeOut(duration: 0.12)) {
                self.speedGaugeMbps = shown
                self.speedDownMbps = shown
                self.speedDownSamples = downSamples
            }
        }
        downTasks.forEach { $0.cancel() }
        downSession.invalidateAndCancel()

        let finalDownTime = CFAbsoluteTimeGetCurrent()
        let finalDownBytes = downCollector.value()
        if finalDownBytes > 0 {
            let avgDown: Double = {
                if steadyStartTime > 0 && finalDownTime > steadyStartTime + 0.5 && finalDownBytes > steadyStartBytes {
                    return Double(finalDownBytes - steadyStartBytes) * 8.0 / (finalDownTime - steadyStartTime) / 1_000_000.0
                }
                return Double(finalDownBytes) * 8.0 / max(0.2, finalDownTime - downStart) / 1_000_000.0
            }()
            withAnimation(.easeOut(duration: 0.2)) {
                self.speedDownMbps = avgDown
            }
        } else if self.speedPingMs == nil {
            showToast(l10n.speedFailedToast, kind: .warning)
            withAnimation(.easeOut(duration: 0.24)) {
                self.speedPhase = .idle
                self.speedGaugeMbps = 0
            }
            return
        }
        guard !Task.isCancelled else { return }

        // Phase 3: Upload (512 KB chunks - responsive on both Wi-Fi and LTE/5G)
        withAnimation(.easeOut(duration: 0.2)) {
            self.speedPhase = .upload
            self.speedGaugeMbps = 0
        }
        try? await Task.sleep(nanoseconds: 140_000_000)

        let upURL = URL(string: "https://speed.cloudflare.com/__up")!
        let payload = Data(repeating: 0x5A, count: 524_288)
        var upSamples: [Double] = []
        var upRates: [Double] = []
        var smoothUp: Double = 0
        let upDeadline = CFAbsoluteTimeGetCurrent() + 3.6

        for _ in 0..<8 {
            guard !Task.isCancelled && CFAbsoluteTimeGetCurrent() < upDeadline else { break }
            var req = URLRequest(url: upURL)
            req.httpMethod = "POST"
            req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            req.setValue("https://speed.cloudflare.com/", forHTTPHeaderField: "Referer")
            let t0 = CFAbsoluteTimeGetCurrent()
            do {
                let (_, resp) = try await upSession.upload(for: req, from: payload)
                if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                    let dt = max(0.03, CFAbsoluteTimeGetCurrent() - t0)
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
        hapticNotification(.success)
        withAnimation(.spring(duration: 0.35, bounce: 0)) {
            if let u = finalUp { self.speedUpMbps = u }
            self.speedPhase = .done
            self.speedGaugeMbps = self.speedDownMbps ?? 0
        }
    }
}
