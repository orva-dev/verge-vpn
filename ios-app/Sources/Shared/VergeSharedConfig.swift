import Foundation

public enum VergeSharedConstants {
    public static let defaultAppGroup = "group.io.verge.kestrel"
    public static let defaultMainBundleID = "io.verge.kestrel"
    public static let packetTunnelExtensionSuffix = ".packet-tunnel"
    public static let defaultSocksPort = 10808
    public static let defaultHttpPort = 10809
    public static let defaultMTU = 1420
    public static let defaultServerHost = "YOUR_SERVER_IP"
    public static let defaultServerPort = 443
    public static let defaultSNI = "dl.google.com"

    /// Resolves an accessible App Group UserDefaults (works cleanly even if a sideloaded certificate rewrites or omits App Groups).
    public static func sharedDefaults() -> UserDefaults {
        let bundleID = Bundle.main.bundleIdentifier ?? defaultMainBundleID
        let rootID: String = {
            if bundleID.hasSuffix(".packet-tunnel") {
                return String(bundleID.dropLast(".packet-tunnel".count))
            }
            if bundleID.hasSuffix(".widgets") {
                return String(bundleID.dropLast(".widgets".count))
            }
            return bundleID
        }()
        let candidates = ["group.\(rootID)", defaultAppGroup]
        for group in candidates {
            if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil,
               let ud = UserDefaults(suiteName: group) {
                return ud
            }
        }
        return .standard
    }

    public static func sharedContainerURL() -> URL? {
        let bundleID = Bundle.main.bundleIdentifier ?? defaultMainBundleID
        let rootID: String = {
            if bundleID.hasSuffix(".packet-tunnel") {
                return String(bundleID.dropLast(".packet-tunnel".count))
            }
            if bundleID.hasSuffix(".widgets") {
                return String(bundleID.dropLast(".widgets".count))
            }
            return bundleID
        }()
        for group in ["group.\(rootID)", defaultAppGroup] {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) {
                return url
            }
        }
        return nil
    }
}

public struct VergeTunnelConfig: Codable, Equatable, Sendable {
    public var serverHost: String
    public var serverPort: Int
    public var sni: String
    public var psk: String
    public var srvPub: String
    public var cliPriv: String
    public var splitRu: Bool
    public var adBlock: Bool
    public var cleanDns: Bool
    public var customProxyEnabled: Bool
    public var customProxyMode: String // "off" | "all" | "ai"
    public var customProxyHost: String
    public var customProxyPort: Int
    public var customProxyUser: String
    public var customProxyPass: String
    public var socksPort: Int
    public var httpPort: Int
    public var mtu: Int
    public var networkMode: String // "auto" | "wifi" | "mobile"
    public var mobileWhitelistSni: String

    public init(
        serverHost: String = VergeSharedConstants.defaultServerHost,
        serverPort: Int = VergeSharedConstants.defaultServerPort,
        sni: String = VergeSharedConstants.defaultSNI,
        psk: String,
        srvPub: String,
        cliPriv: String,
        splitRu: Bool = true,
        adBlock: Bool = true,
        cleanDns: Bool = true,
        customProxyEnabled: Bool = false,
        customProxyMode: String = "ai",
        customProxyHost: String = "",
        customProxyPort: Int = 0,
        customProxyUser: String = "",
        customProxyPass: String = "",
        socksPort: Int = VergeSharedConstants.defaultSocksPort,
        httpPort: Int = VergeSharedConstants.defaultHttpPort,
        mtu: Int = VergeSharedConstants.defaultMTU,
        networkMode: String = "auto",
        mobileWhitelistSni: String = "max.ru"
    ) {
        self.serverHost = serverHost
        self.serverPort = serverPort
        self.sni = sni
        self.psk = psk
        self.srvPub = srvPub
        self.cliPriv = cliPriv
        self.splitRu = splitRu
        self.adBlock = adBlock
        self.cleanDns = cleanDns
        self.customProxyEnabled = customProxyEnabled
        self.customProxyMode = customProxyMode
        self.customProxyHost = customProxyHost
        self.customProxyPort = customProxyPort
        self.customProxyUser = customProxyUser
        self.customProxyPass = customProxyPass
        self.socksPort = socksPort
        self.httpPort = httpPort
        self.mtu = mtu
        self.networkMode = networkMode
        self.mobileWhitelistSni = mobileWhitelistSni
    }

