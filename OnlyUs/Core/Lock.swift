import SwiftUI
import CommonCrypto
import LocalAuthentication

/// PIN hashing with PBKDF2-HMAC-SHA256 (system CommonCrypto). The PIN itself is never stored.
enum PinHasher {
    static let iterations: UInt32 = 210_000

    static func newSalt() -> Data {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes)
    }

    static func hash(_ pin: String, salt: Data) -> Data {
        var out = [UInt8](repeating: 0, count: 32)
        let saltBytes = [UInt8](salt)
        let status = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                                          pin, pin.utf8.count,
                                          saltBytes, saltBytes.count,
                                          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), iterations,
                                          &out, out.count)
        return status == Int32(kCCSuccess) ? Data(out) : Data()
    }

    static func verify(_ pin: String, hashB64: String, saltB64: String) -> Bool {
        guard let expected = Data(base64Encoded: hashB64), let salt = Data(base64Encoded: saltB64) else { return false }
        let actual = hash(pin, salt: salt)
        guard actual.count == expected.count, !actual.isEmpty else { return false }
        var diff: UInt8 = 0
        for (a, b) in zip(actual, expected) { diff |= a ^ b }
        return diff == 0
    }

    static func isValid(_ pin: String) -> Bool { (4...12).contains(pin.count) && pin.allSatisfy(\.isNumber) }
}

enum Biometrics {
    static var available: Bool {
        var err: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err)
    }

    static var name: String {
        let ctx = LAContext()
        var err: NSError?
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err)
        switch ctx.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        default: return "Biometrics"
        }
    }

    static func authenticate(reason: String) async -> Bool {
        let ctx = LAContext()
        ctx.localizedFallbackTitle = "Use PIN"
        return (try? await ctx.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)) ?? false
    }
}

@MainActor
final class LockModel: ObservableObject {
    @Published var locked = false
    @Published private(set) var configured = false
    @Published var failedAttempts = 0
    @Published var lockedUntil: Date?
    private weak var store: LibraryStore?
    private var backgroundedAt: Date?
    private var authenticating = false

    var enabled: Bool {
        guard let s = store?.settings else { return false }
        return s.lockEnabled && !s.pinHash.isEmpty
    }

    func configure(store: LibraryStore) {
        guard !configured else { return }
        self.store = store
        configured = true
        if enabled {
            locked = true
            tryBiometrics()
        }
    }

    func didEnterBackground() {
        backgroundedAt = Date()
        if enabled && (store?.settings.lockTimeoutSec ?? 0) == 0 { locked = true }
    }

    func didBecomeActive() {
        guard enabled else { backgroundedAt = nil; return }
        if let t = backgroundedAt, Date().timeIntervalSince(t) >= Double(store?.settings.lockTimeoutSec ?? 0) {
            locked = true
        }
        backgroundedAt = nil
        if locked { tryBiometrics() }
    }

    func submit(_ pin: String) -> Bool {
        guard let s = store?.settings else { return false }
        if let until = lockedUntil, until > Date() { return false }
        if PinHasher.verify(pin, hashB64: s.pinHash, saltB64: s.pinSalt) {
            failedAttempts = 0
            lockedUntil = nil
            withAnimation(.easeOut(duration: 0.2)) { locked = false }
            return true
        }
        failedAttempts += 1
        if failedAttempts >= 5 {
            // Growing pause after repeated wrong PINs. Nothing is ever erased.
            lockedUntil = Date().addingTimeInterval(Double(min(300, 30 * (failedAttempts - 4))))
        }
        return false
    }

    func tryBiometrics() {
        guard let s = store?.settings, s.biometricsEnabled, Biometrics.available, !authenticating else { return }
        authenticating = true
        Task {
            // Give the app a moment to become active before the system prompt appears.
            try? await Task.sleep(nanoseconds: 350_000_000)
            let ok = await Biometrics.authenticate(reason: "Unlock Only Us")
            authenticating = false
            if ok {
                failedAttempts = 0
                withAnimation(.easeOut(duration: 0.2)) { locked = false }
            }
        }
    }
}

struct PinPad: View {
    @Binding var pin: String
    var maxLength = 12
    var onBiometrics: (() -> Void)?
    var biometricsIcon = "faceid"

