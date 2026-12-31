import Foundation
import CryptoKit
import Network

// A single signed package binds the revision, command line ABI, platform and executable.
// Neither the update host nor the public key comes from an imported VPN profile.
struct EngineRelease: Codable {
    #if arch(arm64)
    static let target = "macos-arm64-v1"
    #else
    static let target = "macos-x86_64-v1"
    #endif
    static let maxBytes = 4 * 1024 * 1024
    let platform: String
    let revision: Int
    let executable: Data

    func signed(by key: Curve25519.Signing.PrivateKey) throws -> Data {
        let payload = try JSONEncoder().encode(self)
        return try key.signature(for: payload) + payload
    }

    static func verified(_ package: Data, key: Curve25519.Signing.PublicKey) -> EngineRelease? {
        guard package.count > 64, package.count <= maxBytes else { return nil }
        let payload = package.dropFirst(64)
        guard key.isValidSignature(package.prefix(64), for: payload),
              let release = try? JSONDecoder().decode(Self.self, from: payload),
              release.platform == target, release.revision > 0,
              !release.executable.isEmpty else { return nil }
        return release
    }
}

struct EngineUpdates: Sendable {
    let url: URL
    let key: Curve25519.Signing.PublicKey
    let folder: URL
    let bundled: Int
    private var cache: URL { folder.appendingPathComponent("release.signed") }
    private var rejected: URL { folder.appendingPathComponent("rejected") }

    static func configured() -> Self? {
        let bundle = Bundle.main
        guard let metadata = bundle.url(forResource: "EngineUpdates", withExtension: "plist"),
              let config = NSDictionary(contentsOf: metadata),
              let host = config["Host"] as? String, IPv4Address(host) != nil,
              let url = URL(string: "https://\(host)/verge-engine/\(EngineRelease.target).signed"),
              let raw = config["PublicKey"] as? Data,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              let revision = config["Revision"] as? Int else { return nil }
        return Self(url: url, key: key,
                    folder: URL.applicationSupportDirectory.appending(path: "Verge/Engine"),
                    bundled: revision)
    }

    private func cached() -> EngineRelease? {
        guard let data = try? Data(contentsOf: cache) else { return nil }
        return EngineRelease.verified(data, key: key)
    }

    private var minimum: Int {
        let previous = (try? String(contentsOf: rejected, encoding: .utf8)).flatMap(Int.init) ?? 0
        return max(bundled, previous)
    }

    func refresh() async throws {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.httpShouldHandleCookies = false
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (stream, response) = try await session.bytes(for: request)
        guard response.url == url, (response as? HTTPURLResponse)?.statusCode == 200,
              response.expectedContentLength <= EngineRelease.maxBytes else { return }
        var data = Data()
        for try await byte in stream {
            guard data.count < EngineRelease.maxBytes else { return }
            data.append(byte)
        }
        guard let release = EngineRelease.verified(data, key: key),
              release.revision > max(minimum, cached()?.revision ?? 0) else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try data.write(to: cache, options: .atomic)
    }

    // Only execute bytes from a freshly verified package. Do not replace the signed app bundle.
    func candidate() -> (url: URL, revision: Int)? {
        guard let release = cached(), release.revision > minimum else { return nil }
        let binary = folder.appendingPathComponent("kestrel-proxy")
        do {
            try release.executable.write(to: binary, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
            return (binary, release.revision)
        } catch { return nil }
    }

    func reject(_ revision: Int) {
        try? String(revision).write(to: rejected, atomically: true, encoding: .utf8)
    }
}
