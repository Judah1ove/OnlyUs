import Foundation
import CryptoKit

/// Hand-off folder between the Share extension and the app.
///
/// The extension can't read the app's vault key, so it encrypts each shared file to the app's
/// *public* key (X25519 key agreement → HKDF-SHA256 → AES-256-GCM in 1 MiB chunks). Only the app,
/// holding the private key in its Keychain, can open the files. Nothing is left in the shared
/// folder in readable form.
enum ShareInbox {
    static let groupId = "group.com.onlyus.app"
    static let maxItems = 30
    private static let magic = Data("OUI1".utf8)
    private static let chunkSize = 1 << 20
    private static let info = Data("OnlyUs inbox v1".utf8)

    struct Meta: Codable {
        var name: String
        var type: String
        var isVideo: Bool
        var size: Int64
        var order: Int
    }

    enum InboxError: Error { case noContainer, noKey, badFile, truncated }

    static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupId)
    }

    static var inboxDir: URL? {
        guard let c = container else { return nil }
        let d = c.appendingPathComponent("Inbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static var publicKeyURL: URL? { container?.appendingPathComponent("inbox-key.pub") }

    static func pendingFiles() -> [URL] {
        guard let d = inboxDir else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "oui" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func deriveKey(_ secret: SharedSecret, salt: Data, eph: Data, recipient: Data) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: info + eph + recipient, outputByteCount: 32)
    }

    private static func le32(_ v: UInt32) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
    private static func le64(_ v: UInt64) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }

    private static func randomBytes(_ n: Int) -> Data {
        var d = Data(count: n)
        _ = d.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, n, $0.baseAddress!) }
        return d
    }

    // MARK: Extension side

    /// Encrypts `file` into the inbox. Written to a .part file first and renamed when complete,
    /// so the app never picks up half a file.
    @discardableResult
    static func seal(file: URL, meta: Meta, recipient: Curve25519.KeyAgreement.PublicKey,
                     progress: ((Double) -> Void)? = nil) throws -> URL {
        guard let dir = inboxDir else { throw InboxError.noContainer }
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let ephPub = ephemeral.publicKey.rawRepresentation
        let salt = randomBytes(32)
        let key = deriveKey(try ephemeral.sharedSecretFromKeyAgreement(with: recipient),
                            salt: salt, eph: ephPub, recipient: recipient.rawRepresentation)

        let stamp = String(format: "%013.0f", Date().timeIntervalSince1970 * 1000)
        let base = "\(stamp)-\(String(format: "%02d", meta.order))-\(UUID().uuidString)"
        let part = dir.appendingPathComponent(base + ".part")
        let final = dir.appendingPathComponent(base + ".oui")
        FileManager.default.createFile(atPath: part.path, contents: nil,
                                       attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        let out = try FileHandle(forWritingTo: part)
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        do {
            let metaSealed = try AES.GCM.seal(try JSONEncoder().encode(meta), using: key,
                                              authenticating: Data("meta".utf8)).combined!
            try out.write(contentsOf: magic + ephPub + salt + le32(UInt32(metaSealed.count)) + metaSealed)
            var index: UInt64 = 0
            var done: Int64 = 0
            while true {
                let chunk = try input.read(upToCount: chunkSize) ?? Data()
                if chunk.isEmpty { break }
                let sealed = try AES.GCM.seal(chunk, using: key, authenticating: le64(index)).combined!
                try out.write(contentsOf: le32(UInt32(sealed.count)) + sealed)
                index += 1
                done += Int64(chunk.count)
                if meta.size > 0 { progress?(Double(done) / Double(meta.size)) }
            }
            try out.synchronize()
            try out.close()
            try FileManager.default.moveItem(at: part, to: final)
            return final
        } catch {
            try? out.close()
            try? FileManager.default.removeItem(at: part)
            throw error
        }
    }

    // MARK: App side

    /// Decrypts an inbox file to `destinationDir` and returns the plain file and its metadata.
    static func open(_ file: URL, privateKey: Curve25519.KeyAgreement.PrivateKey, destinationDir: URL) throws -> (URL, Meta) {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        guard let head = try input.read(upToCount: 4 + 32 + 32 + 4), head.count == 72,
              head.prefix(4) == magic else { throw InboxError.badFile }
        let ephPub = head.subdata(in: 4..<36)
        let salt = head.subdata(in: 36..<68)
        let metaLen = Int(head.subdata(in: 68..<72).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian)
        let eph = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: ephPub)
        let key = deriveKey(try privateKey.sharedSecretFromKeyAgreement(with: eph),
                            salt: salt, eph: ephPub, recipient: privateKey.publicKey.rawRepresentation)
        guard let metaBlob = try input.read(upToCount: metaLen), metaBlob.count == metaLen else { throw InboxError.badFile }
        let meta = try JSONDecoder().decode(Meta.self, from: try AES.GCM.open(AES.GCM.SealedBox(combined: metaBlob),
                                                                                using: key, authenticating: Data("meta".utf8)))
        let safeName = meta.name.replacingOccurrences(of: "/", with: "_")
        let out = destinationDir.appendingPathComponent(safeName.isEmpty ? UUID().uuidString : safeName)
        FileManager.default.createFile(atPath: out.path, contents: nil,
                                       attributes: [.protectionKey: FileProtectionType.complete])
        let writer = try FileHandle(forWritingTo: out)
        defer { try? writer.close() }
        var index: UInt64 = 0
        var total: Int64 = 0
        while let lenData = try input.read(upToCount: 4), lenData.count == 4 {
            let len = Int(lenData.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian)
            guard len > 28, len <= chunkSize + 64, let sealed = try input.read(upToCount: len), sealed.count == len else {
                throw InboxError.badFile
            }
            let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: key, authenticating: le64(index))
            try writer.write(contentsOf: plain)
            total += Int64(plain.count)
            index += 1
        }
        guard total == meta.size else { throw InboxError.truncated }
        return (out, meta)
    }
}
