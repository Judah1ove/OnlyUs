import Foundation
import CryptoKit
import Security

enum VaultError: LocalizedError {
    case keyMissing
    case keychain(OSStatus)
    case badFile
    case unreadable

    var errorDescription: String? {
        switch self {
        case .keyMissing:
            return "The encryption key for your existing library isn't available on this device. Nothing was changed or deleted."
        case .keychain(let status):
            return "The iPhone Keychain couldn't provide the library key (\(status)). Nothing was changed or deleted."
        case .badFile:
            return "An encrypted file is damaged or was not written by Only Us."
        case .unreadable:
            return "A file couldn't be decrypted."
        }
    }
}

/**
 All encryption in Only Us for iOS. Nothing here is custom cryptography: Apple CryptoKit
 AES-256-GCM, applied to fixed 1 MiB segments so video can be decrypted piece by piece
 while it plays (the same construction Google Tink uses for streaming AEAD).

 Media file layout ("OUV1"):
   header (24 bytes): magic "OUV1" | chunk size (UInt32 LE) | plaintext length (UInt64 LE) | nonce prefix (8 random bytes)
   then for each segment i: ciphertext | 16-byte tag
 Segment nonce = prefix || i (UInt32 BE). Every segment authenticates the header and the
 file id, so segments can't be swapped, reordered or truncated without detection.

 The 256-bit key lives in the Keychain, readable only on this device after first unlock,
 and never leaves it (no iCloud Keychain sync, no backup).
 */
final class Vault {
    static let chunkSize = 1 << 20
    static let headerSize = 24
    static let tagSize = 16
    private static let magic = Data("OUV1".utf8)
    private static let service = "com.onlyus.vault"
    private static let account = "vault-key-v1"

    let key: SymmetricKey
    let root: URL
    let mediaDir: URL
    let thumbDir: URL
    let coverDir: URL
    let profileDir: URL
    var libraryURL: URL { root.appendingPathComponent("library.ouj") }
    var libraryBackupURL: URL { root.appendingPathComponent("library.bak") }

    init() throws {
        let fm = FileManager.default
        let support = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        var vaultRoot = support.appendingPathComponent("Vault", isDirectory: true)
        root = vaultRoot
        mediaDir = vaultRoot.appendingPathComponent("media", isDirectory: true)
        thumbDir = vaultRoot.appendingPathComponent("thumbs", isDirectory: true)
        coverDir = vaultRoot.appendingPathComponent("covers", isDirectory: true)
        profileDir = vaultRoot.appendingPathComponent("profile", isDirectory: true)
        for dir in [vaultRoot, mediaDir, thumbDir, coverDir, profileDir] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [
                .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
            ])
        }
        // Never back up the vault to iCloud or a computer.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? vaultRoot.setResourceValues(values)

        let libraryExists = fm.fileExists(atPath: vaultRoot.appendingPathComponent("library.ouj").path)
        // If a library exists but its key is gone, refuse rather than create a new key.
        key = try Vault.loadKey(createIfMissing: !libraryExists)
    }

    // MARK: Keychain

    private static func loadKey(createIfMissing: Bool) throws -> SymmetricKey {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data, data.count == 32 {
            return SymmetricKey(data: data)
        }
        if status != errSecItemNotFound && status != errSecSuccess {
            throw VaultError.keychain(status)
        }
        guard createIfMissing else { throw VaultError.keyMissing }
        let newKey = SymmetricKey(size: .bits256)
        let data = newKey.withUnsafeBytes { Data($0) }
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw VaultError.keychain(addStatus) }
        return newKey
    }

    // MARK: Paths

    func mediaURL(_ id: String) -> URL { mediaDir.appendingPathComponent("\(id).ouv") }
    func thumbURL(_ id: String) -> URL { thumbDir.appendingPathComponent("\(id).out") }
    func coverURL(_ postId: String) -> URL { coverDir.appendingPathComponent("\(postId).ouc") }
    func avatarURL() -> URL { profileDir.appendingPathComponent("avatar.oup") }
    func bannerURL() -> URL { profileDir.appendingPathComponent("banner.oup") }

    func deleteMedia(_ id: String) {
        try? FileManager.default.removeItem(at: mediaURL(id))
        try? FileManager.default.removeItem(at: thumbURL(id))
    }

    // MARK: Small blobs (thumbnails, covers, library, profile images)

    func seal(_ data: Data, aad: String) throws -> Data {
        let box = try AES.GCM.seal(data, using: key, authenticating: Data(aad.utf8))
        guard let combined = box.combined else { throw VaultError.badFile }
        return combined
    }

    func open(_ data: Data, aad: String) throws -> Data {
        let box = try AES.GCM.SealedBox(combined: data)
        return try AES.GCM.open(box, using: key, authenticating: Data(aad.utf8))
    }

    func writeBlob(_ data: Data, to url: URL, aad: String) throws {
        try Vault.atomicWrite(try seal(data, aad: aad), to: url)
    }

    func readBlob(_ url: URL, aad: String) throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try open(try Data(contentsOf: url), aad: aad)
    }

    static func atomicWrite(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    // MARK: Streaming media

    private func aad(header: Data, id: String) -> Data {
        var d = header
        d.append(Data(id.utf8))
        return d
    }

    private static func nonce(prefix: Data, index: UInt32) throws -> AES.GCM.Nonce {
        var bytes = prefix
        var be = index.bigEndian
        withUnsafeBytes(of: &be) { bytes.append(contentsOf: $0) }
        return try AES.GCM.Nonce(data: bytes)
    }

    /// Encrypts a file segment by segment into the vault. Writes to a temporary file and moves it
    /// into place, so an interrupted import never leaves a half-written file under the final name.
    @discardableResult
    func encryptFile(from source: URL, id: String, progress: ((Double) -> Void)? = nil) throws -> Int64 {
        let fm = FileManager.default
        let attrs = try fm.attributesOfItem(atPath: source.path)
        let length = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let dest = mediaURL(id)
        let tmp = dest.appendingPathExtension("part")
        try? fm.removeItem(at: tmp)
        fm.createFile(atPath: tmp.path, contents: nil, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])

        var header = Vault.magic
        var cs = UInt32(Vault.chunkSize).littleEndian
        withUnsafeBytes(of: &cs) { header.append(contentsOf: $0) }
        var len = UInt64(length).littleEndian
        withUnsafeBytes(of: &len) { header.append(contentsOf: $0) }
        var prefix = Data(count: 8)
        let rc = prefix.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 8, $0.baseAddress!) }
        guard rc == errSecSuccess else { throw VaultError.badFile }
        header.append(prefix)
        let ad = aad(header: header, id: id)

        do {
            let input = try FileHandle(forReadingFrom: source)
            defer { try? input.close() }
            let output = try FileHandle(forWritingTo: tmp)
            defer { try? output.close() }
            try output.write(contentsOf: header)
            var index: UInt32 = 0
            var done: Int64 = 0
            while true {
                let chunk = try autoreleasepool { try input.read(upToCount: Vault.chunkSize) } ?? Data()
                if chunk.isEmpty && done >= length { break }
                if chunk.isEmpty { throw VaultError.badFile }
                let box = try AES.GCM.seal(chunk, using: key, nonce: try Vault.nonce(prefix: prefix, index: index), authenticating: ad)
                try output.write(contentsOf: box.ciphertext)
                try output.write(contentsOf: box.tag)
                done += Int64(chunk.count)
                index += 1
                if length > 0 { progress?(Double(done) / Double(length)) }
                if done >= length { break }
            }
            try output.synchronize()
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        try fm.moveItem(at: tmp, to: dest)
        return length
    }

    func reader(for id: String) throws -> VaultReader {
        try VaultReader(url: mediaURL(id), id: id, key: key)
    }

    /// Whole-file decrypt into memory (photos). Never written to disk.
    func decryptAll(_ id: String) throws -> Data {
        let r = try reader(for: id)
        defer { r.close() }
        return try r.read(offset: 0, length: Int(r.plainLength))
    }
}

