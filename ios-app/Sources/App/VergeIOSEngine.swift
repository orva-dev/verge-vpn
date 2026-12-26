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

    // VPN State & Telemetry
    @Published var state: TunnelState = .disconnected
    @Published var elapsedSeconds: Int = 0
    @Published var uploadVal: Int = 0
    @Published var uploadUnit: String = "KB/S"
    @Published var downloadVal: Int = 0
    @Published var downloadUnit: String = "KB/S"
    @Published var downHistory: [Double] = Array(repeating: 0.08, count: 22)
    @Published var upHistory: [Double] = Array(repeating: 0.08, count: 22)
    @Published var blockedAdsCount: UInt64 = 0
    @Published var vpnConnsCount: UInt64 = 0
    @Published var directConnsCount: UInt64 = 0
    @Published var activeConnsCount: Int = 0
    @Published var extensionMemoryMB: Double = 0.0
    @Published var activeBindInterface: String = ""

    // Auto Wi-Fi / Cellular Detection & Mobile Whitelist Bypass (Miranda / RF TSPU)
    @Published var networkMode: NetworkTransportMode = .auto {
        didSet {
            UserDefaults.standard.set(networkMode.rawValue, forKey: "verge_net_mode")
            if isReady { pushRuntimeSettingsToTunnel() }
        }
    }
    @Published var detectedNetwork: DetectedNetworkKind = .wifi
    @Published var mobileBypassActiveInTunnel: Bool = false
    @Published var activeTunnelSni: String = ""
    @Published var mobileWhitelistSni: String = "max.ru" {
        didSet {
            UserDefaults.standard.set(mobileWhitelistSni, forKey: "verge_mobile_sni")
            if isReady { pushRuntimeSettingsToTunnel() }
        }
    }

    var isMobileBypassEffective: Bool {
        if state == .connected {
            return mobileBypassActiveInTunnel || networkMode == .mobile || (networkMode == .auto && detectedNetwork == .cellular)
        }
        switch networkMode {
        case .mobile: return true
        case .wifi:   return false
        case .auto:   return detectedNetwork == .cellular
        }
    }

    // Real tunnel controls
    @Published var smartRouting: Bool = true {
        didSet {
            UserDefaults.standard.set(smartRouting, forKey: "verge_smart_ru")
            if isReady { pushRuntimeSettingsToTunnel() }
        }
    }
    @Published var adBlock: Bool = true {
        didSet {
            UserDefaults.standard.set(adBlock, forKey: "verge_adblock")
            if isReady { pushRuntimeSettingsToTunnel() }
        }
    }
    @Published var cleanDns: Bool = true {
        didSet {
            UserDefaults.standard.set(cleanDns, forKey: "verge_clean_dns")
            if isReady { Task { await savePreferencesOnly() } }
        }
    }

    // Custom SOCKS5 Proxy over VPN
    @Published var customProxyEnabled: Bool = false {
        didSet {
            UserDefaults.standard.set(customProxyEnabled, forKey: "verge_cproxy_enabled")
            if isReady {
                pushRuntimeSettingsToTunnel()
                syncWidgetSnapshot()
            }
        }
    }
    @Published var customProxyMode: CustomProxyMode = .ai {
        didSet {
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
    private var liveKeys: LiveCryptoConfig?
    private var tunnelManager: NETunnelProviderManager?
    private var statusObserver: NSObjectProtocol?
    private var appPathMonitor: NWPathMonitor?
    private let appPathQueue = DispatchQueue(label: "io.verge.kestrel.app-path", qos: .utility)
    private var telemetryTimer: Timer?
    private var autoPingTimer: Timer?
    private var toastTask: Task<Void, Never>?
    private var speedTask: Task<Void, Never>?

    private var lastTxBytes: UInt64 = 0
    private var lastRxBytes: UInt64 = 0
    private var connectedDate: Date?

    #if canImport(ActivityKit)
    private var currentActivity: Activity<VergeTunnelActivityAttributes>?
    #endif

    var l10n: L10n { L10n(lang: language) }
    var selectedNode: ServerNode { nodes[min(selectedNodeIndex, max(0, nodes.count - 1))] }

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
            return "\(country) · \(customProxyHost):\(customProxyPort) · \(ping) \(l10n.speedUnitMs) · \(modeText)"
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
        if ud.object(forKey: "verge_clean_dns") != nil {
            self.cleanDns = ud.bool(forKey: "verge_clean_dns")
        }
        if let rawMode = ud.string(forKey: "verge_net_mode"), let m = NetworkTransportMode(rawValue: rawMode) {
            self.networkMode = m
        }
        if let savedSni = ud.string(forKey: "verge_mobile_sni"), !savedSni.isEmpty {
            self.mobileWhitelistSni = savedSni
        }

        loadLiveKeys()

        let srvHost = liveKeys?.server_ip ?? VergeSharedConstants.defaultServerHost
        let srvPort = liveKeys?.server_port ?? VergeSharedConstants.defaultServerPort
        let srvSni  = liveKeys?.sni ?? VergeSharedConstants.defaultSNI

        self.nodes = [
            ServerNode(
                id: UUID(),
                countryRu: "США", countryEn: "United States",
                cityRu: "Нью-Йорк", cityEn: "New York",
                ip: srvHost, port: srvPort, sni: srvSni,
                code: .us, pingMs: 144, bars: 4,
                mapPoint: CGPoint(x: 0.14, y: 0.76)
            )
        ]
        self.pingHistory = [144]

        loadSavedCustomProxy()

        if let expectedHash = liveKeys?.access_key_sha256?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !expectedHash.isEmpty,
           let saved = ud.string(forKey: Self.keyDefaultsStorage),
           Self.sha256Hex(saved) == expectedHash {
            self.activeKey = saved
            self.isActivated = true
        }

        isReady = true
        startAppNetworkMonitor()
        observeVPNStatus()
        Task {
            await loadOrRefreshVPNManager()
            measureRealPings(silent: true)
            detectApproximateOrigin()
        }
        startAutoPingTimer()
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

    func showToast(_ message: String, kind: ToastKind = .info, duration: Double = 3.2) {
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

    // MARK: - Live Keys & Activation

    private func loadLiveKeys() {
        guard let url = Bundle.main.url(forResource: "live_config", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let cfg = try? JSONDecoder().decode(LiveCryptoConfig.self, from: data) else {
            return
        }
        self.liveKeys = cfg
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

    func activate(key raw: String) -> Bool {
        let clean = Self.normalizeAccessKey(raw)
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
        withAnimation(.spring(duration: 0.35, bounce: 0)) {
            isActivated = false
            showCelebration = false
            activeKey = ""
        }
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
                showToast(l10n.toastConnected, kind: .success, duration: 2.6)
            }
            withAnimation(.spring(duration: 0.36, bounce: 0)) {
                state = .connected
            }
            startTelemetryLoop()
            startOrUpdateLiveActivity()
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
                uploadVal = 0; uploadUnit = "KB/S"
                downloadVal = 0; downloadUnit = "KB/S"
                activeConnsCount = 0
                extensionMemoryMB = 0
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
            cleanDns: cleanDns,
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

    @discardableResult
    func prepareVPNProfile(showToastOnResult: Bool = true) async -> NETunnelProviderManager? {
        guard let cfg = buildCurrentTunnelConfig() else {
            if showToastOnResult { showToast(l10n.toastConnectFail, kind: .warning) }
            return nil
        }

        let manager: NETunnelProviderManager
        if let existing = self.tunnelManager {
            manager = existing
        } else {
            let loaded = (try? await NETunnelProviderManager.loadAllFromPreferences()) ?? []
            manager = loaded.first ?? NETunnelProviderManager()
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
            let nsErr = error as NSError
            if nsErr.domain == NEVPNErrorDomain && nsErr.code == NEVPNError.configurationReadWriteFailed.rawValue {
                showToast(l10n.toastNeedCertNE, kind: .warning, duration: 4.2)
            } else if showToastOnResult {
                showToast(l10n.toastConnectFail, kind: .warning)
            }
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
        withAnimation(.spring(duration: 0.28, bounce: 0)) {
            state = .connecting
            elapsedSeconds = 0
            uploadVal = 0; uploadUnit = "KB/S"
            downloadVal = 0; downloadUnit = "KB/S"
            blockedAdsCount = 0
            vpnConnsCount = 0
            directConnsCount = 0
            activeConnsCount = 0
            downHistory = Array(repeating: 0.08, count: 22)
            upHistory = Array(repeating: 0.08, count: 22)
        }
        lastTxBytes = 0
        lastRxBytes = 0

        Task {
            guard let manager = await prepareVPNProfile(showToastOnResult: false) else {
                hapticNotification(.error)
                withAnimation(.easeOut(duration: 0.2)) { self.state = .disconnected }
                return
            }
            do {
                try manager.connection.startVPNTunnel()
            } catch {
                hapticNotification(.error)
                showToast(l10n.toastConnectFail, kind: .warning, duration: 4.0)
                withAnimation(.easeOut(duration: 0.2)) { self.state = .disconnected }
            }
        }
    }

    func disconnect() {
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
            uploadVal = 0; uploadUnit = "KB/S"
            downloadVal = 0; downloadUnit = "KB/S"
            activeConnsCount = 0
            extensionMemoryMB = 0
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
        try? session.sendProviderMessage(data) { _ in }
    }

    private func startTelemetryLoop() {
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
        guard state == .connected else { return }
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
                let dTx = st.txBytes >= self.lastTxBytes ? (st.txBytes - self.lastTxBytes) : 0
                let dRx = st.rxBytes >= self.lastRxBytes ? (st.rxBytes - self.lastRxBytes) : 0
                self.lastTxBytes = st.txBytes
                self.lastRxBytes = st.rxBytes

                self.blockedAdsCount = st.blockedAds
                self.vpnConnsCount = st.vpnConns
                self.directConnsCount = st.directConns
                self.activeConnsCount = Int(st.activeConns)
                self.activeBindInterface = st.bindInterface
                self.extensionMemoryMB = Double(st.memoryFootprintBytes) / (1024.0 * 1024.0)
                self.mobileBypassActiveInTunnel = st.mobileBypassActive
                if !st.activeSni.isEmpty {
                    self.activeTunnelSni = st.activeSni
                }
                if let net = DetectedNetworkKind(rawValue: st.detectedNetwork), net != .other {
                    self.detectedNetwork = net
                }
                if st.connectedSince > 0 {
                    self.connectedDate = Date(timeIntervalSince1970: st.connectedSince)
                }

                let (uVal, uUnit) = Self.formatRate(dTx)
                let (dVal, dUnit) = Self.formatRate(dRx)
                withAnimation(.easeOut(duration: 0.25)) {
                    self.uploadVal = uVal; self.uploadUnit = uUnit
                    self.downloadVal = dVal; self.downloadUnit = dUnit
                    self.upHistory.removeFirst()
                    self.upHistory.append(min(0.95, max(0.08, Double(dTx) / 1_200_000.0)))
                    self.downHistory.removeFirst()
                    self.downHistory.append(min(0.95, max(0.08, Double(dRx) / 5_000_000.0)))
                }

                if self.elapsedSeconds % 5 == 0 {
                    self.startOrUpdateLiveActivity()
                    self.syncWidgetSnapshot()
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

    // MARK: - Live Activity (Dynamic Island + Lock Screen) & Widget Snapshot

    private func startOrUpdateLiveActivity() {
        #if canImport(ActivityKit)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let node = selectedNode
        let proxyLabel: String? = (customProxyEnabled && hasValidCustomProxy) ? l10n.proxyBadge : nil
        let contentState = VergeTunnelActivityAttributes.ContentState(
            isConnected: state == .connected,
            connectedSince: connectedDate ?? Date(),
            pingMs: node.pingMs,
            customProxyLabel: proxyLabel,
            downloadText: "\(downloadVal) \(downloadUnit)",
            uploadText: "\(uploadVal) \(uploadUnit)",
            blockedAds: blockedAdsCount
        )

        if let act = currentActivity {
            Task {
                await act.update(ActivityContent(state: contentState, staleDate: nil))
            }
        } else if state == .connected {
            let attrs = VergeTunnelActivityAttributes(
                serverCountry: node.country(language),
                serverCity: node.city(language),
                themeRaw: theme.rawValue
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
        guard let act = currentActivity else { return }
        currentActivity = nil
        let finalState = VergeTunnelActivityAttributes.ContentState(
            isConnected: false,
            connectedSince: Date(),
            pingMs: selectedNode.pingMs,
            customProxyLabel: nil,
            downloadText: "0 KB/S",
            uploadText: "0 KB/S",
            blockedAds: blockedAdsCount
        )
        Task {
            await act.end(ActivityContent(state: finalState, staleDate: nil), dismissalPolicy: .immediate)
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
            blockedAds: blockedAdsCount
        )
        snap.save()
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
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
        customProxyEnabled = enable && hasValidCustomProxy
        pushRuntimeSettingsToTunnel()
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

        // Greeting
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

        // CONNECT targetHost:targetPort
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

        // HTTP/1.1 GET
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

    // MARK: - Origin Detection & Real TCP Ping

    func detectApproximateOrigin() {
        Task {
            guard let url = URL(string: "https://ipwho.is/") else { return }
            var req = URLRequest(url: url, timeoutInterval: 3.5)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            do {
                let (data, _) = try await URLSession.shared.data(for: req)
                if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let lat = json["latitude"] as? Double,
                   let lon = json["longitude"] as? Double {
                    let mapped = Self.bucketRegion(lat: lat, lon: lon)
                    await MainActor.run { self.originRegion = mapped }
                }
            } catch {}
        }
    }

    private static func bucketRegion(lat: Double, lon: Double) -> OriginRegion {
        if lat >= 43.8 && lat <= 46.8 && lon >= 31.5 && lon <= 37.5 { return .crimea }
        if lat >= 58.0 && lat <= 61.5 && lon >= 27.5 && lon <= 33.5 { return .spb }
        if lat >= 53.5 && lat <= 58.0 && lon >= 34.0 && lon <= 42.0 { return .moscow }
        if lat >= 49.5 && lat <= 60.5 && lon >= -8.5 && lon <= 2.5  { return .uk }
        if lat >= 45.0 && lat <= 55.5 && lon >= 3.0 && lon <= 18.0  { return .germany }
        return .moscow
    }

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
        autoPingTimer?.invalidate()
        autoPingTimer = Timer.scheduledTimer(withTimeInterval: 8.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isActivated, !self.speedPhase.isRunning, !self.isRefreshingPings else { return }
                self.measureRealPings(silent: true)
            }
        }
    }

    // MARK: - Honest Speed Test (Cloudflare + Hetzner US fallback)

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

    private func makeSpeedSession(delegate: URLSessionDelegate? = nil) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.urlCache = nil
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 12
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        ]
        return URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
    }

    private func runLiveSpeedTest() async {
        let collector = PingMetricsCollector()
        let pingSession = makeSpeedSession(delegate: collector)
        let session = makeSpeedSession()
        defer {
            pingSession.invalidateAndCancel()
            session.invalidateAndCancel()
        }

        // Phase 1: 1-RTT HTTP Ping
        if let pingURL = URL(string: "https://speed.cloudflare.com/__down?bytes=0") {
            var pingReq = URLRequest(url: pingURL)
            pingReq.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            pingReq.setValue("https://speed.cloudflare.com/", forHTTPHeaderField: "Referer")
            _ = try? await pingSession.data(for: pingReq)
            for _ in 0..<4 {
                guard !Task.isCancelled else { return }
                if let (_, resp) = try? await pingSession.data(for: pingReq),
                   let http = resp as? HTTPURLResponse, http.statusCode == 200,
                   let med = collector.medianMs() {
                    withAnimation(.easeOut(duration: 0.14)) {
                        self.speedPingMs = med
                    }
                }
                try? await Task.sleep(nanoseconds: 55_000_000)
            }
        }
        guard !Task.isCancelled else { return }

        // Phase 2: 3-stream Download (Cloudflare + Hetzner US fallback)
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

        for tick in 1...38 {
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
            if downSamples.count > 26 { downSamples.removeFirst() }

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

        // Phase 3: Upload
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
        let upDeadline = CFAbsoluteTimeGetCurrent() + 3.6

        for _ in 0..<7 {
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
        hapticNotification(.success)
        withAnimation(.spring(duration: 0.35, bounce: 0)) {
            if let u = finalUp { self.speedUpMbps = u }
            self.speedPhase = .done
            self.speedGaugeMbps = self.speedDownMbps ?? 0
        }
    }
}
