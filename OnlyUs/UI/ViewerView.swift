import SwiftUI
import AVFoundation

/// Watch page: media on top, controls in their own bar underneath (nothing drawn over the picture),
/// then the glass info panel, comments and related posts.
struct ViewerView: View {
    let postId: String
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var nav: AppNav
    @Environment(\.accent) private var accent
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var token = UUID()
    @State private var showDescription = false
    @State private var fullscreen = false
    @State private var photoFullscreen = false

    var body: some View {
        ZStack {
            ScreenBackground()
            if let post = store.post(postId) {
                content(post)
            } else {
                VStack {
                    ScreenHeader(title: "Post")
                    EmptyStateView(title: "This post was deleted", message: "It's no longer in your library.")
                    Spacer()
                }
            }
        }
        .onAppear {
            #if DEBUG
            NSLog("[OU] viewer appeared")
            #endif
            store.recordView(postId)
            player.claim(token)
            loadCurrent(autoplay: store.settings.autoplay)
        }
        .onDisappear { player.release(token) }
        .onChange(of: index) { _ in loadCurrent(autoplay: true) }
    }

    @ViewBuilder private func content(_ post: Post) -> some View {
        let items = post.items
        let safeIndex = min(index, max(items.count - 1, 0))
        let item = items.isEmpty ? nil : items[safeIndex]
        ScrollView {
            VStack(spacing: 0) {
                HStack {
                    GlassIconButton(systemImage: "chevron.left", size: 40) { dismiss() }
                        .accessibilityIdentifier("viewer.back")
                    Spacer()
                    if items.count > 1 {
                        MediaPill(text: "\(safeIndex + 1) / \(items.count)")
                    }
                }
                .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)

                if let item {
                    mediaArea(post, item)
                    if item.isVideo {
                        PlayerControlsBar(item: item, onFullscreen: { fullscreen = true })
                            .padding(.horizontal, 12)
                            .padding(.top, 8)
                    }
                    if items.count > 1 { itemStrip(items, selected: safeIndex) }
                }

                infoPanel(post).padding(.horizontal, 12).padding(.top, 14)

                commentsPreview(post).padding(.horizontal, 12).padding(.top, 12)

                let related = Discovery.related(store.posts, to: post, seed: store.sessionSeed, limit: 8)
                if !related.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionTitle(text: "More from your library").padding(.horizontal, 16)
                        PostGrid(posts: related) { nav.push(.viewer($0.id)) }
                    }
                    .padding(.top, 22)
                }
            }
            .padding(.bottom, 40)
        }
        .fullScreenCover(isPresented: $fullscreen) {
            if let item, item.isVideo { FullscreenVideo(item: item) }
        }
        .fullScreenCover(isPresented: $photoFullscreen) {
            PhotoFullscreen(post: post, index: $index)
        }
    }

    @ViewBuilder private func mediaArea(_ post: Post, _ item: MediaItem) -> some View {
        let screenH = UIScreen.main.bounds.height
        if item.isVideo {
            let aspect = item.aspect > 0 ? item.aspect : 16 / 9
            ZStack {
                Color.black
                if player.currentId == item.id {
                    VideoSurface(player: player.player, gravity: store.settings.defaultAspect == .fill ? .resizeAspectFill : .resizeAspect)
                } else {
                    VaultImage(key: item.thumbKey, contentMode: .fit, background: .black)
                }
                if let err = player.error, player.currentId == item.id {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle").font(.title2)
                        Text(err).font(.subheadline).multilineTextAlignment(.center)
                    }
                    .foregroundStyle(.white).padding(24)
                } else if player.isBuffering && player.currentId == item.id {
                    ProgressView().tint(.white)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: min(UIScreen.main.bounds.width / max(aspect, 0.3), screenH * 0.62))
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { player.toggle() }
        } else {
            let aspect = item.aspect > 0 ? item.aspect : 1
            ZStack {
                Color.black
                VaultImage(key: "photo:\(item.id)", contentMode: .fit, background: .black)
            }
            .frame(maxWidth: .infinity)
            .frame(height: min(UIScreen.main.bounds.width / max(aspect, 0.3), screenH * 0.66))
            .contentShape(Rectangle())
            .onTapGesture { photoFullscreen = true }
            .gesture(DragGesture(minimumDistance: 30).onEnded { v in
                guard abs(v.translation.width) > abs(v.translation.height) else { return }
                if v.translation.width < 0 { index = min(index + 1, post.items.count - 1) } else { index = max(index - 1, 0) }
            })
        }
    }

    private func itemStrip(_ items: [MediaItem], selected: Int) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, m in
                    Button { index = i } label: {
                        ZStack(alignment: .bottomTrailing) {
                            VaultImage(key: m.thumbKey)
                                .frame(width: 64, height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            if m.isVideo {
                                Image(systemName: "play.fill").font(.system(size: UIScale.s(10))).foregroundStyle(.white).padding(5)
                            }
                        }
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(i == selected ? accent : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
        }
        .padding(.top, 10)
    }

    private func infoPanel(_ post: Post) -> some View {
        let s = store.settings
        return VStack(alignment: .leading, spacing: 10) {
            if s.showTitles, !post.title.isEmpty {
                Text(post.title).font(.title3.weight(.bold)).foregroundStyle(.white)
            }
            HStack(spacing: 10) {
                ProfileAvatar(size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.displayName.isEmpty ? s.atHandle : s.displayName).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    Text(([s.showViewCounts ? Format.views(store.shownViews(post)) : nil, Format.date(post.createdAt)].compactMap { $0 }).joined(separator: " · "))
                        .font(.caption).foregroundStyle(.white.opacity(0.65))
                }
                Spacer()
            }
            HStack(spacing: 4) {
                EngagementButton(systemImage: post.liked ? "heart.fill" : "heart",
                                 label: store.shownLikes(post).map(Format.count) ?? (post.liked ? "Liked" : "Like"),
                                 tint: post.liked ? accent : .white, active: post.liked) { store.toggleLike(post.id) }
                EngagementButton(systemImage: "bubble.left", label: commentLabel(post)) { nav.showComments(post.id) }
                EngagementButton(systemImage: store.isSaved(post.id) ? "bookmark.fill" : "bookmark") { store.toggleSaved(post.id) }
                Spacer()
                EngagementButton(systemImage: "pencil") { nav.push(.editor(post.id)) }
                EngagementButton(systemImage: "ellipsis") { nav.showActions(post.id) }
            }
            .padding(.leading, -8)
            if !post.description.isEmpty {
                Text(post.description)
                    .font(.subheadline).foregroundStyle(.white.opacity(0.85))
                    .lineLimit(showDescription ? nil : 3)
                    .onTapGesture { withAnimation { showDescription.toggle() } }
            }
            LabelChips(labels: store.categories(of: post) + store.tags(of: post))
            let cols = store.doc.collections.filter { post.collectionIds.contains($0.id) }
            if !cols.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(cols) { c in
                        Button { nav.push(.collection(c.id)) } label: {
                            Label(c.name, systemImage: "rectangle.stack").font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.85))
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Color.white.opacity(0.06), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(post.coverKey, radius: Theme.panelRadius, ambientOpacity: 0.6)
    }

    private func commentLabel(_ post: Post) -> String {
        let n = store.shownComments(post)
        return n == 0 ? "Comment" : Format.count(n)
    }

    private func commentsPreview(_ post: Post) -> some View {
        let own = store.comments(post.id)
        let top = store.fakeComments(post, limit: 1).first
        return Button { nav.showComments(post.id) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Comments").font(.subheadline.weight(.bold))
                    Text(Format.count(store.shownComments(post))).font(.subheadline).foregroundStyle(Theme.dim)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(Theme.dim)
                }
                if let last = own.last {
                    Text(last.body).font(.subheadline).foregroundStyle(.white.opacity(0.8)).lineLimit(2)
                } else if let top {
                    HStack(spacing: 8) {
                        FakeAvatar(name: top.user, colorIndex: top.colorIndex, size: 24)
                        Text(top.text).font(.subheadline).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                    }
                } else {
                    Text("Add a comment").font(.subheadline).foregroundStyle(Theme.dim)
                }
            }
            .foregroundStyle(.white)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass(radius: Theme.panelRadius)
        }
        .buttonStyle(.plain)
    }

    private func loadCurrent(autoplay: Bool) {
        guard let post = store.post(postId), !post.items.isEmpty else { return }
        let item = post.items[min(index, post.items.count - 1)]
        player.claim(token)
        if item.isVideo {
            player.load(item, autoplay: autoplay)
        } else {
            player.pause()
        }
    }
}

