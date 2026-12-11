import SwiftUI

/// TikTok-style vertical feed: full-screen videos, swipe up/down between them, actions in a
/// column on the right, caption bottom-left, thin scrub bar along the bottom. Videos only.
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
        GeometryReader { outer in
            let insets = outer.safeAreaInsets
            // Leave room for the floating tab bar on the Vertical tab.
            let bottomInset = insets.bottom + (title == nil ? 78 : 12)
            ZStack(alignment: .top) {
                Color.black.ignoresSafeArea()
                if entries.isEmpty {
                    EmptyStateView(title: "No videos yet",
                                   message: "Vertical plays your videos full screen, one after another. Add some videos to get started.",
                                   actionTitle: title == nil ? "Add media" : nil) { nav.showAdd = true }
                        .frame(maxHeight: .infinity)
                } else {
                    let h = outer.size.height + insets.top + insets.bottom
                    ZStack(alignment: .top) {
                        ForEach(visibleIndices, id: \.self) { i in
                            FeedPage(entry: entries[i], isCurrent: i == current,
                                     topInset: insets.top, bottomInset: bottomInset,
                                     dragGesture: pageDrag(height: h))
                                .frame(width: outer.size.width, height: h)
                                .offset(y: CGFloat(i - current) * h + drag)
                        }
                    }
                    .frame(width: outer.size.width, height: h, alignment: .top)
                    .clipped()
                    .ignoresSafeArea()
                }
                topBar
            }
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
        ZStack {
            if let title {
                HStack(spacing: 10) {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 40, height: 40).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Text(title).font(.headline).foregroundStyle(.white).lineLimit(1)
                    Spacer()
                }
            } else {
                HStack(spacing: 22) {
                    feedTab("For You", .forYou)
                    feedTab("Latest", .latest)
                }
            }
            HStack {
                Spacer()
                Button { player.setMuted(!player.muted) } label: {
                    Image(systemName: player.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 40, height: 40).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .shadow(color: .black.opacity(0.45), radius: 4)
        .padding(.horizontal, 12)
        .padding(.top, 2)
    }

    private func feedTab(_ label: String, _ order: FeedOrder) -> some View {
        let on = store.settings.feedOrder == order
        return Button { setOrder(order) } label: {
            VStack(spacing: 5) {
                Text(label).font(.system(size: 17, weight: on ? .bold : .semibold))
                    .foregroundStyle(on ? .white : .white.opacity(0.6))
                Capsule().fill(on ? Color.white : .clear).frame(width: 28, height: 3)
            }
        }
        .buttonStyle(.plain)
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
                if t < -height * 0.15 || predicted < -height * 0.45 { next = min(current + 1, entries.count - 1) }
                if t > height * 0.15 || predicted > height * 0.45 { next = max(current - 1, 0) }
                withAnimation(.spring(response: 0.36, dampingFraction: 0.92)) {
                    current = next
                    drag = 0
                }
            })
    }
}

private struct FeedPage: View {
    let entry: VerticalFeedView.Entry
    let isCurrent: Bool
    let topInset: CGFloat
    let bottomInset: CGFloat
    let dragGesture: AnyGesture<DragGesture.Value>
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var nav: AppNav
    @Environment(\.accent) private var accent
    @State private var heart = false
    @State private var showComments = false
    @State private var showOptions = false
    @State private var showCollections = false
    @State private var fillOverride: Bool?

    /// Portrait videos fill the screen like TikTok; landscape ones fit unless you switch.
    private var fill: Bool { fillOverride ?? (entry.item.aspect == 0 || entry.item.aspect < 0.9) }

