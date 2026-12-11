import SwiftUI
import PhotosUI

/// Library management: browse everything, select many, and edit in bulk.
/// Bulk actions never change titles or descriptions.
struct LibraryView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var nav: AppNav
    @Environment(\.accent) private var accent
    @State private var query = ""
    @State private var filter = 0
    @State private var sort: SortMode = .recent
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var bulkSheet: BulkSheet?
    @State private var confirmDelete = false
    @State private var confirmExplicit = false

    enum BulkSheet: String, Identifiable { case addTags, addCategories, removeLabels, collections; var id: String { rawValue } }

    private var shown: [Post] {
        var list = store.posts
        switch filter {
        case 1: list = list.filter(\.hasVideo)
        case 2: list = list.filter { !$0.hasVideo }
        case 3: list = list.filter(\.liked)
        default: break
        }
        if !query.trimmingCharacters(in: .whitespaces).isEmpty {
            list = Discovery.search(list, query: query, store: store)
        }
        return Discovery.sort(list, sort, seed: store.sessionSeed)
    }

    var body: some View {
        let list = shown
        ZStack(alignment: .bottom) {
            ScreenBackground()
            VStack(spacing: 10) {
                ScreenHeader(title: "Library", subtitle: "\(store.posts.count) posts") {
                    Button(selecting ? "Done" : "Select") {
                        withAnimation { selecting.toggle(); if !selecting { selected.removeAll() } }
                    }
                    .font(.headline)
                    .foregroundStyle(.white)
                }
                GlassSearchField(placeholder: "Search your library", text: $query).padding(.horizontal, 16)
                HStack {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(["All", "Videos", "Photos", "Liked"].enumerated()), id: \.offset) { i, t in
                                Chip(text: t, selected: filter == i) { filter = i }
                            }
                        }
                    }
                    Menu {
                        Picker("Sort", selection: $sort) { ForEach(SortMode.allCases) { Text($0.rawValue).tag($0) } }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down").font(.system(size: UIScale.s(15), weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 38, height: 38).glass(radius: 12)
                    }
                }
                .padding(.horizontal, 16)
                if selecting {
                    HStack {
                        Text("\(selected.count) selected").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        Spacer()
                        Button(selected.count == list.count && !list.isEmpty ? "Select none" : "Select all") {
                            if selected.count == list.count { selected.removeAll() } else { selected = Set(list.map(\.id)) }
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                    .padding(.horizontal, 18)
                }

                if list.isEmpty {
                    Spacer()
                    EmptyStateView(title: store.posts.isEmpty ? "Your library is empty" : "No matches",
                                   message: store.posts.isEmpty ? "Add photos and videos to start." : "Try a different search or filter.")
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(list) { p in row(p) }
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, selecting ? 150 : 40)
                    }
                }
            }
            if selecting && !selected.isEmpty { bulkBar }
        }
        .sheet(item: $bulkSheet) { sheet in
            switch sheet {
            case .addTags: BulkLabelSheet(kind: .tag, postIds: selected)
            case .addCategories: BulkLabelSheet(kind: .category, postIds: selected)
            case .removeLabels: BulkRemoveLabelsSheet(postIds: selected)
            case .collections: CollectionPickerSheet(postIds: Array(selected))
            }
        }
        .confirmationDialog("18+ for \(selected.count) post\(selected.count == 1 ? "" : "s")", isPresented: $confirmExplicit, titleVisibility: .visible) {
            Button("Mark as 18+") { store.setExplicit(selected, true); store.notify("Marked 18+") }
            Button("Remove 18+") { store.setExplicit(selected, false); store.notify("18+ removed") }
        }
        .confirmationDialog("Delete \(selected.count) post\(selected.count == 1 ? "" : "s")?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                let n = selected.count
                store.deletePosts(selected)
                selected.removeAll()
                store.notify("Deleted \(n) post\(n == 1 ? "" : "s")")
            }
        } message: {
            Text("This removes the encrypted copies inside Only Us. Your original photos and videos are not touched.")
        }
    }

    private func row(_ p: Post) -> some View {
        let isSel = selected.contains(p.id)
        return Button {
            if selecting {
                if isSel { selected.remove(p.id) } else { selected.insert(p.id) }
            } else {
                nav.push(.editor(p.id))
            }
        } label: {
            HStack(spacing: 12) {
                if selecting {
                    Image(systemName: isSel ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: UIScale.s(22)))
                        .foregroundStyle(isSel ? accent : Theme.dim)
                }
                ZStack(alignment: .bottomTrailing) {
                    VaultImage(key: p.coverKey)
                        .frame(width: 104, height: 60)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    PostMediaPill(post: p).scaleEffect(0.75, anchor: .bottomTrailing).padding(3)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.title.isEmpty ? "Untitled" : p.title)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(p.title.isEmpty ? Theme.dim : .white).lineLimit(1)
                    Text("\(Format.date(p.createdAt)) · \(Format.views(p.viewCount))").font(.caption).foregroundStyle(Theme.dim)
                    let labels = store.categories(of: p) + store.tags(of: p)
                    if !labels.isEmpty {
                        Text(labels.map(\.name).joined(separator: ", ")).font(.caption2).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if p.explicit == true { Text("18+").font(.caption2.weight(.heavy)).foregroundStyle(accent) }
                if p.liked { Image(systemName: "heart.fill").font(.caption).foregroundStyle(accent) }
            }
            .padding(8)
            .background(isSel ? accent.opacity(0.14) : Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { nav.push(.viewer(p.id)) } label: { Label("Open", systemImage: "play.rectangle") }
            Button { nav.push(.editor(p.id)) } label: { Label("Edit", systemImage: "pencil") }
            Button {
                withAnimation { selecting = true; selected.insert(p.id) }
            } label: { Label("Select", systemImage: "checkmark.circle") }
        }
    }

    private var bulkBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                bulkButton("heart", "Like") { store.setLiked(selected, true) }
                bulkButton("heart.slash", "Unlike") { store.setLiked(selected, false) }
                bulkButton("number", "Tags") { bulkSheet = .addTags }
                bulkButton("square.grid.2x2", "Categories") { bulkSheet = .addCategories }
            }
            HStack(spacing: 0) {
                bulkButton("tag.slash", "Remove labels") { bulkSheet = .removeLabels }
                bulkButton("rectangle.stack.badge.plus", "Collection") { bulkSheet = .collections }
                if store.settings.explicitMode {
                    bulkButton("flame", "18+") { confirmExplicit = true }
                }
                bulkButton("trash", "Delete", tint: Theme.danger) { confirmDelete = true }
            }
        }
        .padding(.vertical, 10).padding(.horizontal, 6)
        .glass(radius: 24)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func bulkButton(_ icon: String, _ label: String, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: UIScale.s(18)))
                Text(label).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct BulkLabelSheet: View {
    let kind: LabelKind
    let postIds: Set<String>
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var names: [String] = []

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabelTokenField(title: kind == .tag ? "Tags to add" : "Categories to add", kind: kind, names: $names)
                } footer: {
                    Text("Adds to \(postIds.count) post\(postIds.count == 1 ? "" : "s"). Existing tags, categories, titles and descriptions are kept.")
                }
                .listRowBackground(Color.white.opacity(0.06))
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(kind == .tag ? "Add tags" : "Add categories")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        store.bulkAddLabels(postIds, names: names, kind: kind)
                        store.notify("Updated \(postIds.count) post\(postIds.count == 1 ? "" : "s")")
                        dismiss()
                    }
                    .disabled(names.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .glassSheetBackground()
    }
}