    var body: some View {
        let rows = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"]]
        VStack(spacing: 16) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 26) { ForEach(row, id: \.self) { key($0) } }
            }
            HStack(spacing: 26) {
                if let onBiometrics {
                    Button(action: onBiometrics) {
                        Image(systemName: biometricsIcon).font(.system(size: UIScale.s(26))).foregroundStyle(.white).frame(width: 76, height: 76)
                    }
                    .buttonStyle(.plain)
                } else {
                    Color.clear.frame(width: 76, height: 76)
                }
                key("0")
                Button {
                    if !pin.isEmpty { pin.removeLast() }
                } label: {
                    Image(systemName: "delete.left").font(.system(size: UIScale.s(22))).foregroundStyle(.white).frame(width: 76, height: 76)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func key(_ d: String) -> some View {
        Button {
            if pin.count < maxLength { pin.append(d) }
        } label: {
            Text(d).font(.system(size: UIScale.s(30), weight: .medium)).foregroundStyle(.white)
                .frame(width: 76, height: 76)
                .background(Circle().fill(.ultraThinMaterial).overlay(Circle().strokeBorder(.white.opacity(0.12), lineWidth: 0.75)))
        }
        .buttonStyle(.plain)
    }
}

struct LockView: View {
    @ObservedObject var model: LockModel
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.accent) private var accent
    @State private var pin = ""
    @State private var shake = false
    @State private var now = Date()

    var body: some View {
        let s = store.settings
        ZStack {
            Color.black.ignoresSafeArea()
            RadialGradient(colors: [accent.opacity(0.25), .clear], center: .top, startRadius: 10, endRadius: 420).ignoresSafeArea()
            VStack(spacing: 22) {
                Spacer()
                OUMonogram(height: 40)
                Text("Enter your PIN").font(.title3.weight(.bold)).foregroundStyle(.white)
                HStack(spacing: 12) {
                    ForEach(0..<max(4, pin.count), id: \.self) { i in
                        Circle().fill(i < pin.count ? Color.white : Color.white.opacity(0.18)).frame(width: 13, height: 13)
                    }
                }
                .offset(x: shake ? 10 : 0)
                .animation(shake ? .default.repeatCount(3, autoreverses: true).speed(4) : .default, value: shake)
                if let until = model.lockedUntil, until > now {
                    Text("Too many attempts. Try again in \(Int(until.timeIntervalSince(now)) + 1)s")
                        .font(.footnote).foregroundStyle(Theme.danger)
                } else if model.failedAttempts > 0 {
                    Text("Wrong PIN").font(.footnote).foregroundStyle(Theme.danger)
                } else {
                    Text(" ").font(.footnote)
                }
                Spacer()
                PinPad(pin: $pin,
                       onBiometrics: s.biometricsEnabled && Biometrics.available ? { model.tryBiometrics() } : nil,
                       biometricsIcon: Biometrics.name == "Touch ID" ? "touchid" : "faceid")
                Button {
                    check()
                } label: {
                    Text("Unlock").font(.headline).foregroundStyle(.white)
                        .frame(width: 200, height: 48)
                        .background(pin.count >= 4 ? accent : Color.white.opacity(0.1), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(pin.count < 4)
                .padding(.bottom, 24)
            }
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now = $0 }
    }

    private func check() {
        if !model.submit(pin) {
            shake = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { shake = false }
        }
        pin = ""
    }
}

/// Create, change or turn off the PIN.
struct PinSheet: View {
    enum Mode { case create, change, disable }
    let mode: Mode
    var onDone: (Bool) -> Void
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var newPin = ""
    @State private var confirm = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if mode != .create {
                    Section("Current PIN") {
                        SecureField("Current PIN", text: $current).keyboardType(.numberPad).textContentType(.oneTimeCode)
                    }
                    .listRowBackground(Color.white.opacity(0.06))
                }
                if mode != .disable {
                    Section {
                        SecureField("New PIN (4–12 digits)", text: $newPin).keyboardType(.numberPad).textContentType(.oneTimeCode)
                        SecureField("Confirm new PIN", text: $confirm).keyboardType(.numberPad).textContentType(.oneTimeCode)
                    } header: {
                        Text("New PIN")
                    } footer: {
                        Text("There's no way to recover a forgotten PIN and no online reset. Choose one you'll remember.")
                    }
                    .listRowBackground(Color.white.opacity(0.06))
                }
                if let error {
                    Text(error).foregroundStyle(Theme.danger).listRowBackground(Color.clear)
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(mode == .create ? "Set PIN" : mode == .change ? "Change PIN" : "Turn off App Lock")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { onDone(false); dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(mode == .disable ? "Turn off" : "Save") { submit() }.fontWeight(.bold) }
            }
        }
        .glassSheetBackground()
        .interactiveDismissDisabled()
    }

    private func submit() {
        let s = store.settings
        if mode != .create && !PinHasher.verify(current, hashB64: s.pinHash, saltB64: s.pinSalt) {
            error = "The current PIN is wrong."
            return
        }
        if mode == .disable {
            store.updateSettings { $0.lockEnabled = false; $0.pinHash = ""; $0.pinSalt = ""; $0.biometricsEnabled = false }
            onDone(true)
            dismiss()
            return
        }
        guard PinHasher.isValid(newPin) else { error = "Use 4 to 12 digits."; return }
        guard newPin == confirm else { error = "The PINs don't match."; return }
        let salt = PinHasher.newSalt()
        let hash = PinHasher.hash(newPin, salt: salt)
        guard !hash.isEmpty else { error = "Couldn't set the PIN. Try again."; return }
        store.updateSettings {
            $0.pinSalt = salt.base64EncodedString()
            $0.pinHash = hash.base64EncodedString()
            $0.lockEnabled = true
        }
        store.notify(mode == .create ? "App Lock is on" : "PIN changed")
        onDone(true)
        dismiss()
    }
}
