import UIKit
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers

/// "Only Us" in the share sheet: encrypts up to 30 photos/videos into the app's inbox.
/// The app imports them the next time it opens.
final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        let host = UIHostingController(rootView: ShareView(model: model, close: { [weak self] in self?.finish() }))
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }
        model.start(providers) { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { self?.finish() }
        }
    }

    private func finish() {
        model.cancelled = true
        extensionContext?.completeRequest(returningItems: nil)
    }
}

final class ShareModel: ObservableObject {
    @Published var total = 0
    @Published var done = 0
    @Published var failed = 0
    @Published var skipped = 0
    @Published var fraction: Double = 0
    @Published var message: String?
    @Published var finished = false
    var cancelled = false

    private let queue = DispatchQueue(label: "onlyus.share", qos: .userInitiated)

    func start(_ all: [NSItemProvider], onDone: @escaping () -> Void) {
        let media = all.filter { $0.hasItemConformingToTypeIdentifier(UTType.movie.identifier) || $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
        let providers = Array(media.prefix(ShareInbox.maxItems))
        skipped = media.count - providers.count
        total = providers.count
        guard ShareInbox.container != nil else {
            message = "Only Us can't reach its private storage. Reinstall with app extensions and app groups kept on in your sideloading tool."
            finished = true
            return
        }
        guard let keyURL = ShareInbox.publicKeyURL, let raw = try? Data(contentsOf: keyURL),
              let key = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: raw) else {
            message = "Open Only Us once, then try sharing again."
            finished = true
            return
        }
        guard !providers.isEmpty else {
            message = "Nothing to add. Share photos or videos."
            finished = true
            return
        }
        process(providers, index: 0, key: key, onDone: onDone)
    }

    private func process(_ providers: [NSItemProvider], index: Int, key: Curve25519.KeyAgreement.PublicKey, onDone: @escaping () -> Void) {
        guard index < providers.count, !cancelled else {
            DispatchQueue.main.async {
                self.finished = true
                if self.done > 0 { onDone() }
            }
            return
        }
        let p = providers[index]
        let isVideo = p.hasItemConformingToTypeIdentifier(UTType.movie.identifier)
        let typeId = isVideo ? UTType.movie.identifier : UTType.image.identifier
        p.loadFileRepresentation(forTypeIdentifier: typeId) { url, _ in
            // The file at `url` only exists inside this callback, so encrypt it right here.
            var ok = false
            if let url {
                let size = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value ?? 0
                let type = UTType(filenameExtension: url.pathExtension)?.identifier ?? typeId
                let meta = ShareInbox.Meta(name: url.lastPathComponent, type: type, isVideo: isVideo, size: size, order: index)
                ok = (try? ShareInbox.seal(file: url, meta: meta, recipient: key) { f in
                    DispatchQueue.main.async { self.fraction = (Double(index) + f) / Double(max(providers.count, 1)) }
                }) != nil
            }
            DispatchQueue.main.async {
                if ok { self.done += 1 } else { self.failed += 1 }
                self.fraction = Double(index + 1) / Double(max(providers.count, 1))
            }
            self.queue.async { self.process(providers, index: index + 1, key: key, onDone: onDone) }
        }
    }
}

struct ShareView: View {
    @ObservedObject var model: ShareModel
    let close: () -> Void
    private let pink = Color(red: 1, green: 0.18, blue: 0.533)

    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea().onTapGesture { if model.finished { close() } }
            VStack(spacing: 16) {
                Text("Only Us").font(.title3.weight(.heavy)).foregroundStyle(.white)
                if let msg = model.message {
                    Text(msg).font(.subheadline).foregroundStyle(.white.opacity(0.85)).multilineTextAlignment(.center)
                } else if model.finished {
                    Image(systemName: model.failed == 0 ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .font(.system(size: 40)).foregroundStyle(pink)
                    Text("Added \(model.done) to Only Us").font(.headline).foregroundStyle(.white)
                    Text(summary).font(.footnote).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
                } else {
                    ProgressView(value: model.fraction).tint(pink)
                    Text("Encrypting \(min(model.done + model.failed + 1, max(model.total, 1))) of \(model.total)")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.85))
                    Text("Keep this open until it finishes.").font(.caption).foregroundStyle(.white.opacity(0.6))
                }
                Button(model.finished ? "Done" : "Cancel", action: close)
                    .font(.headline).foregroundStyle(.white)
                    .padding(.horizontal, 28).padding(.vertical, 10)
                    .background(model.finished ? pink : Color.white.opacity(0.15), in: Capsule())
            }
            .padding(24)
            .frame(maxWidth: 320)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .environment(\.colorScheme, .dark)
        }
    }

    private var summary: String {
        var parts = ["Open Only Us to finish importing."]
        if model.failed > 0 { parts.append("\(model.failed) couldn't be added.") }
        if model.skipped > 0 { parts.append("Only the first \(ShareInbox.maxItems) were added; share the other \(model.skipped) separately.") }
        return parts.joined(separator: " ")
    }
}
