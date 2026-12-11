import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var nav: AppNav
    @EnvironmentObject private var player: PlayerController
    @Environment(\.accent) private var accent
    @State private var pinMode: PinSheet.Mode?
    @State private var confirm: ResetAction?
    @State private var confirmExplicit = false

    enum ResetAction: String, Identifiable {
        case history, views, playback, likes, comments
        var id: String { rawValue }
        var title: String {
            switch self {
            case .history: return "Clear viewing history?"
            case .views: return "Reset all view counts?"
            case .playback: return "Clear saved playback positions?"
            case .likes: return "Remove all likes?"
            case .comments: return "Delete all comments?"
            }
        }
    }

    private func bind<T>(_ kp: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(get: { store.settings[keyPath: kp] }, set: { v in store.updateSettings { $0[keyPath: kp] = v } })
    }

    var body: some View {
        ZStack {
            ScreenBackground()
            VStack(spacing: 0) {
                ScreenHeader(title: "Settings")
                Form {
                    appearance
                    playback
                    vertical
                    privacy
                    library
                    data
                    about
                }
                .scrollContentBackground(.hidden)
            }
        }
        .sheet(item: Binding(get: { pinMode.map(PinModeBox.init) }, set: { pinMode = $0?.mode })) { box in
            PinSheet(mode: box.mode) { _ in }
        }
        .alert("Turn on 18+ mode?", isPresented: $confirmExplicit) {
            Button("Cancel", role: .cancel) {}
            Button("OK") { store.updateSettings { $0.explicitMode = true } }
        } message: {
            Text("18+ mode switches tags and random comments to your 18+ comment packs.")
        }
        .confirmationDialog(confirm?.title ?? "", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
            Button("Confirm", role: .destructive) {
                switch confirm {
                case .history: store.clearHistory()
                case .views: store.resetViewCounts()
                case .playback: store.clearPlaybackPositions()
                case .likes: store.clearLikes()
                case .comments: store.clearComments()
                case nil: break
                }
                store.notify("Done")
                confirm = nil
            }
        } message: {
            Text("This can't be undone. Your photos and videos are not affected.")
        }
    }

    private var appearance: some View {
        Section("Appearance") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Interface size")
                Picker("Interface size", selection: bind(\.uiScale)) {
                    ForEach(UIScale.levels, id: \.self) { Text(UIScale.labels[$0] ?? "").tag($0) }
                }
                .pickerStyle(.segmented)
                Text("Text, icons and buttons everywhere. M is the default; L is the original size.")
                    .font(.caption).foregroundStyle(Theme.dim)
            }
            .padding(.vertical, 4)
            Picker("Background", selection: bind(\.theme)) {
                Text("Pure black").tag(ThemeMode.black)
                Text("Dark").tag(ThemeMode.dark)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Accent colour")
                HStack(spacing: 12) {
                    ForEach(Theme.accents.indices, id: \.self) { i in
                        let name = Theme.accents[i].0
                        let hex = Theme.accents[i].1
                        let on = store.settings.accentHex == hex
                        Button { store.updateSettings { $0.accentHex = hex } } label: {
                            Circle().fill(Theme.accent(hex)).frame(width: 30, height: 30)
                                .overlay(Circle().strokeBorder(.white, lineWidth: on ? 2.5 : 0))
                                .padding(2)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(name)
                    }
                }
            }
            .padding(.vertical, 4)
            Picker("Card size", selection: bind(\.cardSize)) {
                Text("Large").tag(CardSize.large)
                Text("Medium").tag(CardSize.medium)
                Text("Small (grid)").tag(CardSize.small)
            }
            Toggle("Simulated likes & comments", isOn: bind(\.simulatedEngagement))
            Toggle("18+ mode", isOn: Binding(get: { store.settings.explicitMode }, set: { v in
                if v { confirmExplicit = true } else { store.updateSettings { $0.explicitMode = false } }
            }))
            Picker("Comment style", selection: bind(\.commentStyle)) {
                ForEach(CommentStyle.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Button { nav.push(.commentPacks) } label: { Label("Comment packs", systemImage: "text.bubble") }
                .foregroundStyle(.white)
            Toggle("Show titles", isOn: bind(\.showTitles))
            Toggle("Show view counts", isOn: bind(\.showViewCounts))
            Toggle("Show comment counts", isOn: bind(\.showInteractionCounts))
            Toggle("Trending & New badges", isOn: bind(\.showBadges))
        }
        .listRowBackground(Color.white.opacity(0.06))
    }

    private var playback: some View {
        Section("Playback") {
            Toggle("Autoplay", isOn: bind(\.autoplay))
            Toggle("Start muted", isOn: Binding(get: { store.settings.startMuted }, set: { v in
                store.updateSettings { $0.startMuted = v }
                player.setMuted(v)
            }))
            Picker("Default speed", selection: Binding(get: { store.settings.playbackSpeed }, set: { v in
                store.updateSettings { $0.playbackSpeed = v }
                player.setRate(Float(v))
            })) {
                ForEach([0.5, 0.75, 1, 1.25, 1.5, 2], id: \.self) { v in Text(v == 1 ? "Normal" : "\(String(format: "%g", v))×").tag(v) }
            }
            Toggle("Loop videos", isOn: Binding(get: { store.settings.loopVideos }, set: { v in
                store.updateSettings { $0.loopVideos = v }
                player.setLooping(v)
            }))
            Toggle("Resume where you left off", isOn: bind(\.resumePlayback))
            Picker("Video framing", selection: bind(\.defaultAspect)) {
                Text("Fit").tag(AspectMode.fit)
                Text("Fill").tag(AspectMode.fill)
            }
        }
        .listRowBackground(Color.white.opacity(0.06))
    }

    private var vertical: some View {
        Section {
            Picker("Style", selection: bind(\.verticalStyle)) {
                ForEach(VerticalStyle.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Order", selection: bind(\.feedOrder)) {
                Text("For you").tag(FeedOrder.forYou)
                Text("Latest").tag(FeedOrder.latest)
            }
            Toggle("Show info panel", isOn: bind(\.feedShowInfo))
            Toggle("Show tags on videos", isOn: bind(\.verticalShowTags))
        } header: {
            Text("Vertical")
        } footer: {
            Text("Hidden tags stay on the post and still choose its comments; they just aren't shown in Vertical.")
        }
        .listRowBackground(Color.white.opacity(0.06))
    }

    private var privacy: some View {
        let s = store.settings
        let lockOn = s.lockEnabled && !s.pinHash.isEmpty
        return Section {
            Toggle("App Lock (PIN)", isOn: Binding(get: { lockOn }, set: { v in pinMode = v ? .create : .disable }))
            if lockOn {
                Button("Change PIN") { pinMode = .change }
                if Biometrics.available {
                    Toggle("Unlock with \(Biometrics.name)", isOn: Binding(get: { s.biometricsEnabled }, set: { v in
                        if v {
                            Task {
                                if await Biometrics.authenticate(reason: "Turn on \(Biometrics.name) for Only Us") {
                                    store.updateSettings { $0.biometricsEnabled = true }
                                }
                            }
                        } else {
                            store.updateSettings { $0.biometricsEnabled = false }
                        }
                    }))
                }
                Picker("Lock after", selection: bind(\.lockTimeoutSec)) {
                    Text("Immediately").tag(0)
                    Text("1 minute").tag(60)
                    Text("5 minutes").tag(300)
                    Text("15 minutes").tag(900)
                }
            }
            Toggle("Hide when screen recording", isOn: bind(\.recordingProtection))
            Toggle("Hide in app switcher", isOn: bind(\.hideInAppSwitcher))
            Toggle("Keep viewing history", isOn: bind(\.recordHistory))
            Toggle("Personalised recommendations", isOn: bind(\.personalization))
            Button { nav.push(.privacyInfo) } label: { Label("How your privacy is protected", systemImage: "lock.shield") }
        } header: {
            Text("Privacy & security")
        } footer: {
            Text("Recommendations are worked out on this iPhone from your likes, views and tags. Nothing is sent anywhere.")
        }
        .listRowBackground(Color.white.opacity(0.06))
    }

    private var library: some View {
        Section("Library") {
            Button { nav.push(.library) } label: { Label("Library management", systemImage: "square.grid.2x2") }
            Button { nav.push(.titleManager) } label: { Label("Title presets", systemImage: "text.badge.star") }
            Button { nav.push(.labelManager(.tag)) } label: { Label("Tags", systemImage: "number") }
            Button { nav.push(.labelManager(.category)) } label: { Label("Categories", systemImage: "square.grid.3x3") }
            Button { nav.push(.collectionManager) } label: { Label("Collections", systemImage: "rectangle.stack") }
            Button { nav.push(.storage) } label: { Label("Storage", systemImage: "internaldrive") }
        }
        .foregroundStyle(.white)
        .listRowBackground(Color.white.opacity(0.06))
    }

    private var data: some View {
        Section {
            Button("Clear viewing history") { confirm = .history }
            Button("Reset view counts") { confirm = .views }
            Button("Clear playback positions") { confirm = .playback }
            Button("Remove all likes") { confirm = .likes }
            Button("Delete all comments") { confirm = .comments }
        } header: {
            Text("Data")
        } footer: {
            Text("These never delete your media. To delete posts, use Library management.")
        }
        .foregroundStyle(Theme.danger)
        .listRowBackground(Color.white.opacity(0.06))
    }

    private var about: some View {
        Section("About") {
            HStack {
                Text("Version")
                Spacer()
                Text("\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0") (build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"))")
                    .foregroundStyle(Theme.dim)
            }
            Text("Only Us works fully offline. No accounts, no internet, no analytics, no AI.")
                .font(.footnote).foregroundStyle(Theme.dim)
        }
        .listRowBackground(Color.white.opacity(0.06))
    }
}

private struct PinModeBox: Identifiable {
    let mode: PinSheet.Mode
    var id: String { "\(mode)" }
}

struct StorageView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var stats: LibraryStore.StorageStats?

    var body: some View {
        ZStack {
            ScreenBackground()
            VStack(spacing: 0) {
                ScreenHeader(title: "Storage")
                Form {
                    Section("Library") {
                        row("Posts", stats.map { "\($0.posts)" })
                        row("Videos", stats.map { "\($0.videos)" })
                        row("Photos", stats.map { "\($0.photos)" })
                    }
                    .listRowBackground(Color.white.opacity(0.06))
                    Section {
                        row("Encrypted media", stats.map { Format.bytes($0.media) })
                        row("Thumbnails & covers", stats.map { Format.bytes($0.thumbs) })
                        row("Temporary files", stats.map { Format.bytes($0.temp) })
                        Button("Clear temporary files") {
                            store.clearTemporary()
                            Task { stats = await store.storageStats() }
                            store.notify("Temporary files cleared")
                        }
                    } header: {
                        Text("Space used")
                    } footer: {
                        Text("Everything is stored encrypted inside Only Us on this iPhone. Clearing temporary files never removes your posts.")
                    }
                    .listRowBackground(Color.white.opacity(0.06))
                }
                .scrollContentBackground(.hidden)
            }
        }
        .task { stats = await store.storageStats() }
    }

    private func row(_ title: String, _ value: String?) -> some View {
        HStack {
            Text(title)
            Spacer()
            if let value { Text(value).foregroundStyle(Theme.dim) } else { ProgressView() }
        }
    }
}

