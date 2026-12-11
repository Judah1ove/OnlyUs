import SwiftUI

/// Full-screen vertical video feed (videos only). Swipe up and down between videos.
/// Three looks, chosen in Settings or the "…" sheet:
///  - X style (default): just the video; tap to show the controls, caption and actions.
///  - TT style: actions in a column on the right, caption bottom-left.
///  - Reddit style: community header, caption and controls on the video, vote bar underneath.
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
    @State private var chrome = false
    @State private var fillOverrides: [String: Bool] = [:]
    @State private var optionsFor: Entry?

    private var isRoot: Bool { title == nil }
    private var style: VerticalStyle { store.settings.verticalStyle }

    var body: some View {
        GeometryReader { outer in
            let insets = outer.safeAreaInsets
            let navVisible = isRoot && !(style == .x && !chrome)
            let bottomInset = insets.bottom + (navVisible ? 80 : 10)
            ZStack(alignment: .top) {
                Color.black.ignoresSafeArea()
                if entries.isEmpty {
                    EmptyStateView(title: "No videos yet",
                                   message: "Vertical plays your videos full screen, one after another. Add some videos to get started.",
                                   actionTitle: isRoot ? "Add media" : nil) { nav.showAdd = true }
                        .frame(maxHeight: .infinity)
                } else {
                    let h = outer.size.height + insets.top + insets.bottom
                    ZStack(alignment: .top) {
                        ForEach(visibleIndices, id: \.self) { i in
                            let e = entries[i]
                            FeedPage(entry: e, isCurrent: i == current, style: style,
                                     topInset: insets.top, bottomInset: bottomInset,
                                     chrome: $chrome,
                                     fill: fillOverrides[e.id] ?? defaultFill(e.item),
                                     header: { header(entry: e) },
                                     onOptions: { optionsFor = e },
                                     dragGesture: pageDrag(height: h))
                                .frame(width: outer.size.width, height: h)
                                .offset(y: CGFloat(i - current) * h + drag)
                        }
                    }
                    .frame(width: outer.size.width, height: h, alignment: .top)
                    .clipped()
                    .ignoresSafeArea()
                }
                if entries.isEmpty, !isRoot {
                    HStack { backButton; Spacer() }.padding(.horizontal, 12)
                }
            }
        }
        .onAppear {
            player.claim(token)
            if !built { rebuild(keepCurrent: false); built = true } else { playCurrent() }
            updateImmersive()
        }
        .onDisappear {
            player.release(token)
            nav.immersive = false
        }
        .onChange(of: current) { _ in playCurrent() }
        .onChange(of: chrome) { _ in updateImmersive() }
        .onChange(of: store.settings.verticalStyle) { _ in updateImmersive() }
        .onChange(of: store.posts.count) { _ in rebuild(keepCurrent: true) }
        .sheet(item: $optionsFor) { e in
            FeedOptionsSheet(postId: e.postId, fill: Binding(get: { fillOverrides[e.id] ?? defaultFill(e.item) },
                                                             set: { fillOverrides[e.id] = $0 }),
                             onOrderChange: { rebuild(keepCurrent: false) })
        }
    }

    private func defaultFill(_ item: MediaItem) -> Bool { item.aspect == 0 || item.aspect < 0.9 }

    private func updateImmersive() {
        nav.immersive = isRoot && style == .x && !chrome && !entries.isEmpty
    }

    private var visibleIndices: [Int] {
        guard !entries.isEmpty else { return [] }
        return Array(max(0, current - 1)...min(entries.count - 1, current + 1))
    }

    private var backButton: some View {
        Button { dismiss() } label: {
            Image(systemName: style == .reddit ? "xmark" : "chevron.left")
                .font(.system(size: UIScale.s(17), weight: .semibold)).foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("feed.back")
    }

    /// Top row shared by the styles: back or For You/Latest, and the options button.
    @ViewBuilder private func header(entry: Entry) -> some View {
        ZStack {
            if style == .reddit {
                let community = store.post(entry.postId).flatMap { store.categories(of: $0).first?.name } ?? "OnlyUs"
                HStack(spacing: 6) {
                    OUMonogram(height: 12)
                    Text("r/\(community.replacingOccurrences(of: " ", with: ""))").font(.system(size: UIScale.s(16), weight: .bold))
                }
                .foregroundStyle(.white)
            } else if isRoot {
                HStack(spacing: 20) {
                    feedTab("For You", .forYou)
                    feedTab("Latest", .latest)
                }
            } else if let title {
                Text(title).font(.system(size: UIScale.s(16), weight: .bold)).foregroundStyle(.white).lineLimit(1)
                    .padding(.horizontal, 60)
            }
            HStack {
                if !isRoot { backButton }
                Spacer()
                Button { optionsFor = entry } label: {
                    Image(systemName: "ellipsis").font(.system(size: UIScale.s(16), weight: .bold)).foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("feed.options")
            }
        }
        .shadow(color: .black.opacity(0.35), radius: 3)
    }

    private func feedTab(_ label: String, _ order: FeedOrder) -> some View {
        let on = store.settings.feedOrder == order
        return Button { setOrder(order) } label: {
            VStack(spacing: 4) {
                Text(label).font(.system(size: UIScale.s(15), weight: on ? .bold : .semibold))
                    .foregroundStyle(on ? .white : .white.opacity(0.6))
                Capsule().fill(on ? Color.white : .clear).frame(width: 22, height: 2.5)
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
        updateImmersive()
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

// MARK: - Page

private struct FeedPage<Header: View>: View {
    let entry: VerticalFeedView.Entry
    let isCurrent: Bool
    let style: VerticalStyle
    let topInset: CGFloat
    let bottomInset: CGFloat
    @Binding var chrome: Bool
    let fill: Bool
    @ViewBuilder let header: () -> Header
    let onOptions: () -> Void
    let dragGesture: AnyGesture<DragGesture.Value>

    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var nav: AppNav
    @Environment(\.accent) private var accent
    @State private var heart = false

    private var active: Bool { isCurrent && player.currentId == entry.item.id }

    var body: some View {
        let post = store.post(entry.postId)
        Group {
            if style == .reddit {
                VStack(spacing: 0) {
                    videoLayer
                        .overlay { if let post { redditOverlay(post) } }
                    if let post { redditBar(post).padding(.bottom, bottomInset) }
                }
            } else {
                videoLayer
                    .overlay {
                        if let post {
                            if style == .tt { ttOverlay(post) } else if chrome { xOverlay(post).transition(.opacity) }
                        }
                    }
            }
        }
        .background(Color.black)
        .gesture(dragGesture)
    }

    // MARK: Video

    private var videoLayer: some View {
        ZStack {
            Color.black
            Group {
                if active {
                    VideoSurface(player: player.player, gravity: fill ? .resizeAspectFill : .resizeAspect)
                } else {
                    VaultImage(key: entry.item.thumbKey, contentMode: fill ? .fill : .fit, background: .black)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { like() }
            .onTapGesture {
                guard isCurrent else { return }
                if style == .x {
                    withAnimation(.easeOut(duration: 0.18)) { chrome.toggle() }
                } else {
                    player.toggle()
                }
            }

            if active, let err = player.error {
                Text(err).font(.subheadline).foregroundStyle(.white).multilineTextAlignment(.center).padding(30)
                    .allowsHitTesting(false)
            } else if isCurrent && player.isBuffering {
                ProgressView().tint(.white).allowsHitTesting(false)
            } else if active && !player.isPlaying && style != .x {
                Image(systemName: "play.fill").font(.system(size: UIScale.s(50))).foregroundStyle(.white.opacity(0.75))
                    .shadow(color: .black.opacity(0.4), radius: 8)
                    .allowsHitTesting(false)
            }
            if heart {
                Image(systemName: "heart.fill").font(.system(size: UIScale.s(96))).foregroundStyle(accent)
                    .shadow(color: .black.opacity(0.3), radius: 10)
                    .transition(.scale.combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: X style

    private func xOverlay(_ post: Post) -> some View {
        let s = store.settings
        return VStack(alignment: .leading, spacing: 0) {
            header().padding(.horizontal, 12).padding(.top, topInset + 4)
            Spacer()
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ProfileAvatar(size: 38)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(s.displayName.isEmpty ? "Only Us" : s.displayName).font(.system(size: UIScale.s(15), weight: .bold))
                        Text(s.atHandle).font(.system(size: UIScale.s(13))).foregroundStyle(.white.opacity(0.7))
                    }
                }
                captionText(post, size: 15).lineLimit(3)
                HStack(spacing: 8) {
                    pill("bubble.left", Format.count(store.shownComments(post))) { nav.showComments(post.id) }
                    if s.showViewCounts {
                        pill("chart.bar", Format.count(store.shownViews(post)), action: nil)
                    }
                    pill(post.liked ? "heart.fill" : "heart", store.shownLikes(post).map(Format.count) ?? "",
                         tint: post.liked ? accent : .white) { store.toggleLike(post.id) }
                    pill(store.isSaved(post.id) ? "bookmark.fill" : "bookmark", nil) { store.toggleSaved(post.id) }
                }
                ScrubBar(item: entry.item, active: active, knob: false)
                HStack(spacing: 18) {
                    controlIcon(player.isPlaying && active ? "pause.fill" : "play.fill", size: 20) { player.toggle() }
                    controlIcon("gobackward.10") { player.seek(by: -10) }
                    controlIcon("goforward.10") { player.seek(by: 10) }
                    Text("-" + Format.duration(Int64(max(0, duration - (active ? player.position : 0)) * 1000)))
                        .font(.system(size: UIScale.s(14)).monospacedDigit()).foregroundStyle(.white.opacity(0.8))
                    Spacer()
                    Button { cycleSpeed() } label: {
                        Text(speedLabel).font(.system(size: UIScale.s(15), weight: .bold)).foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    controlIcon(player.muted ? "speaker.slash" : "speaker.wave.2") { player.setMuted(!player.muted) }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, bottomInset)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.45), radius: 3, x: 0, y: 1)
    }

    private func pill(_ icon: String, _ label: String?, tint: Color = .white, action: (() -> Void)?) -> some View {
        let content = HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: UIScale.s(15), weight: .semibold)).foregroundStyle(tint)
            if let label, !label.isEmpty { Text(label).font(.system(size: UIScale.s(14), weight: .semibold)) }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12).frame(height: 34)
        .background(Capsule().fill(.ultraThinMaterial).overlay(Capsule().fill(Color.black.opacity(0.25))))
        return Group {
            if let action {
                Button(action: action) { content }.buttonStyle(.plain)
            } else {
                content
            }
        }
    }

    private func controlIcon(_ icon: String, size: CGFloat = 17, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: UIScale.s(size), weight: .semibold)).foregroundStyle(.white)
                .frame(width: 28, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: TT style

    private func ttOverlay(_ post: Post) -> some View {
        let s = store.settings
        return VStack(spacing: 0) {
            header().padding(.horizontal, 12).padding(.top, topInset + 2)
            Spacer()
            HStack(alignment: .bottom, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(s.displayName.isEmpty ? s.atHandle : s.displayName).font(.system(size: UIScale.s(14), weight: .bold))
                    captionText(post, size: 13).lineLimit(3)
                    HStack(spacing: 5) {
                        Image(systemName: "music.note").font(.system(size: UIScale.s(10), weight: .bold))
                        Text("Original audio · \(s.atHandle)").font(.system(size: UIScale.s(12))).lineLimit(1)
                    }
                    .opacity(0.9)
                }
                Spacer(minLength: 0)
                VStack(spacing: 14) {
                    Button { nav.select(.profile) } label: { ProfileAvatar(size: 40) }.buttonStyle(.plain)
                    ttButton(post.liked ? "heart.fill" : "heart", store.shownLikes(post).map(Format.count) ?? (post.liked ? "Liked" : "Like"),
                             tint: post.liked ? accent : .white) {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.5)) { store.toggleLike(post.id) }
                    }
                    ttButton("ellipsis.bubble.fill", Format.count(store.shownComments(post))) { nav.showComments(post.id) }
                    ttButton(store.isSaved(post.id) ? "bookmark.fill" : "bookmark", store.isSaved(post.id) ? "Saved" : "Save",
                             tint: store.isSaved(post.id) ? Color.yellow : .white) { store.toggleSaved(post.id) }
                    ttButton(player.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", nil) { player.setMuted(!player.muted) }
                }
            }
            .padding(.leading, 12).padding(.trailing, 6)
            ScrubBar(item: entry.item, active: active, knob: false)
                .padding(.horizontal, 6).padding(.top, 4)
                .padding(.bottom, bottomInset - 6)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.5), radius: 3, x: 0, y: 1)
    }

    private func ttButton(_ icon: String, _ label: String?, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: UIScale.s(24), weight: .semibold)).foregroundStyle(tint)
                    .frame(width: 40, height: 32)
                if let label { Text(label).font(.system(size: UIScale.s(11), weight: .semibold)).foregroundStyle(.white) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Reddit style

    private func redditOverlay(_ post: Post) -> some View {
        let s = store.settings
        return VStack(alignment: .leading, spacing: 0) {
            header().padding(.horizontal, 12).padding(.top, topInset + 2)
            Spacer()
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ProfileAvatar(size: 26)
                    Text("u/\(s.atHandle.dropFirst())").font(.system(size: UIScale.s(14), weight: .semibold))
                    Text("· \(Format.relative(post.createdAt))").font(.system(size: UIScale.s(13))).foregroundStyle(.white.opacity(0.7))
                }
                if !post.title.isEmpty || (s.verticalShowTags && !store.tags(of: post).isEmpty) {
                    captionText(post, size: 16).lineLimit(3)
                }
                HStack(spacing: 12) {
                    controlIcon(player.isPlaying && active ? "pause.fill" : "play.fill", size: 20) { player.toggle() }
                    ScrubBar(item: entry.item, active: active, knob: true)
                    Text(Format.duration(Int64(max(0, duration - (active ? player.position : 0)) * 1000)))
                        .font(.system(size: UIScale.s(14)).monospacedDigit())
                    controlIcon(player.muted ? "speaker.slash.fill" : "speaker.wave.2.fill") { player.setMuted(!player.muted) }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.5), radius: 3, x: 0, y: 1)
    }

    private func redditBar(_ post: Post) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                Button { if !post.liked { store.toggleLike(post.id) } } label: {
                    Image(systemName: post.liked ? "arrow.up.circle.fill" : "arrow.up").font(.system(size: UIScale.s(17), weight: .semibold))
                        .foregroundStyle(post.liked ? accent : .white).frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                Text(Format.count(Engagement.upvotes(post))).font(.system(size: UIScale.s(14), weight: .semibold))
                Rectangle().fill(.white.opacity(0.2)).frame(width: 1, height: 18).padding(.horizontal, 8)
                Button { if post.liked { store.toggleLike(post.id) } } label: {
                    Image(systemName: "arrow.down").font(.system(size: UIScale.s(17), weight: .semibold)).frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 6)
            .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1))
            Button { nav.showComments(post.id) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "bubble.left").font(.system(size: UIScale.s(16), weight: .semibold))
                    Text(Format.count(store.shownComments(post))).font(.system(size: UIScale.s(14), weight: .semibold))
                }
                .padding(.horizontal, 14).frame(height: 36)
                .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1))
            }
            .buttonStyle(.plain)
            Spacer()
            Button { store.toggleSaved(post.id) } label: {
                Image(systemName: store.isSaved(post.id) ? "bookmark.fill" : "bookmark").font(.system(size: UIScale.s(16), weight: .semibold))
                    .frame(width: 40, height: 36)
                    .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12).padding(.top, 10)
    }

    // MARK: Shared

    private var duration: Double {
        active && player.duration > 0 ? player.duration : Double(entry.item.durationMs) / 1000
    }

    private var speedLabel: String { player.rate == 1 ? "1x" : "\(String(format: "%g", player.rate))x" }

    private func cycleSpeed() {
        let speeds: [Float] = [1, 1.25, 1.5, 2, 0.5, 0.75]
        let i = speeds.firstIndex(of: player.rate) ?? 0
        player.setRate(speeds[(i + 1) % speeds.count])
    }

    private func captionText(_ post: Post, size: CGFloat) -> Text {
        let s = store.settings
        let tags = s.verticalShowTags ? store.tags(of: post).map { "#\($0.name)" }.joined(separator: " ") : ""
        var t = Text(s.showTitles ? post.title : "").font(.system(size: UIScale.s(size)))
        if !tags.isEmpty {
            t = t + Text((s.showTitles && !post.title.isEmpty ? " " : "") + tags).font(.system(size: UIScale.s(size), weight: .semibold)).foregroundColor(accent)
        }
        return t
    }

    private func like() {
        if let p = store.post(entry.postId), !p.liked { store.toggleLike(p.id) }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) { heart = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { withAnimation(.easeOut) { heart = false } }
    }
}

