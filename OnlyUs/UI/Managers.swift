import SwiftUI

// MARK: - Lists of posts

struct CollectionView: View {
    let collectionId: String
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var nav: AppNav
    @State private var sort: SortMode = .recent
    @State private var showRename = false
    @State private var newName = ""
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let c = store.doc.collections.first { $0.id == collectionId }
        let posts = Discovery.sort(store.posts.filter { $0.collectionIds.contains(collectionId) }, sort, seed: store.sessionSeed)
        ZStack {
            ScreenBackground()
            VStack(spacing: 0) {
                ScreenHeader(title: c?.name ?? "Collection", subtitle: "\(posts.count) post\(posts.count == 1 ? "" : "s")") {
                    if c != nil {
                        Menu {
                            Picker("Sort", selection: $sort) { ForEach(SortMode.allCases) { Text($0.rawValue).tag($0) } }
                            Button { newName = c?.name ?? ""; showRename = true } label: { Label("Rename", systemImage: "pencil") }
                            Button(role: .destructive) { confirmDelete = true } label: { Label("Delete collection", systemImage: "trash") }
                        } label: {
                            Image(systemName: "ellipsis").font(.system(size: UIScale.s(17), weight: .semibold)).foregroundStyle(.white)
                                .frame(width: 40, height: 40).glass(radius: 20)
                        }
                    }
                }
                ScrollView {
                    if posts.contains(where: \.hasVideo) {
                        Button {
                            nav.push(.feed(title: c?.name ?? "Collection", ids: posts.filter(\.hasVideo).map(\.id), start: ""))
                        } label: {
                            Label("Play videos in Vertical", systemImage: "play.rectangle.on.rectangle")
                                .font(.subheadline.weight(.bold)).foregroundStyle(.white)
                                .frame(maxWidth: .infinity).padding(.vertical, 12)
                                .glass(radius: 16)
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 16).padding(.bottom, 14)
                    }
                    if posts.isEmpty {
                        EmptyStateView(title: "Empty collection", message: "Use the add-to-collection button on any post, or select posts in Library management.")
                    } else {
                        PostGrid(posts: posts) { nav.push(.viewer($0.id)) }
                    }
                }
            }
        }
        .alert("Rename collection", isPresented: $showRename) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { store.renameCollection(collectionId, to: newName) }
        }
        .confirmationDialog("Delete this collection?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete collection", role: .destructive) { store.deleteCollection(collectionId); dismiss() }
        } message: {
            Text("The posts stay in your library. Only the collection is removed.")
        }
    }
}

struct LabelPostsView: View {
    let labelId: String
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var nav: AppNav

    var body: some View {
        let l = store.label(labelId)
        let posts = Discovery.sort(store.posts.filter { $0.tagIds.contains(labelId) || $0.categoryIds.contains(labelId) }, .recent, seed: 0)
        ZStack {
            ScreenBackground()
            VStack(spacing: 0) {
                ScreenHeader(title: l.map { $0.kind == .tag ? "#\($0.name)" : $0.name } ?? "Label",
                             subtitle: "\(posts.count) post\(posts.count == 1 ? "" : "s")")
                ScrollView {
                    if posts.isEmpty {
                        EmptyStateView(title: "No posts", message: "Nothing uses this label right now.")
                    } else {
                        PostGrid(posts: posts) { nav.push(.viewer($0.id)) }.padding(.bottom, 30)
                    }
                }
            }
        }
    }
}

struct LikedView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var nav: AppNav

    var body: some View {
        let posts = Discovery.sort(store.posts.filter(\.liked), .liked, seed: 0)
        ZStack {
            ScreenBackground()
            VStack(spacing: 0) {
                ScreenHeader(title: "Liked", subtitle: "\(posts.count) post\(posts.count == 1 ? "" : "s")")
                ScrollView {
                    if posts.isEmpty {
                        EmptyStateView(title: "No likes yet", message: "Tap the heart on anything you love.")
                    } else {
                        PostGrid(posts: posts) { nav.push(.viewer($0.id)) }.padding(.bottom, 30)
                    }
                }
            }
        }
    }
}

