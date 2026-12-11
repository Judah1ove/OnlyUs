import UIKit
import ImageIO
import SwiftUI

extension Vault: @unchecked Sendable {}
extension VaultReader: @unchecked Sendable {}

/**
 Decrypts images on demand into a bounded in-memory cache. There is no disk cache: decrypted
 images never touch storage.
 Keys: thumb:<mediaId> · cover:<postId>:<v> · photo:<mediaId> · avatar:<v> · banner:<v>
 */
final class ImageCache: @unchecked Sendable {
    private let vault: Vault
    private let cache = NSCache<NSString, UIImage>()
    private var keys = Set<String>()
    private let lock = NSLock()

    init(vault: Vault) {
        self.vault = vault
        cache.totalCostLimit = 120 * 1024 * 1024
    }

    func peek(_ key: String) -> UIImage? { cache.object(forKey: key as NSString) }

    func load(_ key: String) async -> UIImage? {
        if let hit = peek(key) { return hit }
        let vault = self.vault
        let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            ImageCache.decode(key, vault: vault)
        }.value
        if let image {
            let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
            cache.setObject(image, forKey: key as NSString, cost: cost)
            lock.lock(); keys.insert(key); lock.unlock()
        }
        return image
    }

    func invalidate(prefix: String) {
        lock.lock()
        let matching = keys.filter { $0.hasPrefix(prefix) }
        keys.subtract(matching)
        lock.unlock()
        matching.forEach { cache.removeObject(forKey: $0 as NSString) }
    }

    func clear() {
        lock.lock(); keys.removeAll(); lock.unlock()
        cache.removeAllObjects()
    }

    private static func decode(_ key: String, vault: Vault) -> UIImage? {
        let parts = key.split(separator: ":").map(String.init)
        guard let kind = parts.first else { return nil }
        do {
            switch kind {
            case "thumb":
                guard parts.count > 1, let d = try vault.readBlob(vault.thumbURL(parts[1]), aad: "thumb:\(parts[1])") else { return nil }
                return UIImage(data: d)
            case "cover":
                guard parts.count > 1, let d = try vault.readBlob(vault.coverURL(parts[1]), aad: "cover:\(parts[1])") else { return nil }
                return UIImage(data: d)
            case "avatar":
                guard let d = try vault.readBlob(vault.avatarURL(), aad: "profile:avatar") else { return nil }
                return UIImage(data: d)
            case "banner":
                guard let d = try vault.readBlob(vault.bannerURL(), aad: "profile:banner") else { return nil }
                return UIImage(data: d)
            case "photo":
                guard parts.count > 1 else { return nil }
                let data = try vault.decryptAll(parts[1])
                return downsample(data, maxPixel: 2400)
            default:
                return nil
            }
        } catch {
            return nil
        }
    }

    /// Decodes at most `maxPixel` on the long side and applies EXIF orientation.
    static func downsample(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func downsample(url: URL, maxPixel: CGFloat) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// Shows an image from the vault, decrypted in memory off the main thread.
struct VaultImage: View {
    let key: String?
    var contentMode: ContentMode = .fill
    var background: Color = Color(white: 0.07)
    @EnvironmentObject private var store: LibraryStore
    @State private var image: UIImage?

    var body: some View {
        // The colour decides the size; the image only fills it. A fill-mode image must never
        // grow the view beyond the space it was given.
        background
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .transition(.opacity)
                        // A filled image draws past its frame (then gets clipped), but clipping
                        // doesn't limit touches: without this, the hidden overflow sat on top of
                        // nearby buttons and silently swallowed taps.
                        .allowsHitTesting(false)
                }
            }
            .clipped()
            .contentShape(Rectangle())
        .task(id: key) {
            guard let key else { image = nil; return }
            if let hit = store.images.peek(key) { image = hit; return }
            let loaded = await store.images.load(key)
            withAnimation(.easeOut(duration: 0.2)) { image = loaded }
        }
    }
}
