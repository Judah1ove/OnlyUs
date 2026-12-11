import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

enum Tab: Hashable { case home, vertical, profile }

struct PostRef: Identifiable, Hashable { let id: String }
struct PostRefs: Identifiable { let id = UUID(); let ids: [String] }

enum Route: Hashable {
    case viewer(String)
    case feed(title: String, ids: [String], start: String)
    case search
    case collection(String)
    case label(String)
    case liked
    case history
    case editProfile
    case settings
    case library
    case editor(String)
    case titleManager
    case labelManager(LabelKind)
    case collectionManager
    case storage
    case privacyInfo
    case commentPacks
}

/// App-wide navigation and chrome state.
@MainActor
final class AppNav: ObservableObject {
    @Published var tab: Tab = .home
    @Published var homePath = NavigationPath()
    @Published var verticalPath = NavigationPath()
    @Published var profilePath = NavigationPath()
    @Published var immersive = false
    @Published var homeSection = 0
    private var lastPush = Date.distantPast
    @Published var showAdd = false
    @Published var showPhotoPicker = false
    @Published var showFileImporter = false
    // One place presents post sheets and menus for the whole app, so no card or page
    // carries its own presentation state.
    @Published var commentsFor: PostRef?
    @Published var collectionsFor: PostRefs?
    @Published var actionsFor: PostRef?
    @Published var deleteFor: PostRef?

    func showComments(_ id: String) { commentsFor = PostRef(id: id) }
    func showCollections(_ ids: [String]) { collectionsFor = PostRefs(ids: ids) }
    func showActions(_ id: String) { actionsFor = PostRef(id: id) }

    func push(_ r: Route) {
        // Ignore a second push fired during the first one's animation (double taps).
        guard Date().timeIntervalSince(lastPush) > 0.45 else {
            #if DEBUG
            NSLog("[OU] push ignored (debounce) \(r)")
            #endif
            return
        }
        lastPush = Date()
        #if DEBUG
        NSLog("[OU] push \(r) on \(tab) depth=\(homePath.count)/\(verticalPath.count)/\(profilePath.count)")
        #endif
        switch tab {
        case .home: homePath.append(r)
        case .vertical: verticalPath.append(r)
        case .profile: profilePath.append(r)
        }
    }

    var atRoot: Bool {
        switch tab {
        case .home: return homePath.isEmpty
        case .vertical: return verticalPath.isEmpty
        case .profile: return profilePath.isEmpty
        }
    }

    func select(_ t: Tab) {
        immersive = false
        if t == tab {
            switch t {
            case .home: homePath = NavigationPath()
            case .vertical: verticalPath = NavigationPath()
            case .profile: profilePath = NavigationPath()
            }
        }
        tab = t
    }
}