    /// Serializes into NETunnelProviderProtocol.providerConfiguration dictionary (requires ZERO App Groups!).
    public func toProviderConfiguration() -> [String: Any] {
        var dict: [String: Any] = [
            "serverHost": serverHost,
            "serverPort": serverPort,
            "sni": sni,
            "psk": psk,
            "srvPub": srvPub,
            "cliPriv": cliPriv,
            "splitRu": splitRu,
            "adBlock": adBlock,
            "cleanDns": cleanDns,
            "customProxyEnabled": customProxyEnabled,
            "customProxyMode": customProxyMode,
            "customProxyHost": customProxyHost,
            "customProxyPort": customProxyPort,
            "customProxyUser": customProxyUser,
            "customProxyPass": customProxyPass,
            "socksPort": socksPort,
            "httpPort": httpPort,
            "mtu": mtu,
            "networkMode": networkMode,
            "mobileWhitelistSni": mobileWhitelistSni
        ]
        if let json = try? JSONEncoder().encode(self) {
            dict["configJSON"] = json
        }
        return dict
    }

    public static func fromProviderConfiguration(_ dict: [String: Any]?) -> VergeTunnelConfig? {
        guard let dict else { return nil }
        if let data = dict["configJSON"] as? Data,
           let decoded = try? JSONDecoder().decode(VergeTunnelConfig.self, from: data) {
            return decoded
        }
        guard let psk = dict["psk"] as? String,
              let srvPub = dict["srvPub"] as? String,
              let cliPriv = dict["cliPriv"] as? String else {
            return nil
        }
        return VergeTunnelConfig(
            serverHost: (dict["serverHost"] as? String) ?? VergeSharedConstants.defaultServerHost,
            serverPort: (dict["serverPort"] as? Int) ?? VergeSharedConstants.defaultServerPort,
            sni: (dict["sni"] as? String) ?? VergeSharedConstants.defaultSNI,
            psk: psk,
            srvPub: srvPub,
            cliPriv: cliPriv,
            splitRu: (dict["splitRu"] as? Bool) ?? true,
            adBlock: (dict["adBlock"] as? Bool) ?? true,
            cleanDns: (dict["cleanDns"] as? Bool) ?? true,
            customProxyEnabled: (dict["customProxyEnabled"] as? Bool) ?? false,
            customProxyMode: (dict["customProxyMode"] as? String) ?? "ai",
            customProxyHost: (dict["customProxyHost"] as? String) ?? "",
            customProxyPort: (dict["customProxyPort"] as? Int) ?? 0,
            customProxyUser: (dict["customProxyUser"] as? String) ?? "",
            customProxyPass: (dict["customProxyPass"] as? String) ?? "",
            socksPort: (dict["socksPort"] as? Int) ?? VergeSharedConstants.defaultSocksPort,
            httpPort: (dict["httpPort"] as? Int) ?? VergeSharedConstants.defaultHttpPort,
            mtu: (dict["mtu"] as? Int) ?? VergeSharedConstants.defaultMTU,
            networkMode: (dict["networkMode"] as? String) ?? "auto",
            mobileWhitelistSni: (dict["mobileWhitelistSni"] as? String) ?? "max.ru"
        )
    }
}

public struct TunnelIPCRequest: Codable, Sendable {
    public enum Action: String, Codable, Sendable {
        case getStats
        case updateRuntime
        case resetPool
    }

    public var action: Action
    public var splitRu: Bool?
    public var adBlock: Bool?
    public var customProxyEnabled: Bool?
    public var customProxyMode: String?
    public var customProxyHost: String?
    public var customProxyPort: Int?
    public var customProxyUser: String?
    public var customProxyPass: String?
    public var networkMode: String?
    public var mobileWhitelistSni: String?

