import SwiftUI

// MARK: - Headers

/// Top bar for pushed screens: back button, title, optional trailing content.
struct ScreenHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(spacing: 12) {
            GlassIconButton(systemImage: "chevron.left", size: 40) { dismiss() }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.title3.weight(.heavy)).foregroundStyle(.white).lineLimit(1)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(Theme.dim) }
            }
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }
}

extension ScreenHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = { EmptyView() }
    }
}

/// Dark background used by every screen.
struct ScreenBackground: View {
    @EnvironmentObject private var store: LibraryStore
    var body: some View {
        (store.settings.theme == .black ? Color.black : Color(white: 0.04)).ignoresSafeArea()
    }
}

// MARK: - Cards

struct PostBadges: View {
    let post: Post
    var trending = false
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.accent) private var accent

    var body: some View {
        if store.settings.showBadges {
            HStack(spacing: 6) {
                if trending { badge("Trending", "flame.fill", accent) }
                if Discovery.isNew(post) { badge("New", nil, Color(white: 0.15)) }
            }
        }
    }

    private func badge(_ t: String, _ icon: String?, _ c: Color) -> some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.system(size: 10, weight: .bold)) }
            Text(t).font(.caption2.weight(.heavy))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(c.opacity(0.85), in: Capsule())
    }
}

/// Bottom-right media pill: duration for videos, item count for sets.
struct PostMediaPill: View {
    let post: Post
    var body: some View {
        switch post.kind {
        case .video:
            MediaPill(text: Format.duration(post.totalDurationMs), systemImage: "play.fill")
        case .photo:
            MediaPill(text: "Photo", systemImage: "photo")
        case .photoSet, .mixed:
            MediaPill(text: "\(post.items.count)", systemImage: "square.stack")
        }
    }
}

/// Large 16:9 card with a glass info panel tinted by the cover.
struct MediaCard: View {
    let post: Post
    var trending = false
    var onOpen: () -> Void
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.accent) private var accent
    @State private var showComments = false
    @State private var showActions = false

    var body: some View {
        let s = store.settings
        VStack(spacing: 0) {
            Button(action: onOpen) {
                ZStack {
                    VaultImage(key: post.coverKey)
                    VStack {
                        HStack { PostBadges(post: post, trending: trending); Spacer() }
                        Spacer()
                        HStack(alignment: .bottom) {
                            if let v = post.inProgressVideo, v.durationMs > 0 {
                                ProgressBarThin(value: Double(v.playbackPosMs) / Double(v.durationMs))
                                    .frame(width: 80)
                            }
                            Spacer()
                            PostMediaPill(post: post)
                        }
                    }
                    .padding(12)
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(alignment: .top, spacing: 12) {
                ProfileAvatar(size: 42)
                VStack(alignment: .leading, spacing: 4) {
                    if s.showTitles, !post.title.isEmpty {
                        Text(post.title).font(.headline).foregroundStyle(.white).lineLimit(2)
                    }
                    Text(meta(s)).font(.caption).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                    HStack(spacing: 2) {
                        EngagementButton(systemImage: post.liked ? "heart.fill" : "heart",
                                         label: s.showInteractionCounts ? store.shownLikes(post).map(Format.count) : nil,
                                         tint: post.liked ? accent : .white, active: post.liked) {
                            store.toggleLike(post.id)
                        }
                        EngagementButton(systemImage: "bubble.left",
                                         label: s.showInteractionCounts ? countLabel(store.shownComments(post)) : nil) {
                            showComments = true
                        }
                        Spacer()
                        EngagementButton(systemImage: "ellipsis") { showActions = true }
                    }
                    .padding(.leading, -8)
                }
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GlassBackground(ambientKey: post.coverKey, cornerRadius: 0, ambientOpacity: 0.7))
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 0.75))
        .sheet(isPresented: $showComments) { CommentsSheet(postId: post.id) }
        .postActions(post, isPresented: $showActions)
    }

    private func meta(_ s: AppSettings) -> String {
        var parts = [s.atHandle]
        if s.showViewCounts { parts.append(Format.views(store.shownViews(post))) }
        parts.append(Format.relative(post.createdAt))
        return parts.joined(separator: " · ")
    }

    private func countLabel(_ n: Int) -> String? { n > 0 ? Format.count(n) : nil }
}

