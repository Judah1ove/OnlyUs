import Foundation
import SwiftUI
import PhotosUI
import AVFoundation
import UniformTypeIdentifiers
import ImageIO

/// Vault reference for the Transferable import closures (set once at launch).
enum ImportContext {
    nonisolated(unsafe) static var vault: Vault?
}

/**
 Turns a picked file into an encrypted vault item. Runs while the system still holds the picked
 file, reading it directly — no extra plaintext copy is made by Only Us.
 */
enum MediaProcessor {
    static func process(url: URL, isVideo: Bool, name: String, vault: Vault) async throws -> MediaItem {
        let id = UUID().uuidString
        let type = UTType(filenameExtension: url.pathExtension)?.identifier ?? (isVideo ? UTType.mpeg4Movie.identifier : UTType.jpeg.identifier)
        var width = 0, height = 0
        var duration: Int64 = 0
        var thumb: Data?

        if isVideo {
            let asset = AVURLAsset(url: url)
            if let d = try? await asset.load(.duration), d.isNumeric { duration = Int64(CMTimeGetSeconds(d) * 1000) }
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let size = try? await track.load(.naturalSize),
               let transform = try? await track.load(.preferredTransform) {
                let r = CGRect(origin: .zero, size: size).applying(transform)
                width = Int(abs(r.width)); height = Int(abs(r.height))
            }
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 720, height: 720)
            let at = CMTime(seconds: min(10, Double(duration) / 10_000), preferredTimescale: 600)
            if let cg = try? gen.copyCGImage(at: at, actualTime: nil) {
                thumb = UIImage(cgImage: cg).jpegData(compressionQuality: 0.85)
            }
        } else {
            if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
               let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
                width = (props[kCGImagePropertyPixelWidth] as? Int) ?? 0
                height = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
                let orientation = (props[kCGImagePropertyOrientation] as? Int) ?? 1
                if orientation >= 5 { swap(&width, &height) }
            }
            thumb = ImageCache.downsample(url: url, maxPixel: 720)?.jpegData(compressionQuality: 0.85)
        }

        let written = try vault.encryptFile(from: url, id: id)
        if let thumb { try? vault.writeBlob(thumb, to: vault.thumbURL(id), aad: "thumb:\(id)") }

        return MediaItem(
            id: id, kind: isVideo ? .video : .photo, contentType: type, originalName: name,
            sizeBytes: written, width: width, height: height, durationMs: duration,
            playbackPosMs: 0, createdAt: Date()
        )
    }
}

struct VaultVideo: Transferable {
    let item: MediaItem
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            guard let vault = ImportContext.vault else { throw VaultError.unreadable }
            let item = try await MediaProcessor.process(url: received.file, isVideo: true, name: received.file.lastPathComponent, vault: vault)
            return VaultVideo(item: item)
        }
    }
}

struct VaultPhoto: Transferable {
    let item: MediaItem
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            guard let vault = ImportContext.vault else { throw VaultError.unreadable }
            let item = try await MediaProcessor.process(url: received.file, isVideo: false, name: received.file.lastPathComponent, vault: vault)
            return VaultPhoto(item: item)
        }
    }
}

enum PickedSource: Identifiable {
    case photos(PhotosPickerItem)
    case file(URL)

    var id: String {
        switch self {
        case .photos(let p): return p.itemIdentifier ?? UUID().uuidString
        case .file(let u): return u.absoluteString
        }
    }

    var isVideo: Bool {
        switch self {
        case .photos(let p): return p.supportedContentTypes.contains { $0.conforms(to: .movie) || $0.conforms(to: .audiovisualContent) }
        case .file(let u): return UTType(filenameExtension: u.pathExtension)?.conforms(to: .movie) ?? false
        }
    }
}

enum Grouping { case separate, single }

struct ImportOptions {
    var grouping: Grouping = .separate
    var title = ""
    var randomPreset = false
    var description = ""
    var tags: [String] = []
    var categories: [String] = []
    var collectionIds: [String] = []
    var liked = false
    var explicit = false
}

@MainActor
final class Importer: ObservableObject {
    struct Progress: Equatable { var running: Bool; var done: Int; var total: Int; var failed: Int }
    @Published var progress: Progress?

    private let store: LibraryStore

    init(store: LibraryStore) {
        self.store = store
        ImportContext.vault = store.vault
    }