struct HistoryView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var nav: AppNav
    @State private var confirmClear = false

    var body: some View {
        var seen = Set<String>()
        let entries = store.doc.history.sorted { $0.viewedAt > $1.viewedAt }.filter { seen.insert($0.postId).inserted }
        let items: [(HistoryEntry, Post)] = entries.compactMap { e in store.post(e.postId).map { (e, $0) } }
        return ZStack {
            ScreenBackground()
            VStack(spacing: 0) {
                ScreenHeader(title: "History") {
                    if !items.isEmpty {
                        Button("Clear") { confirmClear = true }.font(.headline).foregroundStyle(Theme.danger)
                    }
                }
                ScrollView {
                    if !store.settings.recordHistory {
                        Text("History is turned off in Settings.").font(.footnote).foregroundStyle(Theme.dim).padding(.bottom, 8)
                    }
                    if items.isEmpty {
                        EmptyStateView(title: "No history", message: "Posts you open will show up here.")
                    } else {
                        LazyVStack(spacing: 8) {
                            ForEach(items, id: \.1.id) { pair in
                                let e = pair.0
                                let p = pair.1
                                Button { nav.push(.viewer(p.id)) } label: {
                                    HStack(spacing: 12) {
                                        VaultImage(key: p.coverKey).frame(width: 104, height: 60)
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(p.title.isEmpty ? "Untitled" : p.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                                            Text("Viewed \(Format.relative(e.viewedAt))").font(.caption).foregroundStyle(Theme.dim)
                                        }
                                        Spacer()
                                    }
                                    .padding(8)
                                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 12).padding(.bottom, 30)
                    }
                }
            }
        }
        .confirmationDialog("Clear viewing history?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear history", role: .destructive) { store.clearHistory() }
        }
    }
}

// MARK: - Managers

struct TitleManagerView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var newText = ""
    @State private var editing: TitlePreset?
    @State private var editText = ""

    var body: some View {
        ZStack {
            ScreenBackground()
            VStack(spacing: 0) {
                ScreenHeader(title: "Title presets") {
                    if !store.doc.presets.isEmpty { EditButton().font(.headline).foregroundStyle(.white) }
                }
                List {
                    Section {
                        HStack {
                            TextField("New preset, e.g. Night in {n}", text: $newText).onSubmit(add)
                            Button("Add", action: add).disabled(newText.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    } footer: {
                        Text(TitleTemplates.placeholders.map { "\($0.0) \($0.1.lowercased())" }.joined(separator: " · "))
                    }
                    .listRowBackground(Color.white.opacity(0.06))

                    Section("Presets") {
                        if store.doc.presets.isEmpty {
                            Text("No presets yet").foregroundStyle(Theme.dim)
                        }
                        ForEach(store.doc.presets) { p in
                            Text(p.text)
                                .contentShape(Rectangle())
                                .onTapGesture { editing = p; editText = p.text }
                        }
                        .onDelete { idx in for i in idx { store.deletePreset(store.doc.presets[i].id) } }
                        .onMove { store.movePresets(from: $0, to: $1) }
                    }
                    .listRowBackground(Color.white.opacity(0.06))
                }
                .scrollContentBackground(.hidden)
            }
        }
        .alert("Edit preset", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("Preset", text: $editText)
            Button("Cancel", role: .cancel) { editing = nil }
            Button("Save") { if let e = editing { store.updatePreset(e.id, editText) }; editing = nil }
        }
    }

    private func add() {
        store.addPreset(newText)
        newText = ""
    }
}

struct LabelManagerView: View {
    let kind: LabelKind
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var nav: AppNav
    @State private var newName = ""
    @State private var renaming: VaultLabel?
    @State private var renameText = ""
    @State private var deleting: VaultLabel?

    private var noun: String { kind == .tag ? "tag" : "category" }

    var body: some View {
        ZStack {
            ScreenBackground()
            VStack(spacing: 0) {
                ScreenHeader(title: kind == .tag ? "Tags" : "Categories")
                List {
                    Section {
                        HStack {
                            TextField("New \(noun)", text: $newName).onSubmit(add)
                            Button("Add", action: add).disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.06))

                    Section {
                        let labels = store.labels(kind)
                        if labels.isEmpty { Text("No \(kind == .tag ? "tags" : "categories") yet").foregroundStyle(Theme.dim) }
                        ForEach(labels) { l in
                            Button { nav.push(.label(l.id)) } label: {
                                HStack {
                                    Text(kind == .tag ? "#\(l.name)" : l.name).foregroundStyle(.white)
                                    Spacer()
                                    Text("\(store.usage(of: l.id))").foregroundStyle(Theme.dim)
                                }
                            }
                            .swipeActions {
                                Button(role: .destructive) { deleting = l } label: { Label("Delete", systemImage: "trash") }
                                Button { renaming = l; renameText = l.name } label: { Label("Rename", systemImage: "pencil") }
                            }
                            .contextMenu {
                                Button { renaming = l; renameText = l.name } label: { Label("Rename", systemImage: "pencil") }
                                Button(role: .destructive) { deleting = l } label: { Label("Delete", systemImage: "trash") }
                            }
                        }
                    } footer: {
                        Text("Renaming to a name that already exists merges the two. Swipe for more options.")
                    }
                    .listRowBackground(Color.white.opacity(0.06))
                }
                .scrollContentBackground(.hidden)
            }
        }
        .alert("Rename \(noun)", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Save") { if let r = renaming { store.renameLabel(r.id, to: renameText) }; renaming = nil }
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete \(noun)", role: .destructive) { if let d = deleting { store.deleteLabel(d.id) }; deleting = nil }
        } message: {
            Text("It's removed from \(store.usage(of: deleting?.id ?? "")) post(s). The posts themselves stay.")
        }
    }

    private func add() {
        store.createLabel(newName, kind: kind)
        newName = ""
    }
}

struct CollectionManagerView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var nav: AppNav
    @State private var newName = ""
    @State private var renaming: PostCollection?
    @State private var renameText = ""
    @State private var deleting: PostCollection?

    var body: some View {
        ZStack {
            ScreenBackground()
            VStack(spacing: 0) {
                ScreenHeader(title: "Collections") {
                    if store.doc.collections.count > 1 { EditButton().font(.headline).foregroundStyle(.white) }
                }
                List {
                    Section {
                        HStack {
                            TextField("New collection", text: $newName).onSubmit(add)
                            Button("Create", action: add).disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.06))

                    Section {
                        if store.doc.collections.isEmpty { Text("No collections yet").foregroundStyle(Theme.dim) }
                        ForEach(store.doc.collections) { c in
                            let count = store.posts.filter { $0.collectionIds.contains(c.id) }.count
                            Button { nav.push(.collection(c.id)) } label: {
                                HStack {
                                    Text(c.name).foregroundStyle(.white)
                                    Spacer()
                                    Text("\(count)").foregroundStyle(Theme.dim)
                                }
                            }
                            .swipeActions {
                                Button(role: .destructive) { deleting = c } label: { Label("Delete", systemImage: "trash") }
                                Button { renaming = c; renameText = c.name } label: { Label("Rename", systemImage: "pencil") }
                            }
                            .contextMenu {
                                Button { renaming = c; renameText = c.name } label: { Label("Rename", systemImage: "pencil") }
                                Button(role: .destructive) { deleting = c } label: { Label("Delete", systemImage: "trash") }
                            }
                        }
                        .onMove { store.moveCollection(from: $0, to: $1) }
                    }
                    .listRowBackground(Color.white.opacity(0.06))
                }
                .scrollContentBackground(.hidden)
            }
        }
        .alert("Rename collection", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Save") { if let r = renaming { store.renameCollection(r.id, to: renameText) }; renaming = nil }
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete collection", role: .destructive) { if let d = deleting { store.deleteCollection(d.id) }; deleting = nil }
        } message: {
            Text("The posts stay in your library.")
        }
    }

    private func add() {
        _ = store.createCollection(newName)
        newName = ""
    }
}