/// Small card for grids and rows: cover with title underneath.
struct CompactCard: View {
    let post: Post
    var aspect: CGFloat = 16 / 9
    var onOpen: () -> Void
    @EnvironmentObject private var store: LibraryStore
    @State private var showActions = false

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    VaultImage(key: post.coverKey)
                    VStack {
                        HStack {
                            Spacer()
                            if post.liked { Image(systemName: "heart.fill").font(.caption).foregroundStyle(.white).padding(6) }
                        }
                        Spacer()
                        HStack(alignment: .bottom) {
                            if let v = post.inProgressVideo, v.durationMs > 0 {
                                ProgressBarThin(value: Double(v.playbackPosMs) / Double(v.durationMs))
                            }
                            Spacer()
                            PostMediaPill(post: post).scaleEffect(0.9, anchor: .bottomTrailing)
                        }
                        .padding(6)
                    }
                }
                .aspectRatio(aspect, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                if store.settings.showTitles {
                    Text(post.title.isEmpty ? Format.date(post.createdAt) : post.title)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                    if store.settings.showViewCounts {
                        Text("\(Format.views(store.shownViews(post))) · \(Format.relative(post.createdAt))")
                            .font(.caption2).foregroundStyle(Theme.dim).lineLimit(1)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { store.toggleLike(post.id) } label: { Label(post.liked ? "Unlike" : "Like", systemImage: post.liked ? "heart.slash" : "heart") }
            Button { showActions = true } label: { Label("More…", systemImage: "ellipsis.circle") }
        }
        .postActions(post, isPresented: $showActions)
    }
}

struct ProgressBarThin: View {
    let value: Double
    @Environment(\.accent) private var accent
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.3))
                Capsule().fill(accent).frame(width: g.size.width * min(max(value, 0), 1))
            }
        }
        .frame(height: 3)
    }
}

/// Lays out posts according to the card size setting.
struct PostFeed: View {
    let posts: [Post]
    var trending: Set<String> = []
    let open: (Post) -> Void
    @EnvironmentObject private var store: LibraryStore

    var body: some View {
        switch store.settings.cardSize {
        case .large, .medium:
            LazyVStack(spacing: store.settings.cardSize == .large ? 22 : 16) {
                ForEach(posts) { p in
                    MediaCard(post: p, trending: trending.contains(p.id)) { open(p) }
                        .padding(.horizontal, store.settings.cardSize == .large ? 12 : 22)
                }
            }
        case .small:
            PostGrid(posts: posts, open: open)
        }
    }
}

struct PostGrid: View {
    let posts: [Post]
    var columns = 2
    let open: (Post) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns), spacing: 16) {
            ForEach(posts) { p in CompactCard(post: p) { open(p) } }
        }
        .padding(.horizontal, 14)
    }
}

// MARK: - Post actions (more menu)

struct PostActionsModifier: ViewModifier {
    let post: Post
    @Binding var isPresented: Bool
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var nav: AppNav
    @State private var showCollections = false
    @State private var confirmDelete = false

    func body(content: Content) -> some View {
        content
            .confirmationDialog(post.title.isEmpty ? "Post" : post.title, isPresented: $isPresented, titleVisibility: .visible) {
                Button(post.liked ? "Unlike" : "Like") { store.toggleLike(post.id) }
                Button("Add to collection") { showCollections = true }
                Button("Edit post") { nav.push(.editor(post.id)) }
                Button("Delete post", role: .destructive) { confirmDelete = true }
            }
            .confirmationDialog("Delete this post?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    store.deletePosts([post.id])
                    store.notify("Post deleted")
                }
            } message: {
                Text("This removes the encrypted copy inside Only Us. Your original photos and videos are not touched.")
            }
            .sheet(isPresented: $showCollections) {
                CollectionPickerSheet(postIds: [post.id])
            }
    }
}