struct BulkRemoveLabelsSheet: View {
    let postIds: Set<String>
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent
    @State private var chosen: Set<String> = []

    var body: some View {
        let used = Set(store.posts.filter { postIds.contains($0.id) }.flatMap { $0.tagIds + $0.categoryIds })
        let labels = store.doc.labels.filter { used.contains($0.id) }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        NavigationStack {
            List {
                if labels.isEmpty {
                    Text("The selected posts have no tags or categories.").foregroundStyle(Theme.dim)
                        .listRowBackground(Color.white.opacity(0.06))
                }
                ForEach(labels) { l in
                    Button {
                        if chosen.contains(l.id) { chosen.remove(l.id) } else { chosen.insert(l.id) }
                    } label: {
                        HStack {
                            Text(l.kind == .tag ? "#\(l.name)" : l.name).foregroundStyle(.white)
                            Text(l.kind == .tag ? "Tag" : "Category").font(.caption).foregroundStyle(Theme.dim)
                            Spacer()
                            Image(systemName: chosen.contains(l.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(chosen.contains(l.id) ? accent : Theme.dim)
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.06))
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Remove labels")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Remove") {
                        store.bulkRemoveLabels(postIds, labelIds: chosen)
                        store.notify("Updated \(postIds.count) post\(postIds.count == 1 ? "" : "s")")
                        dismiss()
                    }
                    .disabled(chosen.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .glassSheetBackground()
    }
}

// MARK: - Post editor

struct EditorView: View {
    let postId: String
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var importer: Importer
    @EnvironmentObject private var player: PlayerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent
    @State private var edit: LibraryStore.PostEdit?
    @State private var addItems: [PhotosPickerItem] = []
    @State private var coverItem: PhotosPickerItem?
    @State private var removeTarget: MediaItem?
    @State private var confirmDelete = false
    @State private var framePickerItem: MediaItem?
    @State private var likesText = ""
    @State private var viewsText = ""
    @State private var commentsText = ""

    var body: some View {
        ZStack {
            ScreenBackground()
            if let post = store.post(postId) {
                VStack(spacing: 0) {
                    ScreenHeader(title: "Edit post") {
                        Button("Save") { save() }.font(.headline).disabled(edit == nil)
                    }
                    if edit != nil { form(post) }
                }
            } else {
                VStack {
                    ScreenHeader(title: "Edit post")
                    EmptyStateView(title: "This post was deleted", message: "It's no longer in your library.")
                    Spacer()
                }
            }
        }
        .onAppear {
            guard edit == nil, let p = store.post(postId) else { return }
            edit = LibraryStore.PostEdit(title: p.title, description: p.description,
                                         tags: store.tags(of: p).map(\.name), categories: store.categories(of: p).map(\.name),
                                         collectionIds: Set(p.collectionIds), liked: p.liked, order: p.items.map(\.id),
                                         explicit: p.explicit ?? false)
            likesText = p.likeCount.map(String.init) ?? ""
            viewsText = p.viewOverride.map(String.init) ?? ""
            commentsText = p.commentTotal.map(String.init) ?? ""
        }
        .onChange(of: addItems) { items in
            guard !items.isEmpty else { return }
            importer.append(items.map { PickedSource.photos($0) }, to: postId)
            addItems = []
        }
        .onChange(of: store.post(postId)?.items.map(\.id) ?? []) { ids in
            // Keep the order list in step when items are added or removed.
            guard var e = edit else { return }
            let kept = e.order.filter { ids.contains($0) }
            e.order = kept + ids.filter { !kept.contains($0) }
            edit = e
        }
        .onChange(of: coverItem) { item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let img = ImageCache.downsample(data, maxPixel: 1600),
                   let jpeg = img.jpegData(compressionQuality: 0.88) {
                    store.setCover(postId, jpeg: jpeg)
                    store.notify("Cover updated")
                } else {
                    store.notify("That image couldn't be used")
                }
                coverItem = nil
            }
        }
        .sheet(item: $framePickerItem) { item in CoverFramePicker(postId: postId, item: item) }
        .confirmationDialog("Remove this item?", isPresented: Binding(get: { removeTarget != nil }, set: { if !$0 { removeTarget = nil } }), titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                if let m = removeTarget { store.removeMedia(m.id, from: postId) }
                removeTarget = nil
            }
        } message: {
            Text("Removes the encrypted copy from this post. Your original isn't touched.")
        }
        .confirmationDialog("Delete this post?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete post", role: .destructive) {
                store.deletePosts([postId])
                store.notify("Post deleted")
                dismiss()
            }
        } message: {
            Text("This removes the encrypted copy inside Only Us. Your original photos and videos are not touched.")
        }
    }

    private func binding<T>(_ kp: WritableKeyPath<LibraryStore.PostEdit, T>, _ fallback: T) -> Binding<T> {
        Binding(get: { edit?[keyPath: kp] ?? fallback }, set: { edit?[keyPath: kp] = $0 })
    }

    @ViewBuilder private func form(_ post: Post) -> some View {
        let byId = Dictionary(uniqueKeysWithValues: post.items.map { ($0.id, $0) })
        let order = (edit?.order ?? []).compactMap { byId[$0] }
        Form {
            Section {
                VaultImage(key: post.coverKey)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                if let v = post.videoItems.first {
                    Button { framePickerItem = v } label: { Label("Choose a frame from the video", systemImage: "film") }
                }
                PhotosPicker(selection: $coverItem, matching: .images) { Label("Import a cover image", systemImage: "photo") }
                if post.coverVersion > 0 {
                    Button("Use default cover", role: .destructive) { store.resetCover(postId) }
                }
            } header: { Text("Cover") }
            .listRowBackground(Color.white.opacity(0.06))

            Section("Details") {
                TextField("Title", text: binding(\.title, ""))
                if !store.doc.presets.isEmpty {
                    Menu {
                        ForEach(store.doc.presets) { p in
                            Button(p.text) {
                                edit?.title = TitleTemplates.resolve(p.text, index: 0, count: 1,
                                    type: post.items.count > 1 ? "Set" : (post.hasVideo ? "Video" : "Photo"),
                                    fileName: post.items.first?.originalName ?? "")
                            }
                        }
                    } label: { Label("Use a title preset", systemImage: "text.badge.star") }
                }
                TextField("Description", text: binding(\.description, ""), axis: .vertical).lineLimit(2...8)
                Toggle("Liked", isOn: binding(\.liked, false))
                if store.settings.explicitMode || (edit?.explicit ?? false) {
                    Toggle("18+ post", isOn: binding(\.explicit, false))
                }
            }
            .listRowBackground(Color.white.opacity(0.06))

            Section {
                LabelTokenField(title: "Tags", kind: .tag, names: binding(\.tags, []))
                LabelTokenField(title: "Categories", kind: .category, names: binding(\.categories, []))
            }
            .listRowBackground(Color.white.opacity(0.06))

            Section {
                numberField("Likes", $likesText, placeholder: Engagement.likes(withoutOverrides(post)))
                numberField("Views", $viewsText, placeholder: Engagement.views(withoutOverrides(post)))
                numberField("Comments", $commentsText, placeholder: store.commentCount(post.id) + Engagement.generatedCommentTotal(withoutOverrides(post)))
                if !(likesText.isEmpty && viewsText.isEmpty && commentsText.isEmpty) {
                    Button("Use random numbers") { likesText = ""; viewsText = ""; commentsText = "" }
                }
            } header: {
                Text("Engagement")
            } footer: {
                Text("Type your own numbers, or leave a field empty to use the random one shown in grey. Comment texts follow this post's tags; see Settings → Comment packs.")
            }
            .listRowBackground(Color.white.opacity(0.06))

            Section("Collections") {
                if store.doc.collections.isEmpty {
                    Text("No collections yet. Create one from your profile.").foregroundStyle(Theme.dim)
                }
                ForEach(store.doc.collections) { c in
                    let on = edit?.collectionIds.contains(c.id) ?? false
                    Button {
                        if on { edit?.collectionIds.remove(c.id) } else { edit?.collectionIds.insert(c.id) }
                    } label: {
                        HStack {
                            Text(c.name).foregroundStyle(.white)
                            Spacer()
                            Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? accent : Theme.dim)
                        }
                    }
                }
            }
            .listRowBackground(Color.white.opacity(0.06))

            Section {
                ForEach(order) { m in
                    HStack(spacing: 12) {
                        VaultImage(key: m.thumbKey).frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.isVideo ? "Video · \(Format.duration(m.durationMs))" : "Photo").font(.subheadline.weight(.semibold))
                            Text("\(m.originalName.isEmpty ? "Imported" : m.originalName) · \(Format.bytes(m.sizeBytes))")
                                .font(.caption).foregroundStyle(Theme.dim).lineLimit(1)
                        }
                        Spacer()
                        if order.count > 1 {
                            Button { removeTarget = m } label: { Image(systemName: "minus.circle").foregroundStyle(Theme.danger) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                .onMove { from, to in edit?.order.move(fromOffsets: from, toOffset: to) }
                PhotosPicker(selection: $addItems, maxSelectionCount: nil, selectionBehavior: .ordered, matching: .any(of: [.images, .videos])) {
                    Label("Add photos or videos", systemImage: "plus")
                }
                .disabled(importer.progress?.running == true)
            } header: {
                HStack {
                    Text("Items (\(order.count))")
                    Spacer()
                    if order.count > 1 { EditButton().font(.caption.weight(.semibold)) }
                }
            } footer: {
                Text("Drag to reorder. The first item is the default cover.")
            }
            .listRowBackground(Color.white.opacity(0.06))

            Section {
                Button("Delete post", role: .destructive) { confirmDelete = true }
            }
            .listRowBackground(Color.white.opacity(0.06))
        }
        .scrollContentBackground(.hidden)
    }

    private func withoutOverrides(_ p: Post) -> Post {
        var c = p
        c.likeCount = nil
        c.viewOverride = nil
        c.commentTotal = nil
        return c
    }

    private func numberField(_ title: String, _ text: Binding<String>, placeholder: Int) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(Format.count(placeholder), text: text)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 140)
        }
    }