// MARK: - Controls (below the video)

struct PlayerControlsBar: View {
    let item: MediaItem
    var compact = false
    var onFullscreen: (() -> Void)?
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.accent) private var accent
    @State private var scrubbing = false
    @State private var scrubValue: Double = 0

    private let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    var body: some View {
        let active = player.currentId == item.id
        let duration = active && player.duration > 0 ? player.duration : Double(item.durationMs) / 1000
        let position = scrubbing ? scrubValue : (active ? player.position : 0)
        VStack(spacing: 6) {
            Slider(value: Binding(get: { position }, set: { scrubValue = $0 }),
                   in: 0...max(duration, 0.1)) { editing in
                if editing { scrubValue = position; scrubbing = true } else { player.seek(to: scrubValue); scrubbing = false }
            }
            .tint(accent)
            HStack(spacing: 4) {
                Text("\(Format.duration(Int64(position * 1000))) / \(Format.duration(Int64(duration * 1000)))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .layoutPriority(1)
                Spacer()
                if !compact {
                    controlButton("gobackward.10") { player.seek(by: -10) }
                }
                controlButton(active && player.isPlaying ? "pause.fill" : "play.fill", size: 22) {
                    if active { player.toggle() } else { player.load(item, autoplay: true) }
                }
                if !compact {
                    controlButton("goforward.10") { player.seek(by: 10) }
                }
                Spacer()
                Menu {
                    Picker("Speed", selection: Binding(get: { player.rate }, set: { player.setRate($0) })) {
                        ForEach(speeds, id: \.self) { s in Text(s == 1 ? "Normal" : "\(String(format: "%g", s))×").tag(s) }
                    }
                    Toggle("Loop", isOn: Binding(get: { player.looping }, set: { player.setLooping($0) }))
                } label: {
                    Text(player.rate == 1 ? "1×" : "\(String(format: "%g", player.rate))×")
                        .font(.caption.weight(.bold)).foregroundStyle(.white)
                        .frame(minWidth: 30, minHeight: 30)
                }
                controlButton(player.muted ? "speaker.slash.fill" : "speaker.wave.2.fill") { player.setMuted(!player.muted) }
                if let onFullscreen {
                    controlButton("arrow.up.left.and.arrow.down.right") { onFullscreen() }
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .glass(radius: 18)
    }

    private func controlButton(_ icon: String, size: CGFloat = 17, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: UIScale.s(size), weight: .semibold)).foregroundStyle(.white)
                .frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct FullscreenVideo: View {
    let item: MediaItem
    @EnvironmentObject private var player: PlayerController
    @Environment(\.dismiss) private var dismiss
    @State private var fill = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 10) {
                HStack {
                    GlassIconButton(systemImage: "xmark", size: 38) { dismiss() }
                    Spacer()
                    GlassIconButton(systemImage: fill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", size: 38) { fill.toggle() }
                }
                .padding(.horizontal, 16)
                VideoSurface(player: player.player, gravity: fill ? .resizeAspectFill : .resizeAspect)
                    .clipped()
                    .contentShape(Rectangle())
                    .onTapGesture { player.toggle() }
                PlayerControlsBar(item: item)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }
        }
        .statusBarHidden()
    }
}

struct PhotoFullscreen: View {
    let post: Post
    @Binding var index: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let photos = post.items
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: $index) {
                ForEach(Array(photos.enumerated()), id: \.element.id) { i, m in
                    ZoomablePhoto(key: m.isVideo ? m.thumbKey : "photo:\(m.id)").tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: photos.count > 1 ? .automatic : .never))
            VStack {
                HStack {
                    GlassIconButton(systemImage: "xmark", size: 38) { dismiss() }
                    Spacer()
                    if photos.count > 1 { MediaPill(text: "\(index + 1) / \(photos.count)") }
                }
                .padding(.horizontal, 16)
                Spacer()
            }
        }
        .statusBarHidden()
    }
}

