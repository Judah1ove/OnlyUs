import Foundation
import SwiftUI
import UIKit

/**
 Single source of truth. The whole library (except media files) is one encrypted JSON document,
 saved after every change on a background queue. The previous version is kept as a backup,
 and nothing is ever deleted when loading fails.
 */
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var doc = LibraryDocument()
    @Published var message: String?

    let vault: Vault
    let images: ImageCache
    let sessionSeed = UInt64.random(in: 1...UInt64.max)

    private let saveQueue = DispatchQueue(label: "onlyus.save", qos: .utility)
    private var saveScheduled = false

    init(vault: Vault) throws {
        self.vault = vault
        self.images = ImageCache(vault: vault)
        doc = try LibraryStore.load(vault: vault)
        migratePacks()
        cleanPartials()
    }

    private static func load(vault: Vault) throws -> LibraryDocument {
        let fm = FileManager.default
        guard fm.fileExists(atPath: vault.libraryURL.path) else { return LibraryDocument() }
        do {
            let data = try vault.open(try Data(contentsOf: vault.libraryURL), aad: "library")
            return try JSONDecoder.vault.decode(LibraryDocument.self, from: data)
        } catch {
            // Try the previous good copy; never overwrite or delete anything here.
            if fm.fileExists(atPath: vault.libraryBackupURL.path),
               let data = try? vault.open(try Data(contentsOf: vault.libraryBackupURL), aad: "library"),
               let doc = try? JSONDecoder.vault.decode(LibraryDocument.self, from: data) {
                return doc
            }
            throw error
        }
    }

    /// Older saved pack lists: mark the built-in classic packs and add packs added since.
    private func migratePacks() {
        guard var packs = doc.commentPacks else { return }
        var changed = false
        for i in packs.indices where packs[i].style == nil && packs[i].id.hasPrefix("builtin-") {
            packs[i].style = "classic"
            changed = true
        }
        for b in CommentPacks.builtIn {
            if let i = packs.firstIndex(where: { $0.id == b.id }) {
                // Fill in built-in comments added since; never remove anything you wrote.
                let missing = b.comments.filter { !packs[i].comments.contains($0) }
                if b.style == "explicit", !missing.isEmpty { packs[i].comments += missing; changed = true }
            } else {
                packs.append(b)
                changed = true
            }
        }
        if changed { doc.commentPacks = packs }
    }

    private func cleanPartials() {
        let fm = FileManager.default
        for dir in [vault.mediaDir, vault.thumbDir, vault.coverDir] {
            for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "part" {
                try? fm.removeItem(at: f)
            }
        }
    }

    // MARK: Persistence

    private func mutate(_ change: (inout LibraryDocument) -> Void) {
        var d = doc
        change(&d)
        doc = d
        scheduleSave()
    }

    private func scheduleSave() {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }
            self.saveScheduled = false
            let snapshot = self.doc
            let vault = self.vault
            self.saveQueue.async {
                do {
                    let json = try JSONEncoder.vault.encode(snapshot)
                    let sealed = try vault.seal(json, aad: "library")
                    let fm = FileManager.default
                    if fm.fileExists(atPath: vault.libraryURL.path) {
                        try? fm.removeItem(at: vault.libraryBackupURL)
                        try? fm.copyItem(at: vault.libraryURL, to: vault.libraryBackupURL)
                    }
                    try Vault.atomicWrite(sealed, to: vault.libraryURL)
                } catch {
                    Task { @MainActor in self.notify("Couldn't save changes: \(error.localizedDescription)") }
                }
            }
        }
    }

    func notify(_ text: String) { message = text }

    // MARK: Lookups

    var posts: [Post] { doc.posts }
    var settings: AppSettings { doc.settings }
    func post(_ id: String) -> Post? { doc.posts.first { $0.id == id } }
    func label(_ id: String) -> VaultLabel? { doc.labels.first { $0.id == id } }
    func tags(of p: Post) -> [VaultLabel] { p.tagIds.compactMap(label) }
    func categories(of p: Post) -> [VaultLabel] { p.categoryIds.compactMap(label) }
    func comments(_ postId: String) -> [Comment] { doc.comments[postId] ?? [] }
    func commentCount(_ postId: String) -> Int { doc.comments[postId]?.count ?? 0 }
    func mediaItem(_ id: String) -> MediaItem? {
        for p in doc.posts { if let m = p.items.first(where: { $0.id == id }) { return m } }
        return nil
    }

    private func updatePost(_ id: String, _ change: (inout Post) -> Void) {
        mutate { d in
            if let i = d.posts.firstIndex(where: { $0.id == id }) { change(&d.posts[i]) }
        }
    }

    // MARK: Posts

    func addPosts(_ new: [Post]) {
        mutate { $0.posts.insert(contentsOf: new, at: 0) }
    }

    func appendItems(_ items: [MediaItem], to postId: String) {
        updatePost(postId) { $0.items.append(contentsOf: items) }
    }

    func toggleLike(_ id: String) {
        guard let p = post(id) else { return }
        setLiked([id], !p.liked)
    }

    func setLiked(_ ids: Set<String>, _ liked: Bool) {
        let now = Date()
        mutate { d in
            for i in d.posts.indices where ids.contains(d.posts[i].id) {
                d.posts[i].liked = liked
                d.posts[i].likedAt = liked ? now : nil
            }
        }
    }

    func setLiked(_ ids: [String], _ liked: Bool) { setLiked(Set(ids), liked) }

    func recordView(_ id: String) {
        let keep = doc.settings.recordHistory
        let now = Date()
        mutate { d in
            if let i = d.posts.firstIndex(where: { $0.id == id }) {
                d.posts[i].viewCount += 1
                if keep { d.posts[i].lastViewedAt = now }
            }
            if keep {
                d.history.insert(HistoryEntry(postId: id, viewedAt: now), at: 0)
                if d.history.count > 2000 { d.history.removeLast(d.history.count - 2000) }
            }
        }
    }

    func savePlayback(mediaId: String, ms: Int64) {
        mutate { d in
            for i in d.posts.indices {
                if let j = d.posts[i].items.firstIndex(where: { $0.id == mediaId }) {
                    d.posts[i].items[j].playbackPosMs = ms
                    return
                }
            }
        }
    }

    func repairMedia(_ mediaId: String, durationMs: Int64, width: Int, height: Int) {
        mutate { d in
            for i in d.posts.indices {
                if let j = d.posts[i].items.firstIndex(where: { $0.id == mediaId }) {
                    if d.posts[i].items[j].durationMs <= 0 { d.posts[i].items[j].durationMs = durationMs }
                    if d.posts[i].items[j].width <= 0 { d.posts[i].items[j].width = width; d.posts[i].items[j].height = height }
                    return
                }
            }
        }
    }

    struct PostEdit {
        var title: String
        var description: String
        var tags: [String]
        var categories: [String]
        var collectionIds: Set<String>
        var liked: Bool
        var order: [String]
        var explicit: Bool = false
    }

    func savePost(_ id: String, _ e: PostEdit) {
        let tagIds = ensureLabels(e.tags, kind: .tag)
        let catIds = ensureLabels(e.categories, kind: .category)
        updatePost(id) { p in
            p.title = e.title.trimmingCharacters(in: .whitespacesAndNewlines)
            p.description = e.description.trimmingCharacters(in: .whitespacesAndNewlines)
            p.tagIds = tagIds
            p.categoryIds = catIds
            p.collectionIds = Array(e.collectionIds)
            if p.liked != e.liked { p.liked = e.liked; p.likedAt = e.liked ? Date() : nil }
            p.explicit = e.explicit ? true : nil
            let byId = Dictionary(uniqueKeysWithValues: p.items.map { ($0.id, $0) })
            let ordered = e.order.compactMap { byId[$0] }
            if ordered.count == p.items.count { p.items = ordered }
        }
    }

    /// Removes one item from a post and deletes only the app's own encrypted copy.
    func removeMedia(_ mediaId: String, from postId: String) {
        guard let p = post(postId), p.items.count > 1 else {
            notify("A post needs at least one item. Delete the post instead.")
            return
        }
        updatePost(postId) { $0.items.removeAll { $0.id == mediaId } }
        vault.deleteMedia(mediaId)
        images.invalidate(prefix: "thumb:\(mediaId)")
    }

    /// Deletes posts and their encrypted copies. Originals on the device are never touched.
    func deletePosts(_ ids: Set<String>) {
        let removed = doc.posts.filter { ids.contains($0.id) }
        mutate { d in
            d.posts.removeAll { ids.contains($0.id) }
            for id in ids { d.comments[id] = nil }
            d.history.removeAll { ids.contains($0.postId) }
        }
        for p in removed {
            for m in p.items { vault.deleteMedia(m.id) }
            try? FileManager.default.removeItem(at: vault.coverURL(p.id))
        }
    }

    // MARK: Labels

    func ensureLabels(_ names: [String], kind: LabelKind) -> [String] {
        var ids: [String] = []
        var d = doc
        var changed = false
        for raw in names {
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            if let existing = d.labels.first(where: { $0.kind == kind && $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                if !ids.contains(existing.id) { ids.append(existing.id) }
            } else {
                let l = VaultLabel(id: UUID().uuidString, kind: kind, name: name)
                d.labels.append(l)
                ids.append(l.id)
                changed = true
            }
        }
        if changed { doc = d; scheduleSave() }
        return ids
    }

    func labels(_ kind: LabelKind) -> [VaultLabel] {
        doc.labels.filter { $0.kind == kind }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func usage(of labelId: String) -> Int {
        doc.posts.filter { $0.tagIds.contains(labelId) || $0.categoryIds.contains(labelId) }.count
    }

    func createLabel(_ name: String, kind: LabelKind) { _ = ensureLabels([name], kind: kind) }

    func renameLabel(_ id: String, to name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, let l = label(id) else { return }
        if let clash = doc.labels.first(where: { $0.id != id && $0.kind == l.kind && $0.name.caseInsensitiveCompare(n) == .orderedSame }) {
            // Merge into the existing label with that name.
            mutate { d in
                for i in d.posts.indices {
                    func merge(_ arr: inout [String]) {
                        if arr.contains(id) { arr.removeAll { $0 == id }; if !arr.contains(clash.id) { arr.append(clash.id) } }
                    }
                    merge(&d.posts[i].tagIds)
                    merge(&d.posts[i].categoryIds)
                }
                d.labels.removeAll { $0.id == id }
            }
        } else {
            mutate { d in if let i = d.labels.firstIndex(where: { $0.id == id }) { d.labels[i].name = n } }
        }
    }

    func deleteLabel(_ id: String) {
        mutate { d in
            d.labels.removeAll { $0.id == id }
            for i in d.posts.indices {
                d.posts[i].tagIds.removeAll { $0 == id }
                d.posts[i].categoryIds.removeAll { $0 == id }
            }
        }
    }

    /// Bulk edits never touch titles or descriptions.
    func bulkAddLabels(_ postIds: Set<String>, names: [String], kind: LabelKind) {
        let ids = ensureLabels(names, kind: kind)
        mutate { d in
            for i in d.posts.indices where postIds.contains(d.posts[i].id) {
                for l in ids {
                    if kind == .tag { if !d.posts[i].tagIds.contains(l) { d.posts[i].tagIds.append(l) } }
                    else if !d.posts[i].categoryIds.contains(l) { d.posts[i].categoryIds.append(l) }
                }
            }
        }
    }

    func bulkRemoveLabels(_ postIds: Set<String>, labelIds: Set<String>) {
        mutate { d in
            for i in d.posts.indices where postIds.contains(d.posts[i].id) {
                d.posts[i].tagIds.removeAll { labelIds.contains($0) }
                d.posts[i].categoryIds.removeAll { labelIds.contains($0) }
            }
        }
    }

    // MARK: Collections

    @discardableResult
    func createCollection(_ name: String, adding postIds: [String] = []) -> String? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return nil }
        let c = PostCollection(id: UUID().uuidString, name: n, createdAt: Date())
        mutate { d in
            d.collections.append(c)
            for i in d.posts.indices where postIds.contains(d.posts[i].id) { d.posts[i].collectionIds.append(c.id) }
        }
        return c.id
    }

    func renameCollection(_ id: String, to name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        mutate { d in if let i = d.collections.firstIndex(where: { $0.id == id }) { d.collections[i].name = n } }
    }

    /// Deletes only the collection; its posts stay in the library.
    func deleteCollection(_ id: String) {
        mutate { d in
            d.collections.removeAll { $0.id == id }
            for i in d.posts.indices { d.posts[i].collectionIds.removeAll { $0 == id } }
        }
    }

    func moveCollection(from: IndexSet, to: Int) {
        mutate { $0.collections.move(fromOffsets: from, toOffset: to) }
    }

    func addToCollection(_ cid: String, _ postIds: [String]) {
        mutate { d in
            for i in d.posts.indices where postIds.contains(d.posts[i].id) && !d.posts[i].collectionIds.contains(cid) {
                d.posts[i].collectionIds.append(cid)
            }
        }
    }

    func removeFromCollection(_ cid: String, _ postIds: [String]) {
        mutate { d in
            for i in d.posts.indices where postIds.contains(d.posts[i].id) { d.posts[i].collectionIds.removeAll { $0 == cid } }
        }
    }

    // MARK: Comments

    func addComment(_ postId: String, _ body: String) {
        let t = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        mutate { $0.comments[postId, default: []].append(Comment(id: UUID().uuidString, body: t, createdAt: Date(), editedAt: nil)) }
    }

    func editComment(_ postId: String, _ id: String, _ body: String) {
        let t = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        mutate { d in
            if let i = d.comments[postId]?.firstIndex(where: { $0.id == id }) {
                d.comments[postId]?[i].body = t
                d.comments[postId]?[i].editedAt = Date()
            }
        }
    }

    func deleteComment(_ postId: String, _ id: String) {
        mutate { $0.comments[postId]?.removeAll { $0.id == id } }
    }

    // MARK: Title presets

    func addPreset(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        mutate { $0.presets.append(TitlePreset(id: UUID().uuidString, text: t)) }
    }

    func updatePreset(_ id: String, _ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        mutate { d in if let i = d.presets.firstIndex(where: { $0.id == id }) { d.presets[i].text = t } }
    }

    func deletePreset(_ id: String) { mutate { $0.presets.removeAll { $0.id == id } } }
    func movePresets(from: IndexSet, to: Int) { mutate { $0.presets.move(fromOffsets: from, toOffset: to) } }
    func randomPreset() -> String? { doc.presets.randomElement()?.text }

    // MARK: Settings & resets

    func updateSettings(_ change: (inout AppSettings) -> Void) { mutate { change(&$0.settings) } }

    func clearHistory() {
        mutate { d in
            d.history.removeAll()
            for i in d.posts.indices { d.posts[i].lastViewedAt = nil }
        }
    }

    func resetViewCounts() { mutate { d in for i in d.posts.indices { d.posts[i].viewCount = 0 } } }
    func clearPlaybackPositions() {
        mutate { d in for i in d.posts.indices { for j in d.posts[i].items.indices { d.posts[i].items[j].playbackPosMs = 0 } } }
    }
    func clearLikes() { mutate { d in for i in d.posts.indices { d.posts[i].liked = false; d.posts[i].likedAt = nil } } }
    func clearComments() { mutate { $0.comments = [:] } }

    // MARK: Simulated engagement (your own edits)

    func addComment(_ postId: String, _ body: String, author: String?, likes: Int? = nil, colorIndex: Int? = nil, date: Date = Date()) {
        let t = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let c = Comment(id: UUID().uuidString, body: t, createdAt: date, editedAt: nil,
                        author: author, likes: likes, colorIndex: colorIndex)
        mutate { $0.comments[postId, default: []].append(c) }
    }

    func setCommentLikes(_ postId: String, _ id: String, _ likes: Int) {
        mutate { d in
            if let i = d.comments[postId]?.firstIndex(where: { $0.id == id }) { d.comments[postId]?[i].likes = max(0, likes) }
        }
    }

    func setFakeCommentLikes(_ fakeId: String, _ likes: Int) {
        mutate { d in
            var m = d.fakeCommentLikes ?? [:]
            m[fakeId] = max(0, likes)
            d.fakeCommentLikes = m
        }
    }

    func hideFakeComment(_ fakeId: String) {
        mutate { d in
            var h = d.hiddenFakeComments ?? []
            if !h.contains(fakeId) { h.append(fakeId) }
            d.hiddenFakeComments = h
        }
    }

    /// Editing a random comment turns it into one of your saved comments (same name, likes and time).
    func replaceFakeComment(_ postId: String, _ fake: Engagement.FakeComment, with text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        hideFakeComment(fake.id)
        addComment(postId, t, author: fake.user, likes: fake.likes, colorIndex: fake.colorIndex, date: fake.date)
    }

    func setExplicit(_ ids: Set<String>, _ on: Bool) {
        mutate { d in for i in d.posts.indices where ids.contains(d.posts[i].id) { d.posts[i].explicit = on ? true : nil } }
    }

    func setEngagement(_ postId: String, likes: Int?, views: Int?, comments: Int?) {
        updatePost(postId) { p in
            p.likeCount = likes.map { max(0, $0) }
            p.viewOverride = views.map { max(0, $0) }
            p.commentTotal = comments.map { max(0, $0) }
        }
    }

    var commentPacks: [CommentPack] { doc.commentPacks ?? CommentPacks.builtIn }

    func saveCommentPack(_ pack: CommentPack) {
        mutate { d in
            var packs = d.commentPacks ?? CommentPacks.builtIn
            if let i = packs.firstIndex(where: { $0.id == pack.id }) { packs[i] = pack } else { packs.append(pack) }
            d.commentPacks = packs
        }
    }

    func deleteCommentPack(_ id: String) {
        mutate { d in
            var packs = d.commentPacks ?? CommentPacks.builtIn
            packs.removeAll { $0.id == id }
            d.commentPacks = packs
        }
    }

    func restoreBuiltInPacks() {
        mutate { d in
            var packs = d.commentPacks ?? []
            for b in CommentPacks.builtIn where !packs.contains(where: { $0.id == b.id }) {
                packs.append(b)
            }
            d.commentPacks = packs
        }
    }

    /// Bookmark-style save: keeps posts in a collection called "Saved".
    func isSaved(_ postId: String) -> Bool {
        guard let c = doc.collections.first(where: { $0.name == "Saved" }) else { return false }
        return post(postId)?.collectionIds.contains(c.id) ?? false
    }

    func toggleSaved(_ postId: String) {
        if let c = doc.collections.first(where: { $0.name == "Saved" }) {
            if isSaved(postId) { removeFromCollection(c.id, [postId]) } else { addToCollection(c.id, [postId]) }
        } else {
            _ = createCollection("Saved", adding: [postId])
        }
    }

    // MARK: Covers & profile images

    func setCover(_ postId: String, jpeg: Data) {
        do {
            try vault.writeBlob(jpeg, to: vault.coverURL(postId), aad: "cover:\(postId)")
            images.invalidate(prefix: "cover:\(postId)")
            updatePost(postId) { $0.coverVersion = Int(Date().timeIntervalSince1970 * 1000) % Int(Int32.max) }
        } catch {
            notify("Couldn't save the cover")
        }
    }

    func resetCover(_ postId: String) {
        try? FileManager.default.removeItem(at: vault.coverURL(postId))
        images.invalidate(prefix: "cover:\(postId)")
        updatePost(postId) { $0.coverVersion = 0 }
    }

    func setProfileImage(avatar: Bool, jpeg: Data?) {
        let url = avatar ? vault.avatarURL() : vault.bannerURL()
        do {
            if let jpeg {
                try vault.writeBlob(jpeg, to: url, aad: avatar ? "profile:avatar" : "profile:banner")
            } else {
                try? FileManager.default.removeItem(at: url)
            }
            images.invalidate(prefix: avatar ? "avatar" : "banner")
            let v = jpeg == nil ? 0 : Int(Date().timeIntervalSince1970) % Int(Int32.max)
            updateSettings { s in if avatar { s.avatarVersion = v } else { s.bannerVersion = v } }
        } catch {
            notify("That image couldn't be used")
        }
    }

    // MARK: Storage

    struct StorageStats { var posts = 0; var videos = 0; var photos = 0; var media: Int64 = 0; var thumbs: Int64 = 0; var temp: Int64 = 0 }

    func storageStats() async -> StorageStats {
        let vault = self.vault
        let all = doc.posts
        return await Task.detached {
            func size(_ dir: URL) -> Int64 {
                let fm = FileManager.default
                guard let e = fm.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
                var total: Int64 = 0
                for case let url as URL in e { total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
                return total
            }
            var s = StorageStats()
            s.posts = all.count
            s.videos = all.reduce(0) { $0 + $1.items.filter { $0.isVideo }.count }
            s.photos = all.reduce(0) { $0 + $1.items.filter { !$0.isVideo }.count }
            s.media = size(vault.mediaDir)
            s.thumbs = size(vault.thumbDir) + size(vault.coverDir)
            s.temp = size(FileManager.default.temporaryDirectory)
            return s
        }.value
    }

    /// Only temporary files and decoded images in memory. Never imported content.
    func clearTemporary() {
        let fm = FileManager.default
        for f in (try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil)) ?? [] {
            try? fm.removeItem(at: f)
        }
        images.clear()
    }
}

extension JSONEncoder {
    static var vault: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .millisecondsSince1970
        return e
    }
}

extension JSONDecoder {
    static var vault: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .millisecondsSince1970
        return d
    }
}
