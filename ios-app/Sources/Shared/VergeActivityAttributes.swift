import Foundation
#if canImport(ActivityKit)
import ActivityKit

@available(iOS 17.0, *)
public struct VergeTunnelActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var isConnected: Bool
        public var connectedSince: Date
        public var pingMs: Int
        public var customProxyLabel: String?
        public var downloadText: String
        public var uploadText: String
        public var blockedAds: UInt64
        public var mobileBypassActive: Bool
        public var activeSni: String

        public init(
            isConnected: Bool,
            connectedSince: Date,
            pingMs: Int,
            customProxyLabel: String?,
            downloadText: String,
            uploadText: String,
            blockedAds: UInt64,
            mobileBypassActive: Bool = false,
            activeSni: String = ""
        ) {
            self.isConnected = isConnected
            self.connectedSince = connectedSince
            self.pingMs = pingMs
            self.customProxyLabel = customProxyLabel
            self.downloadText = downloadText
            self.uploadText = uploadText
            self.blockedAds = blockedAds
            self.mobileBypassActive = mobileBypassActive
            self.activeSni = activeSni
        }
    }

    public var serverCountry: String
    public var serverCity: String
    public var themeRaw: String
    public var langRaw: String

    public init(serverCountry: String, serverCity: String, themeRaw: String, langRaw: String = "RU") {
        self.serverCountry = serverCountry
        self.serverCity = serverCity
        self.themeRaw = themeRaw
        self.langRaw = langRaw
    }
}
#endif