struct RootView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var importer: Importer
    @StateObject private var nav = AppNav()
    @StateObject private var lock = LockModel()
    @StateObject private var inbox = InboxImport()
    @State private var shareItems: [InboxImport.Prepared] = []
    @State private var importFromShare = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var pendingSources: [PickedSource] = []
    @State private var showImportSheet = false
    @State private var obscured = false
    @State private var recording = UIScreen.main.isCaptured

    private var accent: Color { Theme.accent(store.settings.accentHex) }

    var body: some View {
        let _ = (UIScale.level = store.settings.uiScale)
        ZStack {
            (store.settings.theme == .black ? Color.black : Color(white: 0.04)).ignoresSafeArea()

            if lock.locked || (!lock.configured && store.settings.lockEnabled && !store.settings.pinHash.isEmpty) {
                LockView(model: lock)
            } else {
                tabs
                    .id(store.settings.uiScale)   // rebuild with the new size; the open screens stay open
                VStack {
                    Spacer()
                    if nav.atRoot && !nav.immersive {
                        GlassNavBar(nav: nav)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.spring(response: 0.35, dampingFraction: 0.9), value: nav.atRoot)
                .animation(.easeInOut(duration: 0.2), value: nav.immersive)
                ImportBanner()
                Toast()
            }

            if obscured || (recording && store.settings.recordingProtection) {
                PrivacyCover(recording: recording && store.settings.recordingProtection)
            }
        }
        .onAppear {
            lock.configure(store: store)
            inbox.publishPublicKey()
            checkInbox()
            #if DEBUG
            Task { await DebugHooks.run(store: store, importer: importer, nav: nav) }
            #endif
        }
        .onChange(of: nav.tab) { t in if t != .vertical { player.pause() } }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active:
                obscured = false
                lock.didBecomeActive()
                inbox.publishPublicKey()
                checkInbox()
            case .inactive:
                if store.settings.hideInAppSwitcher { obscured = true }
            case .background:
                if store.settings.hideInAppSwitcher { obscured = true }
                player.pause()
                lock.didEnterBackground()
            @unknown default:
                break
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("OUInboxChanged"))) { _ in checkInbox() }
        .onChange(of: lock.locked) { locked in if locked { player.stop() } else { checkInbox() } }
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
            recording = UIScreen.main.isCaptured
            if recording && store.settings.recordingProtection { player.pause() }
        }
        .sheet(isPresented: $nav.showAdd) {
            AddMediaSheet()
                .presentationDetents([.height(250)])
                .glassSheetBackground()
        }
        .photosPicker(isPresented: $nav.showPhotoPicker, selection: $pickerItems, maxSelectionCount: ShareInbox.maxItems,
                      selectionBehavior: .ordered, matching: .any(of: [.images, .videos]))
        .fileImporter(isPresented: $nav.showFileImporter, allowedContentTypes: [.image, .movie], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result, !urls.isEmpty {
                if urls.count > ShareInbox.maxItems { store.notify("Up to \(ShareInbox.maxItems) at a time; the first \(ShareInbox.maxItems) are ready to import") }
                pendingSources = urls.prefix(ShareInbox.maxItems).map { PickedSource.file($0) }
                importFromShare = false
                showImportSheet = true
            }
        }
        .onChange(of: pickerItems) { items in
            guard !items.isEmpty else { return }
            pendingSources = items.map { PickedSource.photos($0) }
            pickerItems = []
            importFromShare = false
            showImportSheet = true
        }
        .sheet(isPresented: $showImportSheet) {
            let items = shareItems
            ImportSheet(sources: pendingSources, fromShare: importFromShare,
                        onCancel: { if importFromShare { inbox.postpone(items); shareItems = [] } },
                        completion: { failed in
                            guard importFromShare || !items.isEmpty else { return }
                            let done = items.enumerated().filter { !failed.contains($0.offset) }.map(\.element)
                            let kept = items.enumerated().filter { failed.contains($0.offset) }.map(\.element)
                            inbox.finish(done)
                            inbox.postpone(kept)
                            shareItems = []
                            checkInbox()
                        })
                .presentationDetents([.medium, .large])
                .glassSheetBackground()
        }
        // Applied last so sheets and covers above get them too.
        .dynamicTypeSize(UIScale.typeSize(store.settings.uiScale))
        .environment(\.accent, accent)
        .tint(accent)
        .environmentObject(nav)
    }

    /// Offers anything shared from Photos or other apps for import.
    private func checkInbox() {
        guard !lock.locked, !showImportSheet, importer.progress?.running != true, !inbox.preparing,
              inbox.pendingCount > 0 else { return }
        Task {
            let items = await inbox.prepare()
            if inbox.unreadable > 0 {
                store.notify("\(inbox.unreadable) shared item(s) couldn't be opened")
                inbox.unreadable = 0
            }
            guard !items.isEmpty, !showImportSheet else {
                if !items.isEmpty { inbox.postpone(items) }
                return
            }
            shareItems = items
            pendingSources = items.map { PickedSource.file($0.temp) }
            importFromShare = true
            showImportSheet = true
        }
    }

    @ViewBuilder private var tabs: some View {
        tabStacks
            .sheet(item: $nav.commentsFor) { ref in CommentsSheet(postId: ref.id) }
            .background(
                Color.clear.sheet(item: $nav.collectionsFor) { refs in CollectionPickerSheet(postIds: refs.ids) }
            )
            .background(PostActionsHost(nav: nav))
    }

    /// Only the current tab's navigation stack exists at a time. Hidden stacks layered under
    /// the visible one could swallow taps; each tab's path is kept in AppNav, so switching back
    /// returns to the same screen.
    @ViewBuilder private var tabStacks: some View {
        switch nav.tab {
        case .home:
            NavigationStack(path: $nav.homePath) { HomeView().routes() }
        case .vertical:
            NavigationStack(path: $nav.verticalPath) { VerticalFeedView(title: nil, ids: nil, start: nil).routes() }
        case .profile:
            NavigationStack(path: $nav.profilePath) { ProfileView().routes() }
        }
    }
}