// MARK: - Comment packs

struct CommentPacksView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var editing: CommentPack?
    @State private var deleting: CommentPack?
    @State private var showPaste = false

    var body: some View {
        ZStack {
            ScreenBackground()
            VStack(spacing: 0) {
                ScreenHeader(title: "Comment packs") {
                    Button {
                        editing = CommentPack(id: UUID().uuidString, tag: "", comments: [])
                    } label: {
                        Image(systemName: "plus").font(.system(size: UIScale.s(17), weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 40, height: 40).glass(radius: 20)
                    }
                    .buttonStyle(.plain)
                }
                List {
                    Section {
                        ForEach(store.commentPacks) { pack in
                            Button { editing = pack } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text("#\(pack.tag)").foregroundStyle(pack.enabled ? .white : Theme.dim)
                                            Text(pack.style == "slang" ? "Slang" : pack.style == "classic" ? "Classic" : pack.style == "explicit" ? "18+" : "Yours")
                                                .font(.caption2.weight(.bold)).foregroundStyle(Theme.dim)
                                                .padding(.horizontal, 6).padding(.vertical, 2)
                                                .background(Color.white.opacity(0.08), in: Capsule())
                                        }
                                        Text(pack.comments.first ?? "No comments yet").font(.caption).foregroundStyle(Theme.dim).lineLimit(1)
                                    }
                                    Spacer()
                                    Text("\(pack.comments.count)").foregroundStyle(Theme.dim)
                                }
                            }
                            .swipeActions {
                                Button(role: .destructive) { deleting = pack } label: { Label("Delete", systemImage: "trash") }
                            }
                        }
                    } footer: {
                        Text("When a post has one of these tags, its random comments come from that pack. Slang and Classic packs follow Settings → Comment style; packs you make are always used. Add your own tags and write the comments you want to see, one per line.")
                    }
                    .listRowBackground(Color.white.opacity(0.06))

                    Section {
                        Button("Paste packs from text") { showPaste = true }
                        Button("Restore built-in packs") { store.restoreBuiltInPacks() }
                    }
                    .listRowBackground(Color.white.opacity(0.06))
                }
                .scrollContentBackground(.hidden)
            }
        }
        .sheet(item: $editing) { pack in CommentPackEditor(pack: pack) }
        .sheet(isPresented: $showPaste) { PastePacksSheet() }
        .confirmationDialog("Delete #\(deleting?.tag ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete pack", role: .destructive) { if let d = deleting { store.deleteCommentPack(d.id) }; deleting = nil }
        }
    }
}

