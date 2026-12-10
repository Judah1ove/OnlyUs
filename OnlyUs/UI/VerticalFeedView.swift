import SwiftUI

/// X-style vertical video feed: videos only, one per page. The playback bar sits between the
/// video and the info panel, and actions run in a horizontal row (no side toolbar).
struct VerticalFeedView: View {
    let title: String?
    let ids: [String]?
    let start: String?

    struct Entry: Identifiable, Equatable { let id: String; let postId: String; let item: MediaItem }

    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var nav: AppNav
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [Entry] = []
    @State private var current = 0
    @State private var drag: CGFloat = 0
    @State private var token = UUID()
    @State private var built = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                if entries.isEmpty {
                    Spacer()
                    EmptyStateView(title: "No videos yet",
                                   message: "Vertical plays your videos one after another. Add some videos to get started.",
                                   actionTitle: title == nil ? "Add media" : nil) { nav.showAdd = true }
                    Spacer()
                } else {
                    GeometryReader { g in
                        let h = g.size.height
                        ZStack {
                            ForEach(visibleIndices, id: \.self) { i in
                                FeedPage(entry: entries[i], isCurrent: i == current, dragGesture: pageDrag(height: h))
                                    .frame(width: g.size.width, height: h)
                                    .offset(y: CGFloat(i - current) * h + drag)
                            }
                        }
                        .frame(width: g.size.width, height: h, alignment: .top)
                        .clipped()
                    }
                }
            }
            .padding(.bottom, title == nil ? 78 : 0)
        }
        .onAppear {
            player.claim(token)
            if !built { rebuild(keepCurrent: false); built = true } else { playCurrent() }
        }
        .onDisappear { player.release(token) }
        .onChange(of: current) { _ in playCurrent() }
        .onChange(of: store.posts.count) { _ in rebuild(keepCurrent: true) }
    }

    private var visibleIndices: [Int] {
        guard !entries.isEmpty else { return [] }
        return Array(max(0, current - 1)...min(entries.count - 1, current + 1))
    }

    @ViewBuilder private var topBar: some View {
        HStack(spacing: 10) {
            if let title {
                GlassIconButton(systemImage: "chevron.left", size: 38) { dismiss() }
                Text(title).font(.headline).foregroundStyle(.white).lineLimit(1)
                Spacer()
            } else {
                Spacer()
                Chip(text: "For you", selected: store.settings.feedOrder == .forYou) { setOrder(.forYou) }
                Chip(text: "Latest", selected: store.settings.feedOrder == .latest) { setOrder(.latest) }
                Spacer()
            }
            if !entries.isEmpty {
                Text("\(current + 1)/\(entries.count)").font(.caption.monospacedDigit()).foregroundStyle(Theme.dim)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4).padding(.bottom, 8)
    }

    private func setOrder(_ o: FeedOrder) {
        guard store.settings.feedOrder != o else { return }
        store.updateSettings { $0.feedOrder = o }
        rebuild(keepCurrent: false)
    }

    private func rebuild(keepCurrent: Bool) {
        let previous = entries.indices.contains(current) ? entries[current].id : nil
        let posts: [Post]
        if let ids {
            posts = ids.compactMap { store.post($0) }
        } else if store.settings.feedOrder == .latest {
            posts = Discovery.sort(store.posts.filter { $0.hasVideo }, .recent, seed: 0)
        } else {
            let videos = store.posts.filter { $0.hasVideo }
            posts = Discovery.recommended(videos, personalization: store.settings.personalization, seed: store.sessionSeed, limit: videos.count)
        }
        entries = posts.flatMap { p in p.videoItems.map { Entry(id: $0.id, postId: p.id, item: $0) } }
        var target = 0
        if keepCurrent, let previous, let i = entries.firstIndex(where: { $0.id == previous }) {
            target = i
        } else if !keepCurrent, let start, let i = entries.firstIndex(where: { $0.postId == start }) {
            target = i
        }
        drag = 0
        if target != current { current = target } else { playCurrent() }
    }

    private func playCurrent() {
        guard entries.indices.contains(current) else { return }
        let e = entries[current]
        player.claim(token)
        player.load(store.mediaItem(e.item.id) ?? e.item, autoplay: store.settings.autoplay)
        store.recordView(e.postId)
    }

    private func pageDrag(height: CGFloat) -> AnyGesture<DragGesture.Value> {
        AnyGesture(DragGesture(minimumDistance: 12)
            .onChanged { v in
                guard abs(v.translation.height) > abs(v.translation.width) else { return }
                var t = v.translation.height
                if (current == 0 && t > 0) || (current == entries.count - 1 && t < 0) { t /= 3 }
                drag = t
            }
            .onEnded { v in
                let t = v.translation.height
                let predicted = v.predictedEndTranslation.height
                var next = current
                if t < -height * 0.18 || predicted < -height * 0.5 { next = min(current + 1, entries.count - 1) }
                if t > height * 0.18 || predicted > height * 0.5 { next = max(current - 1, 0) }
                withAnimation(.spring(response: 0.38, dampingFraction: 0.9)) {
                    current = next
                    drag = 0
                }
            })
    }
}