/// Random-access plaintext view over an encrypted media file. Thread-safe.
final class VaultReader {
    let plainLength: Int64
    private let handle: FileHandle
    private let key: SymmetricKey
    private let prefix: Data
    private let ad: Data
    private let chunkSize: Int
    private let lock = NSLock()
    private var cachedIndex: Int = -1
    private var cachedChunk = Data()

    init(url: URL, id: String, key: SymmetricKey) throws {
        handle = try FileHandle(forReadingFrom: url)
        self.key = key
        guard let header = try handle.read(upToCount: Vault.headerSize), header.count == Vault.headerSize,
              header.prefix(4) == Data("OUV1".utf8) else {
            try? handle.close()
            throw VaultError.badFile
        }
        let bytes = [UInt8](header)
        var cs: UInt32 = 0
        for i in 0..<4 { cs |= UInt32(bytes[4 + i]) << (8 * UInt32(i)) }
        var len: UInt64 = 0
        for i in 0..<8 { len |= UInt64(bytes[8 + i]) << (8 * UInt64(i)) }
        chunkSize = Int(cs)
        plainLength = Int64(len)
        prefix = Data(bytes[16..<24])
        var a = header
        a.append(Data(id.utf8))
        ad = a
    }

    func close() { try? handle.close() }

    private func chunk(_ index: Int) throws -> Data {
        if index == cachedIndex { return cachedChunk }
        let start = Int64(index) * Int64(chunkSize)
        let plainLen = Int(min(Int64(chunkSize), plainLength - start))
        guard plainLen > 0 else { return Data() }
        let offset = UInt64(Vault.headerSize) + UInt64(index) * UInt64(chunkSize + Vault.tagSize)
        try handle.seek(toOffset: offset)
        guard let stored = try handle.read(upToCount: plainLen + Vault.tagSize), stored.count == plainLen + Vault.tagSize else {
            throw VaultError.badFile
        }
        var nonceBytes = prefix
        var be = UInt32(index).bigEndian
        withUnsafeBytes(of: &be) { nonceBytes.append(contentsOf: $0) }
        let box = try AES.GCM.SealedBox(
            nonce: try AES.GCM.Nonce(data: nonceBytes),
            ciphertext: stored.prefix(plainLen),
            tag: stored.suffix(Vault.tagSize)
        )
        let plain = try AES.GCM.open(box, using: key, authenticating: ad)
        cachedIndex = index
        cachedChunk = plain
        return plain
    }

    /// Reads up to `length` plaintext bytes starting at `offset`.
    func read(offset: Int64, length: Int) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        guard offset < plainLength, length > 0 else { return Data() }
        let end = min(plainLength, offset + Int64(length))
        var out = Data(capacity: Int(end - offset))
        var pos = offset
        while pos < end {
            let index = Int(pos / Int64(chunkSize))
            let data = try chunk(index)
            let within = Int(pos - Int64(index) * Int64(chunkSize))
            let take = min(data.count - within, Int(end - pos))
            if take <= 0 { break }
            out.append(data.subdata(in: within..<(within + take)))
            pos += Int64(take)
        }
        return out
    }
}
