import Foundation
import CryptoKit

@main
struct TestEngineUpdates {
    static func main() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appending(path: UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let key = Curve25519.Signing.PrivateKey()
        let url = URL(string: "https://example.invalid/test")!
        let updates = EngineUpdates(url: url, key: key.publicKey, folder: dir, bundled: 210)
        let cache = dir.appending(path: "release.signed")
        func package(_ revision: Int, _ target: String = EngineRelease.target) throws -> Data {
            try EngineRelease(platform: target, revision: revision, executable: Data([1,2,3])).signed(by: key)
        }
        for invalid in [try package(209), try package(210), try package(211, "other"), Data([1])] {
            try invalid.write(to: cache)
            precondition(updates.candidate() == nil)
        }
        var corrupt = try package(211)
        corrupt[70] ^= 1
        try corrupt.write(to: cache)
        precondition(updates.candidate() == nil)
        let valid = try package(211)
        precondition(EngineRelease.verified(valid, key: Curve25519.Signing.PrivateKey().publicKey) == nil)
        try valid.write(to: cache)
        let candidate = updates.candidate()!
        precondition(candidate.revision == 211 && fm.isExecutableFile(atPath: candidate.url.path))
        updates.reject(211)
        precondition(updates.candidate() == nil)
        try package(212).write(to: cache)
        precondition(updates.candidate()?.revision == 212)
        print("PASS signature, platform, revision, tamper, fallback, recovery")

        if CommandLine.arguments.count == 4 {
            let server = URL(string: CommandLine.arguments[1])!
            let raw = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
            let remote = EngineUpdates(url: server, key: try .init(rawRepresentation: raw),
                                       folder: dir.appending(path: "remote"), bundled: 0)
            try await remote.refresh()
            guard let update = remote.candidate() else { fatalError("No verified release") }
            let expected = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[3]))
            let actual = try Data(contentsOf: update.url)
            precondition(actual == expected)
            print("PASS HTTPS, signed transport revision", update.revision)
        }
    }
}