private struct FeedPage: View {
    let entry: VerticalFeedView.Entry
    let isCurrent: Bool
    let dragGesture: AnyGesture<DragGesture.Value>
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var nav: AppNav
    @Environment(\.accent) private var accent
    @State private var heart = false
    @State private var showComments = false
    @State private var showActions = false
    @State private var showCollections = false
    @State private var fill = false

    var body: some View {
        let post = store.post(entry.postId)
        VStack(spacing: 8) {
            ZStack {
                Color.black
                if isCurrent && player.currentId == entry.item.id {
                    VideoSurface(player: player.player, gravity: fill ? .resizeAspectFill : .resizeAspect)
                } else {
                    VaultImage(key: entry.item.thumbKey, contentMode: fill ? .fill : .fit, background: .black)
                }
                if isCurrent, let err = player.error, player.currentId == entry.item.id {
                    Text(err).font(.subheadline).foregroundStyle(.white).multilineTextAlignment(.center).padding(24)
                } else if isCurrent && player.isBuffering {
                    ProgressView().tint(.white)
                } else if isCurrent && !player.isPlaying && player.currentId == entry.item.id {
                    Image(systemName: "play.fill").font(.system(size: 44)).foregroundStyle(.white.opacity(0.85))
                }
                if heart {
                    Image(systemName: "heart.fill").font(.system(size: 96)).foregroundStyle(accent)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { like() }
            .onTapGesture { if isCurrent { player.toggle() } }
            .gesture(dragGesture)

            PlayerControlsBar(item: entry.item, compact: true)
                .padding(.horizontal, 10)

            if store.settings.feedShowInfo, let post {
                infoPanel(post)
                    .padding(.horizontal, 10)
                    .gesture(dragGesture)
            }
        }
        .padding(.bottom, 6)
        .sheet(isPresented: $showComments) { CommentsSheet(postId: entry.postId) }
        .sheet(isPresented: $showCollections) { CollectionPickerSheet(postIds: [entry.postId]) }
        .modifier(OptionalPostActions(post: post, isPresented: $showActions))
    }

    private func infoPanel(_ post: Post) -> some View {
        let s = store.settings
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ProfileAvatar(size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.displayName.isEmpty ? s.atHandle : s.displayName).font(.subheadline.weight(.bold)).foregroundStyle(.white)
                    Text("\(s.atHandle) · \(Format.relative(post.createdAt))").font(.caption).foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                Button { nav.push(.viewer(post.id)) } label: {
                    Text("Open").font(.caption.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.white.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            if s.showTitles, !post.title.isEmpty {
                Text(post.title).font(.subheadline).foregroundStyle(.white).lineLimit(2)
            }
            let labels = store.tags(of: post)
            if !labels.isEmpty {
                Text(labels.map { "#\($0.name)" }.joined(separator: " ")).font(.caption.weight(.semibold)).foregroundStyle(accent).lineLimit(1)
            }
            HStack(spacing: 0) {
                EngagementButton(systemImage: post.liked ? "heart.fill" : "heart", tint: post.liked ? accent : .white, active: post.liked) {
                    store.toggleLike(post.id)
                }
                Spacer()
                EngagementButton(systemImage: "bubble.left", label: s.showInteractionCounts ? countText(store.commentCount(post.id)) : nil) { showComments = true }
                Spacer()
                EngagementButton(systemImage: "rectangle.stack.badge.plus") { showCollections = true }
                Spacer()
                if s.showViewCounts {
                    HStack(spacing: 5) {
                        Image(systemName: "chart.bar").font(.system(size: 18))
                        Text(Format.count(post.viewCount)).font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.white.opacity(0.8))
                    Spacer()
                }
                EngagementButton(systemImage: fill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") { fill.toggle() }
                EngagementButton(systemImage: "ellipsis") { showActions = true }
            }
            .padding(.horizontal, -6)
        }
        .padding(14)
        .glass(post.coverKey, radius: 18, ambientOpacity: 0.55)
    }

    private func countText(_ n: Int) -> String? { n > 0 ? Format.count(n) : nil }

    private func like() {
        if let p = store.post(entry.postId), !p.liked { store.toggleLike(p.id) }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) { heart = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { withAnimation(.easeOut) { heart = false } }
    }
}

private struct OptionalPostActions: ViewModifier {
    let post: Post?
    @Binding var isPresented: Bool
    func body(content: Content) -> some View {
        if let post { content.postActions(post, isPresented: $isPresented) } else { content }
    }
}
