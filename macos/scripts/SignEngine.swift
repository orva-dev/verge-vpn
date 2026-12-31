import Foundation
import CryptoKit
import Darwin

// Build with EngineUpdates.swift. Sign the standalone transport only, never an app or profile.
@main
struct SignEngine {
    static func main() throws {
        umask(0o077)
        let args = CommandLine.arguments
        guard args.count == 4, let revision = Int(args[1]), revision > 0 else {
            fatalError("Usage: sign-engine REVISION PATH_TO_KESTREL_PROXY OUTPUT_DIRECTORY")
        }
        let fm = FileManager.default
        let keys = URL.applicationSupportDirectory.appending(path: "VergeRelease")
        let keyPath = keys.appending(path: "signing.key")
        let out = URL(fileURLWithPath: args[3], isDirectory: true)
        let binary = URL(fileURLWithPath: args[2])
        guard binary.lastPathComponent == "kestrel-proxy", fm.isExecutableFile(atPath: binary.path)
        else { fatalError("Expected a Kestrel executable") }
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let key: Curve25519.Signing.PrivateKey
        if fm.fileExists(atPath: keys.path) {
            key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: keyPath))
        } else {
            try fm.createDirectory(at: keys, withIntermediateDirectories: false)
            key = Curve25519.Signing.PrivateKey()
            try key.rawRepresentation.write(to: keyPath, options: .withoutOverwriting)
        }
        let release = EngineRelease(platform: EngineRelease.target, revision: revision,
                                    executable: try Data(contentsOf: binary))
        let signed = try release.signed(by: key)
        guard EngineRelease.verified(signed, key: key.publicKey)?.executable == release.executable
        else { fatalError("Invalid package") }
        try signed.write(to: out.appending(path: EngineRelease.target + ".signed"), options: .atomic)
        try key.publicKey.rawRepresentation.write(to: out.appending(path: "public.bin"), options: .atomic)
    }
}
