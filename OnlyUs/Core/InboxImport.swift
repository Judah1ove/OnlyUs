import Foundation
import CryptoKit
import Security

/// Picks up what was shared to Only Us from other apps (the Share extension), decrypts it into
/// a private temporary folder just long enough for the normal importer to encrypt it into the
/// vault, then removes both the inbox copy and the temporary file.
@MainActor
final class InboxImport: ObservableObject {
    struct Prepared { let inbox: URL; let temp: URL; let meta: ShareInbox.Meta }

    @Published private(set) var preparing = false
    @Published var unreadable = 0
    private var declined = Set<String>()
    private static let service = "com.onlyus.inbox"
    private static let account = "x25519"

    /// The private key never leaves this app's Keychain. A new one is made only when none exists.
    static func privateKey() -> Curve25519.KeyAgreement.PrivateKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        if status == errSecSuccess, let data = out as? Data {
            return try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: data)
        }
        guard status == errSecItemNotFound else { return nil }
        let key = Curve25519.KeyAgreement.PrivateKey()
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: key.rawRepresentation,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess ? key : nil
    }

    /// Lets the Share extension encrypt to this app. The public key isn't secret.
    func publishPublicKey() {
        guard let url = ShareInbox.publicKeyURL, let key = Self.privateKey() else { return }
        let raw = key.publicKey.rawRepresentation
        if (try? Data(contentsOf: url)) != raw { try? raw.write(to: url, options: .atomic) }
    }

    var pendingCount: Int { ShareInbox.pendingFiles().filter { !declined.contains($0.lastPathComponent) }.count }

    /// Decrypts every pending inbox file. Files that can't be opened are set aside (renamed
    /// .unreadable), never deleted.
    func prepare() async -> [Prepared] {
        guard !preparing, let key = Self.privateKey() else { return [] }
        let files = ShareInbox.pendingFiles().filter { !declined.contains($0.lastPathComponent) }.prefix(ShareInbox.maxItems)
        guard !files.isEmpty else { return [] }
        preparing = true
        defer { preparing = false }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("inbox-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let list = Array(files)
        let result = await Task.detached(priority: .userInitiated) { () -> ([Prepared], Int) in
            var ok: [Prepared] = []
            var bad = 0
            for (i, f) in list.enumerated() {
                let sub = dir.appendingPathComponent("\(i)", isDirectory: true)
                try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
                do {
                    let (url, meta) = try ShareInbox.open(f, privateKey: key, destinationDir: sub)
                    ok.append(Prepared(inbox: f, temp: url, meta: meta))
                } catch {
                    bad += 1
                    try? FileManager.default.moveItem(at: f, to: f.deletingPathExtension().appendingPathExtension("unreadable"))
                }
            }
            return (ok, bad)
        }.value
        unreadable += result.1
        return result.0
    }

    /// Imported: remove the inbox copies and the temporary files.
    func finish(_ items: [Prepared]) {
        for i in items {
            try? FileManager.default.removeItem(at: i.inbox)
            try? FileManager.default.removeItem(at: i.temp.deletingLastPathComponent())
        }
    }

    /// Not now: remove the temporary files, keep the encrypted inbox copies for later.
    func postpone(_ items: [Prepared]) {
        for i in items {
            declined.insert(i.inbox.lastPathComponent)
            try? FileManager.default.removeItem(at: i.temp.deletingLastPathComponent())
        }
    }

    func clearDeclined() { declined.removeAll() }
}