extension View {
    /// Registers every screen the navigation stacks can push.
    func routes() -> some View {
        self
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { route in
                Group {
                    switch route {
                    case .viewer(let id): ViewerView(postId: id)
                    case .feed(let title, let ids, let start): VerticalFeedView(title: title, ids: ids, start: start)
                    case .search: SearchView()
                    case .collection(let id): CollectionView(collectionId: id)
                    case .label(let id): LabelPostsView(labelId: id)
                    case .liked: LikedView()
                    case .history: HistoryView()
                    case .editProfile: EditProfileView()
                    case .settings: SettingsView()
                    case .library: LibraryView()
                    case .editor(let id): EditorView(postId: id)
                    case .titleManager: TitleManagerView()
                    case .labelManager(let kind): LabelManagerView(kind: kind)
                    case .collectionManager: CollectionManagerView()
                    case .storage: StorageView()
                    case .privacyInfo: PrivacyInfoView()
                    case .commentPacks: CommentPacksView()
                    }
                }
                .toolbar(.hidden, for: .navigationBar)
            }
    }
}

// MARK: - Floating navigation

struct GlassNavBar: View {
    @ObservedObject var nav: AppNav
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.accent) private var accent
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 0) {
            slot(.home, "Home") { Image(systemName: nav.tab == .home ? "house.fill" : "house").font(.system(size: UIScale.s(22), weight: .medium)) }
            slot(.vertical, "Vertical") { VerticalModeIcon(size: 28) }
            Button { nav.showAdd = true } label: {
                Image(systemName: "plus.circle").font(.system(size: UIScale.s(26), weight: .regular))
                    .frame(maxWidth: .infinity, minHeight: UIScale.s(50)).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.75))
            .accessibilityLabel("Add media")
            .accessibilityIdentifier("tab.add")
            slot(.profile, "Profile") {
                let v = store.settings.avatarVersion
                if v > 0 {
                    VaultImage(key: "avatar:\(v)").frame(width: UIScale.s(32), height: UIScale.s(32)).clipShape(Circle())
                } else {
                    Image(systemName: nav.tab == .profile ? "person.fill" : "person").font(.system(size: UIScale.s(22), weight: .medium))
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: UIScale.s(66))
        // Clear glass: a light blur that lets the video show through.
        .background(
            Capsule().fill(.ultraThinMaterial).opacity(0.55)
                .overlay(Capsule().fill(Color.white.opacity(0.04)))
                .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
        )
        .shadow(color: .black.opacity(0.25), radius: 3, x: 0, y: 1)
        .padding(.horizontal, 18)
        .padding(.bottom, 6)
    }

    private func slot<C: View>(_ tab: Tab, _ label: String, @ViewBuilder icon: () -> C) -> some View {
        Button { withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { nav.select(tab) } } label: {
            icon()
                .foregroundStyle(nav.tab == tab ? .white : .white.opacity(0.7))
                .frame(maxWidth: .infinity, minHeight: UIScale.s(50))
                .background {
                    if nav.tab == tab {
                        Capsule()
                            .fill(LinearGradient(colors: [accent.opacity(0.32), Theme.plum.opacity(0.35)], startPoint: .leading, endPoint: .trailing))
                            .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.75))
                            .padding(.horizontal, 4)
                            .matchedGeometryEffect(id: "navPill", in: ns)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier("tab.\(label.lowercased())")
    }
}

// MARK: - Add media

