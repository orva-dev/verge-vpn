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

        public init(
            isConnected: Bool,
            connectedSince: Date,
            pingMs: Int,
            customProxyLabel: String?,
            downloadText: String,
            uploadText: String,
            blockedAds: UInt64
        ) {
            self.isConnected = isConnected
            self.connectedSince = connectedSince
            self.pingMs = pingMs
            self.customProxyLabel = customProxyLabel
            self.downloadText = downloadText
            self.uploadText = uploadText
            self.blockedAds = blockedAds
        }
    }

    public var serverCountry: String
    public var serverCity: String
    public var themeRaw: String

    public init(serverCountry: String, serverCity: String, themeRaw: String) {
        self.serverCountry = serverCountry
        self.serverCity = serverCity
        self.themeRaw = themeRaw
    }
}
#endif