struct CommentPackEditor: View {
    let pack: CommentPack
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var tag = ""
    @State private var text = ""
    @State private var enabled = true
    @State private var explicit = false
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 2) {
                        Text("#").foregroundStyle(Theme.dim)
                        TextField("tag", text: $tag).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    Toggle("Use this pack", isOn: $enabled)
                    Toggle("Explicit pack (18+ only)", isOn: $explicit)
                } footer: {
                    Text("Posts tagged with this word get these comments. Explicit packs are only used while Explicit mode is on.")
                }
                .listRowBackground(Color.white.opacity(0.06))
                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: 260)
                        .scrollContentBackground(.hidden)
                } header: {
                    Text("Comments, one per line")
                }
                .listRowBackground(Color.white.opacity(0.06))
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(pack.tag.isEmpty ? "New pack" : "#\(pack.tag)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var p = pack
                        p.tag = tag.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
                        p.comments = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        p.enabled = enabled
                        if explicit { p.style = "explicit" } else if p.style == "explicit" { p.style = nil }
                        store.saveCommentPack(p)
                        dismiss()
                    }
                    .fontWeight(.bold)
                    .disabled(tag.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .glassSheetBackground()
        .onAppear {
            guard !loaded else { return }
            tag = pack.tag
            text = pack.comments.joined(separator: "\n")
            enabled = pack.enabled
            explicit = pack.style == "explicit"
            loaded = true
        }
    }
}

/// Bulk-add packs from text written anywhere (Notes, etc.):
///   #tag
///   comment one
///   comment two
///   #another tag
///   ...
struct PastePacksSheet: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var explicit = false

    private var parsed: [(String, [String])] {
        var out: [(String, [String])] = []
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") {
                let tag = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                if !tag.isEmpty { out.append((tag, [])) }
            } else if !line.isEmpty, !out.isEmpty {
                out[out.count - 1].1.append(line)
            }
        }
        return out.filter { !$0.1.isEmpty }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: 280)
                        .font(.system(.body, design: .monospaced))
                        .scrollContentBackground(.hidden)
                } header: {
                    Text("Paste your packs")
                } footer: {
                    Text("Start each pack with #tag on its own line, then one comment per line. A pack with a tag that already exists gets these comments added to it.")
                }
                .listRowBackground(Color.white.opacity(0.06))
                Section {
                    Toggle("Explicit packs (18+ only)", isOn: $explicit)
                    let p = parsed
                    Text(p.isEmpty ? "No packs found yet" : "\(p.count) pack\(p.count == 1 ? "" : "s"), \(p.reduce(0) { $0 + $1.1.count }) comments")
                        .foregroundStyle(Theme.dim)
                }
                .listRowBackground(Color.white.opacity(0.06))
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Paste packs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let style: String? = explicit ? "explicit" : nil
                        for (tag, comments) in parsed {
                            if var existing = store.commentPacks.first(where: {
                                Engagement.normalize($0.tag) == Engagement.normalize(tag) && $0.style == style
                            }) {
                                existing.comments += comments.filter { !existing.comments.contains($0) }
                                store.saveCommentPack(existing)
                            } else {
                                store.saveCommentPack(CommentPack(id: UUID().uuidString, tag: tag, comments: comments, style: style))
                            }
                        }
                        store.notify("Added \(parsed.count) pack\(parsed.count == 1 ? "" : "s")")
                        dismiss()
                    }
                    .fontWeight(.bold)
                    .disabled(parsed.isEmpty)
                }
            }
        }
        .glassSheetBackground()
    }
}
