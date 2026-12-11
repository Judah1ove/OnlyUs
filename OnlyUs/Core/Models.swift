import Foundation

enum MediaKind: String, Codable { case photo, video }

struct MediaItem: Codable, Identifiable, Hashable {
    var id: String
    var kind: MediaKind
    var contentType: String          // UTType identifier, e.g. public.mpeg-4
    var originalName: String
    var sizeBytes: Int64
    var width: Int
    var height: Int
    var durationMs: Int64
    var playbackPosMs: Int64
    var createdAt: Date

    var isVideo: Bool { kind == .video }
    var aspect: CGFloat { (width > 0 && height > 0) ? CGFloat(width) / CGFloat(height) : 0 }
    var thumbKey: String { "thumb:\(id)" }
}

enum LabelKind: String, Codable { case tag, category }

struct VaultLabel: Codable, Identifiable, Hashable {
    var id: String
    var kind: LabelKind
    var name: String
}

struct PostCollection: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var createdAt: Date
}

struct Comment: Codable, Identifiable, Hashable {
    var id: String
    var body: String
    var createdAt: Date
    var editedAt: Date?
    /// nil = written as you; otherwise the made-up username it shows under.
    var author: String? = nil
    var likes: Int? = nil
    var colorIndex: Int? = nil
}

/// Comments used for simulated engagement on posts with this tag.
struct CommentPack: Codable, Identifiable, Hashable {
    var id: String
    var tag: String
    var comments: [String]
    var enabled: Bool = true
    /// "classic" or "slang" for built-in packs, "explicit" for packs used only in Explicit mode;
    /// nil = your own pack, used with every style.
    var style: String? = nil
}

enum CommentStyle: String, Codable, CaseIterable {
    case slang, classic, mix
    var title: String {
        switch self {
        case .slang: return "Slang"
        case .classic: return "Classic"
        case .mix: return "Mix"
        }
    }
}

enum VerticalStyle: String, Codable, CaseIterable {
    case x, tt, reddit
    var title: String {
        switch self {
        case .x: return "X style"
        case .tt: return "TT style"
        case .reddit: return "Reddit style"
        }
    }
}

struct TitlePreset: Codable, Identifiable, Hashable {
    var id: String
    var text: String
}

struct HistoryEntry: Codable, Hashable {
    var postId: String
    var viewedAt: Date
}

enum PostKind { case video, photo, photoSet, mixed }

struct Post: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var description: String
    var createdAt: Date
    var liked: Bool
    var likedAt: Date?
    var viewCount: Int
    var lastViewedAt: Date?
    var coverVersion: Int
    var items: [MediaItem]
    var tagIds: [String]
    var categoryIds: [String]
    var collectionIds: [String]
    // Your own numbers for simulated engagement (nil = generated).
    var likeCount: Int? = nil
    var viewOverride: Int? = nil
    var commentTotal: Int? = nil
    /// Marked 18+: gets 18+ comments while 18+ mode is on.
    var explicit: Bool? = nil

    var hasVideo: Bool { items.contains { $0.isVideo } }
    var videoItems: [MediaItem] { items.filter { $0.isVideo } }
    var totalDurationMs: Int64 { items.filter { $0.isVideo }.reduce(0) { $0 + $1.durationMs } }

    var kind: PostKind {
        let videos = items.filter { $0.isVideo }.count
        if items.count == 1 { return videos == 1 ? .video : .photo }
        if videos == 0 { return .photoSet }
        return .mixed
    }

    var coverKey: String? {
        if coverVersion > 0 { return "cover:\(id):\(coverVersion)" }
        return items.first?.thumbKey
    }

    var inProgressVideo: MediaItem? {
        items.first { $0.isVideo && $0.playbackPosMs > 5_000 && $0.durationMs > 0 && $0.playbackPosMs < $0.durationMs - 5_000 }
    }
}

enum ThemeMode: String, Codable, CaseIterable { case black, dark }
enum CardSize: String, Codable, CaseIterable { case small, medium, large }
enum AspectMode: String, Codable, CaseIterable { case fit, fill }
enum FeedOrder: String, Codable, CaseIterable { case forYou, latest }