    public init(
        action: Action,
        splitRu: Bool? = nil,
        adBlock: Bool? = nil,
        customProxyEnabled: Bool? = nil,
        customProxyMode: String? = nil,
        customProxyHost: String? = nil,
        customProxyPort: Int? = nil,
        customProxyUser: String? = nil,
        customProxyPass: String? = nil,
        networkMode: String? = nil,
        mobileWhitelistSni: String? = nil
    ) {
        self.action = action
        self.splitRu = splitRu
        self.adBlock = adBlock
        self.customProxyEnabled = customProxyEnabled
        self.customProxyMode = customProxyMode
        self.customProxyHost = customProxyHost
        self.customProxyPort = customProxyPort
        self.customProxyUser = customProxyUser
        self.customProxyPass = customProxyPass
        self.networkMode = networkMode
        self.mobileWhitelistSni = mobileWhitelistSni
    }
}

public struct TunnelIPCStatsResponse: Codable, Sendable {
    public var txBytes: UInt64
    public var rxBytes: UInt64
    public var vpnConns: UInt64
    public var directConns: UInt64
    public var blockedAds: UInt64
    public var activeConns: Int32
    public var connectedSince: Double
    public var bindInterface: String
    public var memoryFootprintBytes: UInt64
    public var mobileBypassActive: Bool
    public var activeSni: String
    public var detectedNetwork: String // "wifi" | "cellular" | "other"

    public init(
        txBytes: UInt64 = 0,
        rxBytes: UInt64 = 0,
        vpnConns: UInt64 = 0,
        directConns: UInt64 = 0,
        blockedAds: UInt64 = 0,
        activeConns: Int32 = 0,
        connectedSince: Double = 0,
        bindInterface: String = "",
        memoryFootprintBytes: UInt64 = 0,
        mobileBypassActive: Bool = false,
        activeSni: String = "",
        detectedNetwork: String = "wifi"
    ) {
        self.txBytes = txBytes
        self.rxBytes = rxBytes
        self.vpnConns = vpnConns
        self.directConns = directConns
        self.blockedAds = blockedAds
        self.activeConns = activeConns
        self.connectedSince = connectedSince
        self.bindInterface = bindInterface
        self.memoryFootprintBytes = memoryFootprintBytes
        self.mobileBypassActive = mobileBypassActive
        self.activeSni = activeSni
        self.detectedNetwork = detectedNetwork
    }
}

/// Snapshot persisted to App Group (when available) so Widgets & Control Center stay in sync.
public struct VergeWidgetSnapshot: Codable, Equatable, Sendable {
    public var isConnected: Bool
    public var serverCountry: String
    public var serverCity: String
    public var pingMs: Int
    public var themeRaw: String
    public var langRaw: String
    public var connectedSince: Double
    public var customProxyActive: Bool
    public var blockedAds: UInt64

    public static let storageKey = "verge_widget_snapshot_v1"

    public static func load() -> VergeWidgetSnapshot {
        let ud = VergeSharedConstants.sharedDefaults()
        if let data = ud.data(forKey: storageKey),
           let snap = try? JSONDecoder().decode(VergeWidgetSnapshot.self, from: data) {
            return snap
        }
        return VergeWidgetSnapshot(
            isConnected: false,
            serverCountry: "США",
            serverCity: "Нью-Йорк",
            pingMs: 144,
            themeRaw: "emerald",
            langRaw: "RU",
            connectedSince: 0,
            customProxyActive: false,
            blockedAds: 0
        )
    }

    public func save() {
        let ud = VergeSharedConstants.sharedDefaults()
        if let data = try? JSONEncoder().encode(self) {
            ud.set(data, forKey: Self.storageKey)
        }
    }
}

public enum CustomProxyParser {
    public static func parse(_ raw: String) -> (host: String, port: String, user: String, pass: String)? {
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
}