struct PrivacyInfoView: View {
    var body: some View {
        ZStack {
            ScreenBackground()
            VStack(spacing: 0) {
                ScreenHeader(title: "Privacy")
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        item("lock.fill", "Everything is encrypted",
                             "Photos, videos, thumbnails, covers, your profile images and the library itself (titles, tags, comments, likes, history and settings) are encrypted with AES-256-GCM before they're written to storage.")
                        item("key.fill", "The key stays on this iPhone",
                             "The encryption key lives in the iOS Keychain, only on this device. It isn't included in backups.")
                        item("wifi.slash", "Fully offline",
                             "Only Us has no accounts and never uses the internet. No analytics, tracking or AI.")
                        item("photo.on.rectangle", "Your originals are never touched",
                             "Importing copies only the items you pick. Deleting in Only Us removes only its own encrypted copies.")
                        item("square.and.arrow.down", "Sharing from Photos",
                             "When you share to Only Us, each item is encrypted straight away to a key only this app holds, then moved into your library the next time you open Only Us. Up to 30 items per share.")
                        item("play.rectangle", "Playback without decrypted files",
                             "Videos are decrypted in memory, piece by piece, as they play. No decrypted copy is saved.")
                        item("eye.slash", "Screen privacy",
                             "Only Us covers itself in the app switcher and while the screen is being recorded or mirrored. iOS doesn't let apps block screenshots.")
                        item("exclamationmark.shield", "Good to know",
                             "Because the app is sideloaded, its Keychain key is tied to the certificate you sign it with. Re-sign updates with the same Apple ID so the app can keep opening your library. If the key can't be read, Only Us shows an error and never erases your library.")
                    }
                    .padding(16)
                }
            }
        }
    }

    private func item(_ icon: String, _ title: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.system(size: UIScale.s(18))).foregroundStyle(Theme.pink).frame(width: 26)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).foregroundStyle(.white)
                Text(body).font(.subheadline).foregroundStyle(.white.opacity(0.75))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: 18)
    }
}