struct ZoomablePhoto: View {
    let key: String
    @State private var scale: CGFloat = 1
    @State private var last: CGFloat = 1

    var body: some View {
        VaultImage(key: key, contentMode: .fit, background: .black)
            .scaleEffect(scale)
            .gesture(MagnificationGesture()
                .onChanged { v in scale = max(1, min(last * v, 5)) }
                .onEnded { _ in last = scale })
            .onTapGesture(count: 2) {
                withAnimation(.spring()) { scale = scale > 1 ? 1 : 2.5; last = scale }
            }
    }
}

// MARK: - Comments

struct FakeAvatar: View {
    let name: String
    let colorIndex: Int
    var size: CGFloat = 36
    private static let colors: [Color] = [
        Color(red: 0.95, green: 0.35, blue: 0.55), Color(red: 0.55, green: 0.4, blue: 0.95), Color(red: 0.25, green: 0.65, blue: 0.95),
        Color(red: 0.95, green: 0.6, blue: 0.25), Color(red: 0.3, green: 0.8, blue: 0.6), Color(red: 0.85, green: 0.3, blue: 0.3)
    ]
    var body: some View {
        Circle()
            .fill(LinearGradient(colors: [Self.colors[colorIndex % 6], Self.colors[(colorIndex + 2) % 6].opacity(0.7)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(Text(String(name.prefix(1)).uppercased()).font(.system(size: UIScale.s(size * 0.42), weight: .bold)).foregroundStyle(.white))
            .frame(width: size, height: size)
    }
}

struct CommentsSheet: View {
    let postId: String
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.accent) private var accent
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var asRandom = true
    @State private var randomName = Engagement.randomUser()
    @State private var editing: Comment?
    @State private var editingFake: Engagement.FakeComment?
    @State private var likesTarget: LikesTarget?
    @State private var likesText = ""
    @FocusState private var focused: Bool

    enum LikesTarget { case own(Comment), fake(Engagement.FakeComment) }

    var body: some View {
        let post = store.post(postId)
        let own = store.comments(postId)
        let fake = post.map { store.fakeComments($0) } ?? []
        VStack(spacing: 0) {
            ZStack {
                VStack(spacing: 2) {
                    Text("\(post.map { Format.count(store.shownComments($0)) } ?? "0") comments").font(.subheadline.weight(.bold))
                    if store.simulated {
                        Text(store.settings.explicitMode && post?.explicit == true ? "Comments are random · 18+" : "Comments are random")
                            .font(.caption2).foregroundStyle(Theme.dim)
                    }
                }
                HStack {
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: UIScale.s(15), weight: .bold)).foregroundStyle(.white)
                            .frame(width: 34, height: 34).background(Color.white.opacity(0.1), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("comments.close")
                }
            }
            .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 10)

            if own.isEmpty && fake.isEmpty {
                Spacer()
                Text("No comments yet.").font(.subheadline).foregroundStyle(Theme.dim).padding(30)
                Spacer()
            } else {
                List {
                    ForEach(own.reversed()) { c in
                        commentRow(name: c.author ?? store.settings.atHandle, isYou: c.author == nil,
                                   colorIndex: c.colorIndex ?? 0, text: c.body,
                                   date: c.createdAt, edited: c.editedAt != nil, likes: c.likes)
                            .contextMenu {
                                Button { editing = c; editingFake = nil; text = c.body; focused = true } label: { Label("Edit text", systemImage: "pencil") }
                                Button { likesTarget = .own(c); likesText = "\(c.likes ?? 0)" } label: { Label("Edit likes", systemImage: "heart") }
                                Button(role: .destructive) { store.deleteComment(postId, c.id) } label: { Label("Delete", systemImage: "trash") }
                            }
                            .swipeActions {
                                Button(role: .destructive) { store.deleteComment(postId, c.id) } label: { Label("Delete", systemImage: "trash") }
                                Button { likesTarget = .own(c); likesText = "\(c.likes ?? 0)" } label: { Label("Likes", systemImage: "heart") }
                            }
                    }
                    ForEach(fake) { c in
                        commentRow(name: c.user, isYou: false, colorIndex: c.colorIndex, text: c.text,
                                   date: c.date, edited: false, likes: c.likes)
                            .contextMenu {
                                Button { editingFake = c; editing = nil; text = c.text; focused = true } label: { Label("Edit text", systemImage: "pencil") }
                                Button { likesTarget = .fake(c); likesText = "\(c.likes)" } label: { Label("Edit likes", systemImage: "heart") }
                                Button(role: .destructive) { store.hideFakeComment(c.id) } label: { Label("Delete", systemImage: "trash") }
                            }
                            .swipeActions {
                                Button(role: .destructive) { store.hideFakeComment(c.id) } label: { Label("Delete", systemImage: "trash") }
                                Button { likesTarget = .fake(c); likesText = "\(c.likes)" } label: { Label("Likes", systemImage: "heart") }
                            }
                    }
                    if !fake.isEmpty {
                        Text("Random comments are made on this iPhone from the comment packs that match this post's tags. Press and hold any comment to edit its text or likes.")
                            .font(.caption2).foregroundStyle(Theme.dim)
                            .listRowBackground(Color.clear).listRowSeparator(.hidden)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            composer
        }
        .presentationDetents([.fraction(0.7), .large])
        .glassSheetBackground()
        .alert("Likes", isPresented: Binding(get: { likesTarget != nil }, set: { if !$0 { likesTarget = nil } })) {
            TextField("Likes", text: $likesText).keyboardType(.numberPad)
            Button("Cancel", role: .cancel) { likesTarget = nil }
            Button("Save") {
                let n = Int(likesText.filter(\.isNumber)) ?? 0
                switch likesTarget {
                case .own(let c): store.setCommentLikes(postId, c.id, n)
                case .fake(let c): store.setFakeCommentLikes(c.id, n)
                case nil: break
                }
                likesTarget = nil
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if editing == nil && editingFake == nil {
                HStack(spacing: 8) {
                    Text("Post as").font(.caption).foregroundStyle(Theme.dim)
                    Chip(text: asRandom ? randomName.0 : store.settings.atHandle, selected: true) {
                        if asRandom { randomName = Engagement.randomUser() }
                    }
                    Button(asRandom ? "Use my name" : "Random name") { asRandom.toggle() }
                        .font(.caption.weight(.semibold))
                    Spacer()
                }
            }
            HStack(spacing: 10) {
                TextField(editing == nil && editingFake == nil ? "Add a comment…" : "Edit comment", text: $text, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($focused)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .accessibilityIdentifier("comments.field")
                if editing != nil || editingFake != nil {
                    Button("Cancel") { editing = nil; editingFake = nil; text = "" }.foregroundStyle(Theme.dim)
                }
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: UIScale.s(30))).foregroundStyle(accent)
                }
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
    }

    private func send() {
        if let e = editing {
            store.editComment(postId, e.id, text)
        } else if let f = editingFake {
            store.replaceFakeComment(postId, f, with: text)
        } else if asRandom {
            store.addComment(postId, text, author: randomName.0, likes: 0, colorIndex: randomName.1)
            randomName = Engagement.randomUser()
        } else {
            store.addComment(postId, text, author: nil)
        }
        editing = nil
        editingFake = nil
        text = ""
    }

    private func commentRow(name: String, isYou: Bool, colorIndex: Int, text: String, date: Date, edited: Bool, likes: Int?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if isYou { ProfileAvatar(size: 36) } else { FakeAvatar(name: name, colorIndex: colorIndex) }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(name).font(.caption.weight(.semibold)).foregroundStyle(Theme.dim)
                    if isYou { Text("You").font(.caption2.weight(.bold)).foregroundStyle(accent) }
                }
                Text(text).foregroundStyle(.white)
                Text(Format.relative(date) + (edited ? " · edited" : "")).font(.caption).foregroundStyle(Theme.dim)
            }
            Spacer(minLength: 8)
            if let likes {
                VStack(spacing: 2) {
                    Image(systemName: "heart").font(.system(size: UIScale.s(14)))
                    Text(Format.count(likes)).font(.caption2)
                }
                .foregroundStyle(Theme.dim)
            }
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}