extension View {
    func postActions(_ post: Post, isPresented: Binding<Bool>) -> some View {
        modifier(PostActionsModifier(post: post, isPresented: isPresented))
    }
}

// MARK: - Collections picker

struct CollectionPickerSheet: View {
    let postIds: [String]
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("New collection", text: $newName)
                            .submitLabel(.done)
                            .onSubmit(create)
                        Button("Create", action: create)
                            .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                Section("Collections") {
                    if store.doc.collections.isEmpty {
                        Text("No collections yet").foregroundStyle(Theme.dim)
                    }
                    ForEach(store.doc.collections) { c in
                        let all = postIds.allSatisfy { id in store.post(id)?.collectionIds.contains(c.id) ?? false }
                        Button {
                            if all { store.removeFromCollection(c.id, postIds) } else { store.addToCollection(c.id, postIds) }
                        } label: {
                            HStack {
                                Text(c.name).foregroundStyle(.white)
                                Spacer()
                                Image(systemName: all ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(all ? accent : Theme.dim)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(postIds.count > 1 ? "Add \(postIds.count) posts" : "Add to collection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .glassSheetBackground()
    }

    private func create() {
        if store.createCollection(newName, adding: postIds) != nil {
            newName = ""
        }
    }
}

// MARK: - Fields

struct GlassSearchField: View {
    let placeholder: String
    @Binding var text: String
    var autofocus = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.dim)
            TextField(placeholder, text: $text)
                .focused($focused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(.white)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.dim) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .glass(radius: 16)
        .onAppear { if autofocus { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { focused = true } } }
    }
}

/// Editable list of tag/category names with suggestions from existing labels.
struct LabelTokenField: View {
    let title: String
    let kind: LabelKind
    @Binding var names: [String]
    @EnvironmentObject private var store: LibraryStore
    @State private var input = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(Theme.dim)
            if !names.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(names, id: \.self) { n in
                        HStack(spacing: 4) {
                            Text(n)
                            Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                        }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Color.white.opacity(0.1), in: Capsule())
                        .onTapGesture { names.removeAll { $0 == n } }
                    }
                }
            }
            TextField("Add \(kind == .tag ? "tags" : "categories"), separated by commas", text: $input)
                .textInputAutocapitalization(.never)
                .submitLabel(.done)
                .onSubmit(commit)
                .onChange(of: input) { v in if v.hasSuffix(",") { commit() } }
            let suggestions = store.labels(kind).map(\.name).filter { n in
                !names.contains { $0.caseInsensitiveCompare(n) == .orderedSame } &&
                (input.isEmpty || n.localizedCaseInsensitiveContains(input.trimmingCharacters(in: .whitespaces)))
            }.prefix(12)
            if !suggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(suggestions), id: \.self) { n in
                            Chip(text: "+ \(n)") { names.append(n); input = "" }
                        }
                    }
                }
            }
        }
    }

    private func commit() {
        let parts = input.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for p in parts where !names.contains(where: { $0.caseInsensitiveCompare(p) == .orderedSame }) { names.append(p) }
        input = ""
    }
}

/// Simple wrapping layout for chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing
            rowH = max(rowH, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, maxW), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}

/// Tappable tag/category chips that open the label's page.
struct LabelChips: View {
    let labels: [VaultLabel]
    @EnvironmentObject private var nav: AppNav

    var body: some View {
        if !labels.isEmpty {
            FlowLayout(spacing: 6) {
                ForEach(labels) { l in
                    Button { nav.push(.label(l.id)) } label: {
                        Text(l.kind == .tag ? "#\(l.name)" : l.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(.horizontal, 11).padding(.vertical, 6)
                            .background(Color.white.opacity(0.09), in: Capsule())
                            .overlay(Capsule().strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// Glass row used in settings-like lists.
struct NavRow: View {
    let icon: String
    let title: String
    var detail: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 17)).frame(width: 26)
                Text(title).font(.body.weight(.medium))
                Spacer()
                if let detail { Text(detail).font(.subheadline).foregroundStyle(Theme.dim) }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.dim)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