    private func importOne(_ source: PickedSource) async -> MediaItem? {
        do {
            switch source {
            case .photos(let p):
                if source.isVideo {
                    return try await p.loadTransferable(type: VaultVideo.self)?.item
                } else {
                    return try await p.loadTransferable(type: VaultPhoto.self)?.item
                }
            case .file(let url):
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return try await MediaProcessor.process(url: url, isVideo: source.isVideo, name: url.lastPathComponent, vault: store.vault)
            }
        } catch {
            return nil
        }
    }

    /// `completion` gets the positions of the sources that couldn't be imported.
    func start(_ sources: [PickedSource], options o: ImportOptions, completion: ((Set<Int>) -> Void)? = nil) {
        guard !sources.isEmpty, progress?.running != true else { return }
        progress = Progress(running: true, done: 0, total: sources.count, failed: 0)
        Task {
            var media: [MediaItem] = []
            var failed = 0
            var failedIdx = Set<Int>()
            for (i, s) in sources.enumerated() {
                if let m = await importOne(s) { media.append(m) } else { failed += 1; failedIdx.insert(i) }
                progress = Progress(running: true, done: i + 1, total: sources.count, failed: failed)
            }
            let tagIds = store.ensureLabels(o.tags, kind: .tag)
            let catIds = store.ensureLabels(o.categories, kind: .category)
            let now = Date()
            let postCount = o.grouping == .single ? (media.isEmpty ? 0 : 1) : media.count
            let presetTexts = store.doc.presets.map(\.text)

            func title(_ i: Int, _ type: String, _ name: String) -> String {
                if !o.title.trimmingCharacters(in: .whitespaces).isEmpty {
                    return TitleTemplates.resolve(o.title, index: i, count: postCount, type: type, fileName: name)
                }
                if o.randomPreset, let t = presetTexts.randomElement() {
                    return TitleTemplates.resolve(t, index: i, count: postCount, type: type, fileName: name)
                }
                return ""
            }
            func makePost(_ items: [MediaItem], _ i: Int, created: Date) -> Post {
                let type = items.count > 1 ? "Set" : (items.first?.isVideo == true ? "Video" : "Photo")
                return Post(
                    id: UUID().uuidString, title: title(i, type, items.first?.originalName ?? ""),
                    description: o.description.trimmingCharacters(in: .whitespacesAndNewlines),
                    createdAt: created, liked: o.liked, likedAt: o.liked ? created : nil,
                    viewCount: 0, lastViewedAt: nil, coverVersion: 0, items: items,
                    tagIds: tagIds, categoryIds: catIds, collectionIds: o.collectionIds,
                    explicit: o.explicit ? true : nil
                )
            }
            var posts: [Post] = []
            if o.grouping == .single, !media.isEmpty {
                posts = [makePost(media, 0, created: now)]
            } else {
                // Keep pick order when sorting by "Recently added".
                posts = media.enumerated().map { makePost([$0.element], $0.offset, created: now.addingTimeInterval(Double(media.count - $0.offset) / 1000)) }
            }
            store.addPosts(posts)
            progress = Progress(running: false, done: sources.count, total: sources.count, failed: failed)
            let ok = media.count
            store.notify(failed == 0 ? "Imported \(ok) item\(ok == 1 ? "" : "s")"
                         : ok == 0 ? "Import failed for \(failed) item\(failed == 1 ? "" : "s")"
                         : "Imported \(ok), \(failed) couldn't be imported")
            completion?(failedIdx)
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if progress?.running == false { progress = nil }
        }
    }

    /// Adds media to an existing post (from the editor).
    func append(_ sources: [PickedSource], to postId: String) {
        guard !sources.isEmpty, progress?.running != true else { return }
        progress = Progress(running: true, done: 0, total: sources.count, failed: 0)
        Task {
            var media: [MediaItem] = []
            var failed = 0
            for (i, s) in sources.enumerated() {
                if let m = await importOne(s) { media.append(m) } else { failed += 1 }
                progress = Progress(running: true, done: i + 1, total: sources.count, failed: failed)
            }
            store.appendItems(media, to: postId)
            progress = nil
            store.notify(failed == 0 ? "Added \(media.count) item\(media.count == 1 ? "" : "s")" : "Added \(media.count), \(failed) failed")
        }
    }
}