    private func save() {
        guard let e = edit else { return }
        func num(_ s: String) -> Int? { let d = s.filter(\.isNumber); return d.isEmpty ? nil : Int(d) }
        store.setEngagement(postId, likes: num(likesText), views: num(viewsText), comments: num(commentsText))
        store.savePost(postId, e)
        store.notify("Saved")
        dismiss()
    }
}

/// Plays the video and grabs the frame on screen as the cover.
struct CoverFramePicker: View {
    let postId: String
    let item: MediaItem
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: PlayerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent
    @State private var token = UUID()

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                ZStack {
                    Color.black
                    VideoSurface(player: player.player)
                }
                .aspectRatio(item.aspect > 0 ? item.aspect : 16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                PlayerControlsBar(item: item, compact: true)
                Text("Scrub to the frame you want, then tap Use this frame.")
                    .font(.footnote).foregroundStyle(Theme.dim)
                Spacer()
            }
            .padding(16)
            .navigationTitle("Choose cover")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use this frame") {
                        if let jpeg = player.currentFrameJPEG() {
                            store.setCover(postId, jpeg: jpeg)
                            store.notify("Cover updated")
                            dismiss()
                        } else {
                            store.notify("Couldn't grab that frame. Play for a moment, then try again.")
                        }
                    }
                    .fontWeight(.bold)
                }
            }
        }
        .onAppear {
            player.claim(token)
            player.load(item, autoplay: false)
            player.attachFrameOutput()
        }
        .onDisappear { player.release(token) }
        .glassSheetBackground()
    }
}