/// Thin progress line; drag along it to scrub.
private struct ScrubBar: View {
    let item: MediaItem
    let active: Bool
    var knob = false
    @EnvironmentObject private var player: PlayerController
    @State private var dragging = false
    @State private var value: Double = 0

    var body: some View {
        let duration = active && player.duration > 0 ? player.duration : Double(item.durationMs) / 1000
        let position = dragging ? value : (active ? player.position : 0)
        let frac = duration > 0 ? min(max(position / duration, 0), 1) : 0
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.28)).frame(height: dragging ? 6 : 3)
                Capsule().fill(.white.opacity(0.95)).frame(width: max(0, g.size.width * frac), height: dragging ? 6 : 3)
                if dragging || knob {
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
                    .font(.system(size: UIScale.s(20), weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 4)
                    .fixedSize()
                    .offset(y: -40)
            }
        }
        .animation(.easeOut(duration: 0.15), value: dragging)
    }
}

/// The "…" sheet in Vertical: style, order, speed, framing, loop and post actions.
private struct FeedOptionsSheet: View {
    let postId: String
    @Binding var fill: Bool
    let onOrderChange: () -> Void
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var nav: AppNav
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent
    private let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                label("Style")
                HStack(spacing: 6) {
                    ForEach(VerticalStyle.allCases, id: \.self) { st in
                        Chip(text: st.title, selected: store.settings.verticalStyle == st) { store.updateSettings { $0.verticalStyle = st } }
                    }
                }
                label("Order")
                HStack(spacing: 6) {
                    Chip(text: "For You", selected: store.settings.feedOrder == .forYou) { store.updateSettings { $0.feedOrder = .forYou }; onOrderChange() }
                    Chip(text: "Latest", selected: store.settings.feedOrder == .latest) { store.updateSettings { $0.feedOrder = .latest }; onOrderChange() }
                }
                label("Playback speed")
                HStack(spacing: 6) {
                    ForEach(speeds, id: \.self) { s in
                        Chip(text: s == 1 ? "1×" : "\(String(format: "%g", s))×", selected: player.rate == s) { player.setRate(s) }
                    }
                }
                Toggle("Show tags on videos", isOn: Binding(get: { store.settings.verticalShowTags },
                                                            set: { v in store.updateSettings { $0.verticalShowTags = v } }))
                    .font(.subheadline.weight(.semibold))
                HStack(spacing: 10) {
                    option(fill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", fill ? "Fit" : "Fill") { fill.toggle() }
                    option("repeat", player.looping ? "Loop on" : "Loop off", on: player.looping) { player.setLooping(!player.looping) }
                    option(player.muted ? "speaker.slash" : "speaker.wave.2", player.muted ? "Muted" : "Sound") { player.setMuted(!player.muted) }
                }
                HStack(spacing: 10) {
                    option("play.rectangle", "Open post") { go(.viewer(postId)) }
                    option("pencil", "Edit") { go(.editor(postId)) }
                    option("trash", "Delete", tint: Theme.danger) {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { nav.deleteFor = PostRef(id: postId) }
                    }
                }
            }
            .padding(22)
        }
        .presentationDetents([.medium, .large])
        .glassSheetBackground()
    }

    private func go(_ r: Route) {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { nav.push(r) }
    }

    private func label(_ t: String) -> some View {
        Text(t).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.dim)
    }

    private func option(_ icon: String, _ label: String, on: Bool = false, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: UIScale.s(20)))
                Text(label).font(.caption.weight(.semibold))
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: 66)
            .background(on ? accent.opacity(0.25) : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