    var body: some View {
        let post = store.post(entry.postId)
        ZStack {
            Color.black
            Group {
                if isCurrent && player.currentId == entry.item.id {
                    VideoSurface(player: player.player, gravity: fill ? .resizeAspectFill : .resizeAspect)
                } else {
                    VaultImage(key: entry.item.thumbKey, contentMode: fill ? .fill : .fit, background: .black)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { like() }
            .onTapGesture { if isCurrent { player.toggle() } }

            if isCurrent, let err = player.error, player.currentId == entry.item.id {
                Text(err).font(.subheadline).foregroundStyle(.white).multilineTextAlignment(.center).padding(30)
                    .allowsHitTesting(false)
            } else if isCurrent && player.isBuffering {
                ProgressView().tint(.white).allowsHitTesting(false)
            } else if isCurrent && !player.isPlaying && player.currentId == entry.item.id {
                Image(systemName: "play.fill").font(.system(size: 54)).foregroundStyle(.white.opacity(0.75))
                    .shadow(color: .black.opacity(0.4), radius: 8)
                    .allowsHitTesting(false)
            }
            if heart {
                Image(systemName: "heart.fill").font(.system(size: 110)).foregroundStyle(accent)
                    .shadow(color: .black.opacity(0.3), radius: 10)
                    .transition(.scale.combined(with: .opacity))
                    .allowsHitTesting(false)
            }

            if let post {
                VStack(spacing: 0) {
                    Spacer()
                    HStack(alignment: .bottom, spacing: 12) {
                        caption(post)
                        Spacer(minLength: 0)
                        actionColumn(post)
                    }
                    .padding(.leading, 14).padding(.trailing, 8)
                    ScrubBar(item: entry.item, isCurrent: isCurrent)
                        .padding(.horizontal, 8)
                        .padding(.top, 6)
                }
                .padding(.bottom, bottomInset)
            }
        }
        .gesture(dragGesture)
        .sheet(isPresented: $showComments) { CommentsSheet(postId: entry.postId) }
        .sheet(isPresented: $showCollections) { CollectionPickerSheet(postIds: [entry.postId]) }
        .sheet(isPresented: $showOptions) {
            FeedOptionsSheet(postId: entry.postId, fill: Binding(get: { fill }, set: { fillOverride = $0 }))
        }
    }

    private func caption(_ post: Post) -> some View {
        let s = store.settings
        return VStack(alignment: .leading, spacing: 6) {
            Text(s.displayName.isEmpty ? s.atHandle : s.displayName)
                .font(.system(size: 16, weight: .bold))
            if s.showTitles, !post.title.isEmpty {
                Text(post.title).font(.system(size: 15)).lineLimit(3)
            }
            let tags = store.tags(of: post)
            if !tags.isEmpty {
                Text(tags.map { "#\($0.name)" }.joined(separator: " ")).font(.system(size: 15, weight: .semibold)).lineLimit(1)
            }
            HStack(spacing: 6) {
                Image(systemName: "music.note").font(.system(size: 12, weight: .bold))
                Text("Original audio · \(s.atHandle)").font(.system(size: 13)).lineLimit(1)
            }
            .opacity(0.9)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.55), radius: 3, x: 0, y: 1)
        .padding(.bottom, 4)
    }

    private func actionColumn(_ post: Post) -> some View {
        let s = store.settings
        return VStack(spacing: 18) {
            Button { nav.select(.profile) } label: {
                ProfileAvatar(size: 50)
            }
            .buttonStyle(.plain)
            .padding(.bottom, 4)
            columnButton(post.liked ? "heart.fill" : "heart",
                         s.showInteractionCounts ? (store.shownLikes(post).map(Format.count) ?? (post.liked ? "Liked" : "Like")) : nil,
                         tint: post.liked ? accent : .white) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.5)) { store.toggleLike(post.id) }
            }
            columnButton("ellipsis.bubble.fill", s.showInteractionCounts ? Format.count(store.shownComments(post)) : nil) { showComments = true }
            columnButton("rectangle.stack.fill.badge.plus", "Add") { showCollections = true }
            columnButton("ellipsis", nil) { showOptions = true }
        }
        .shadow(color: .black.opacity(0.45), radius: 4, x: 0, y: 1)
    }

    private func columnButton(_ icon: String, _ label: String?, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 30, weight: .semibold)).foregroundStyle(tint)
                    .frame(width: 48, height: 40)
                if let label { Text(label).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func like() {
        if let p = store.post(entry.postId), !p.liked { store.toggleLike(p.id) }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) { heart = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { withAnimation(.easeOut) { heart = false } }
    }
}

/// Thin TikTok-style progress line; drag along it to scrub.
private struct ScrubBar: View {
    let item: MediaItem
    let isCurrent: Bool
    @EnvironmentObject private var player: PlayerController
    @State private var dragging = false
    @State private var value: Double = 0

    var body: some View {
        let active = isCurrent && player.currentId == item.id
        let duration = active && player.duration > 0 ? player.duration : Double(item.durationMs) / 1000
        let position = dragging ? value : (active ? player.position : 0)
        let frac = duration > 0 ? min(max(position / duration, 0), 1) : 0
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.28)).frame(height: dragging ? 6 : 2.5)
                Capsule().fill(.white.opacity(0.95)).frame(width: max(0, g.size.width * frac), height: dragging ? 6 : 2.5)
                if dragging {
                    Circle().fill(.white).frame(width: 14, height: 14).offset(x: g.size.width * frac - 7)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    guard active else { return }
                    dragging = true
                    value = min(max(v.location.x / max(g.size.width, 1), 0), 1) * duration
                }
                .onEnded { _ in
                    guard active else { return }
                    player.seek(to: value)
                    dragging = false
                })
        }
        .frame(height: 24)
        .overlay(alignment: .top) {
            if dragging {
                Text("\(Format.duration(Int64(position * 1000))) / \(Format.duration(Int64(duration * 1000)))")
                    .font(.system(size: 22, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 4)
                    .offset(y: -44)
            }
        }
        .animation(.easeOut(duration: 0.15), value: dragging)
    }
}

/// The "…" sheet in Vertical: speed, framing, loop and post actions.
private struct FeedOptionsSheet: View {
    let postId: String
    @Binding var fill: Bool
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var nav: AppNav
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent
    @State private var confirmDelete = false
    private let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Playback speed").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.dim)
            HStack(spacing: 6) {
                ForEach(speeds, id: \.self) { s in
                    Chip(text: s == 1 ? "1×" : "\(String(format: "%g", s))×", selected: player.rate == s) { player.setRate(s) }
                }
            }
            HStack(spacing: 10) {
                option(fill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", fill ? "Fit" : "Fill") { fill.toggle() }
                option("repeat", player.looping ? "Loop on" : "Loop off", on: player.looping) { player.setLooping(!player.looping) }
                option(player.muted ? "speaker.slash" : "speaker.wave.2", player.muted ? "Muted" : "Sound") { player.setMuted(!player.muted) }
            }
            HStack(spacing: 10) {
                option("play.rectangle", "Open post") { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { nav.push(.viewer(postId)) } }
                option("pencil", "Edit") { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { nav.push(.editor(postId)) } }
                option("trash", "Delete", tint: Theme.danger) { confirmDelete = true }
            }
        }
        .padding(22)
        .presentationDetents([.height(330)])
        .glassSheetBackground()
        .confirmationDialog("Delete this post?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                dismiss()
                store.deletePosts([postId])
                store.notify("Post deleted")
            }
        } message: {
            Text("This removes the encrypted copy inside Only Us. Your original photos and videos are not touched.")
        }
    }

    private func option(_ icon: String, _ label: String, on: Bool = false, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 20))
                Text(label).font(.caption.weight(.semibold))
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: 66)
            .background(on ? accent.opacity(0.25) : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
