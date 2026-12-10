#if DEBUG
import SwiftUI

/// Simulator test hooks used by CI screenshots. Compiled into Debug builds only;
/// the release IPA contains none of this.
///   -ouSeed <dir>     import the files in <dir> through the normal importer (only if the library is empty)
///   -ouScreen <name>  open a screen: home, discover, vertical, viewer, photoset, profile, library, settings, editor, add, search
@MainActor
enum DebugHooks {
    static func run(store: LibraryStore, importer: Importer, nav: AppNav) async {
        let defaults = UserDefaults.standard
        if let dir = defaults.string(forKey: "ouSeed"), store.posts.isEmpty {
            NSLog("[OU] seeding from \(dir)")
            let urls = ((try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: nil)) ?? [])
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            let videos = urls.filter { ["mp4", "mov", "m4v"].contains($0.pathExtension.lowercased()) }
            let photos = urls.filter { ["jpg", "jpeg", "png", "heic"].contains($0.pathExtension.lowercased()) }

            var o = ImportOptions()
            o.title = "Night drive {n}"
            o.tags = ["sample", "night"]
            o.categories = ["Videos"]
            importer.start(videos.map { PickedSource.file($0) }, options: o)
            await waitForImport(importer)

            var p = ImportOptions()
            p.grouping = .single
            p.title = "Weekend set"
            p.description = "Three photos from the weekend."
            p.tags = ["sample"]
            p.categories = ["Photos"]
            p.liked = true
            importer.start(photos.map { PickedSource.file($0) }, options: p)
            await waitForImport(importer)

            if let first = store.posts.first(where: { $0.hasVideo }) {
                store.toggleLike(first.id)
                store.addComment(first.id, "Our favourite one")
                _ = store.createCollection("Favourites", adding: [first.id])
            }
            store.updateSettings { $0.displayName = "Judah"; $0.handle = "us" }
            NSLog("[OU] seeded \(store.posts.count) posts: \(store.posts.map { "\($0.title) items=\($0.items.count) dur=\($0.totalDurationMs)" })")
        }
        NSLog("[OU] library has \(store.posts.count) posts")

        guard let screen = defaults.string(forKey: "ouScreen") else { return }
        try? await Task.sleep(nanoseconds: 600_000_000)
        let video = store.posts.first { $0.hasVideo }
        let set = store.posts.first { $0.items.count > 1 }
        switch screen {
        case "vertical": nav.select(.vertical)
        case "viewer": if let video { nav.push(.viewer(video.id)) }
        case "photoset": if let set { nav.push(.viewer(set.id)) }
        case "profile": nav.select(.profile)
        case "library": nav.select(.profile); nav.push(.library)
        case "settings": nav.select(.profile); nav.push(.settings)
        case "editor": if let video { nav.push(.editor(video.id)) }
        case "add": nav.showAdd = true
        case "search": nav.push(.search)
        default: break
        }
        NSLog("[OU] opened screen \(screen)")
    }

    private static func waitForImport(_ importer: Importer) async {
        for _ in 0..<600 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if importer.progress == nil || importer.progress?.running == false { break }
        }
        NSLog("[OU] import finished: \(String(describing: importer.progress))")
    }
}
#endif