struct AppSettings: Codable, Equatable {
    // Profile
    var displayName = ""
    var handle = ""
    var avatarVersion = 0
    var bannerVersion = 0
    // Appearance
    var theme: ThemeMode = .black
    var accentHex: UInt32 = 0xFF2E88
    var cardSize: CardSize = .medium
    var showTitles = true
    var showViewCounts = true
    var showInteractionCounts = true
    var showBadges = true
    var simulatedEngagement = true
    var verticalStyle: VerticalStyle = .x
    var commentStyle: CommentStyle = .slang
    var explicitMode = false
    var verticalShowTags = true
    var uiScale = -1
    // Playback
    var autoplay = true
    var startMuted = false
    var playbackSpeed: Double = 1
    var loopVideos = true
    var resumePlayback = true
    var defaultAspect: AspectMode = .fit
    // Vertical
    var feedOrder: FeedOrder = .forYou
    var feedShowInfo = true
    // Privacy
    var lockEnabled = false
    var pinHash = ""
    var pinSalt = ""
    var biometricsEnabled = false
    var lockTimeoutSec = 0
    var recordingProtection = true
    var hideInAppSwitcher = true
    var recordHistory = true
    var personalization = true

    var atHandle: String {
        let base = (handle.isEmpty ? displayName : handle).lowercased()
            .filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }
        return "@" + (base.isEmpty ? "onlyus" : base)
    }

    init() {}

    // Tolerant decoding: new settings added in future versions fall back to defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? nil ?? def }
        displayName = v(.displayName, d.displayName)
        handle = v(.handle, d.handle)
        avatarVersion = v(.avatarVersion, d.avatarVersion)
        bannerVersion = v(.bannerVersion, d.bannerVersion)
        theme = v(.theme, d.theme)
        accentHex = v(.accentHex, d.accentHex)
        cardSize = v(.cardSize, d.cardSize)
        showTitles = v(.showTitles, d.showTitles)
        showViewCounts = v(.showViewCounts, d.showViewCounts)
        showInteractionCounts = v(.showInteractionCounts, d.showInteractionCounts)
        showBadges = v(.showBadges, d.showBadges)
        simulatedEngagement = v(.simulatedEngagement, d.simulatedEngagement)
        verticalStyle = v(.verticalStyle, d.verticalStyle)
        commentStyle = v(.commentStyle, d.commentStyle)
        explicitMode = v(.explicitMode, d.explicitMode)
        verticalShowTags = v(.verticalShowTags, d.verticalShowTags)
        uiScale = v(.uiScale, d.uiScale)
        autoplay = v(.autoplay, d.autoplay)
        startMuted = v(.startMuted, d.startMuted)
        playbackSpeed = v(.playbackSpeed, d.playbackSpeed)
        loopVideos = v(.loopVideos, d.loopVideos)
        resumePlayback = v(.resumePlayback, d.resumePlayback)
        defaultAspect = v(.defaultAspect, d.defaultAspect)
        feedOrder = v(.feedOrder, d.feedOrder)
        feedShowInfo = v(.feedShowInfo, d.feedShowInfo)
        lockEnabled = v(.lockEnabled, d.lockEnabled)
        pinHash = v(.pinHash, d.pinHash)
        pinSalt = v(.pinSalt, d.pinSalt)
        biometricsEnabled = v(.biometricsEnabled, d.biometricsEnabled)
        lockTimeoutSec = v(.lockTimeoutSec, d.lockTimeoutSec)
        recordingProtection = v(.recordingProtection, d.recordingProtection)
        hideInAppSwitcher = v(.hideInAppSwitcher, d.hideInAppSwitcher)
        recordHistory = v(.recordHistory, d.recordHistory)
        personalization = v(.personalization, d.personalization)
    }
}

/// Everything except media files, saved as one encrypted JSON document.
struct LibraryDocument: Codable {
    var version = 1
    var posts: [Post] = []
    var labels: [VaultLabel] = []
    var collections: [PostCollection] = []
    var comments: [String: [Comment]] = [:]
    var presets: [TitlePreset] = []
    var history: [HistoryEntry] = []
    var settings = AppSettings()
    // Added later; optional so older libraries still open.
    var commentPacks: [CommentPack]? = nil
    var fakeCommentLikes: [String: Int]? = nil
    var hiddenFakeComments: [String]? = nil
}