struct AddMediaSheet: View {
    @EnvironmentObject private var nav: AppNav
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add media").font(.title3.bold())
            Text("Only the items you pick are copied into Only Us and encrypted. Your originals stay exactly as they are.")
                .font(.footnote).foregroundStyle(.white.opacity(0.7))
            row("photo.on.rectangle", "Photos & videos", "Select as many as you like") {
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { nav.showPhotoPicker = true }
            }
            row("folder", "Browse files", "Files app, downloads, iCloud Drive") {
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { nav.showFileImporter = true }
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ icon: String, _ title: String, _ sub: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: UIScale.s(18))).frame(width: 44, height: 44)
                    .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(sub).font(.caption).foregroundStyle(.white.opacity(0.65))
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }
}

// MARK: - Banners

struct ImportBanner: View {
    @EnvironmentObject private var importer: Importer
    @Environment(\.accent) private var accent

    var body: some View {
        VStack {
            if let p = importer.progress {
                VStack(alignment: .leading, spacing: 8) {
                    Text(p.running ? "Importing \(min(p.done + 1, p.total)) of \(p.total)" : "Import complete")
                        .font(.subheadline.weight(.semibold))
                    if p.running {
                        ProgressView(value: Double(p.done), total: Double(max(p.total, 1))).tint(accent)
                    } else if p.failed > 0 {
                        Text("\(p.failed) item(s) couldn't be imported").font(.caption).foregroundStyle(Theme.dim)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glass(radius: 18)
                .padding(.horizontal, 16)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer()
        }
        .animation(.spring(), value: importer.progress)
    }
}

struct Toast: View {
    @EnvironmentObject private var store: LibraryStore
    var body: some View {
        VStack {
            Spacer()
            if let m = store.message {
                Text(m)
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .glass(radius: 16)
                    .padding(.bottom, 92)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: m) {
                        try? await Task.sleep(nanoseconds: 2_800_000_000)
                        if store.message == m { withAnimation { store.message = nil } }
                    }
            }
        }
        .animation(.spring(), value: store.message)
        .allowsHitTesting(false)
    }
}

/// Covers the app in the app switcher and while the screen is being recorded.
struct PrivacyCover: View {
    var recording: Bool
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 14) {
                OUMonogram(height: 40)
                if recording {
                    Text("Hidden while the screen is being recorded").font(.subheadline).foregroundStyle(Theme.dim)
                }
            }
        }
    }
}

/// The "…" menu and delete confirmation for any post, presented once for the whole app.
struct PostActionsHost: View {
    @ObservedObject var nav: AppNav
    @EnvironmentObject private var store: LibraryStore

    var body: some View {
        let post = nav.actionsFor.flatMap { store.post($0.id) }
        let deleting = nav.deleteFor.flatMap { store.post($0.id) }
        Color.clear
            .confirmationDialog(post.map { $0.title.isEmpty ? "Post" : $0.title } ?? "Post",
                                isPresented: Binding(get: { nav.actionsFor != nil }, set: { if !$0 { nav.actionsFor = nil } }),
                                titleVisibility: .visible, presenting: post) { p in
                Button(p.liked ? "Unlike" : "Like") { store.toggleLike(p.id) }
                Button(store.isSaved(p.id) ? "Remove from Saved" : "Save") { store.toggleSaved(p.id) }
                Button("Add to collection") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { nav.showCollections([p.id]) }
                }
                Button("Edit post") { nav.push(.editor(p.id)) }
                Button("Delete post", role: .destructive) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { nav.deleteFor = PostRef(id: p.id) }
                }
            }
            .background(
                Color.clear.confirmationDialog("Delete this post?",
                                               isPresented: Binding(get: { nav.deleteFor != nil }, set: { if !$0 { nav.deleteFor = nil } }),
                                               titleVisibility: .visible, presenting: deleting) { p in
                    Button("Delete", role: .destructive) {
                        store.deletePosts([p.id])
                        store.notify("Post deleted")
                    }
                } message: { _ in
                    Text("This removes the encrypted copy inside Only Us. Your original photos and videos are not touched.")
                }
            )
    }
}
