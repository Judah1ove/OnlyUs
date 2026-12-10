import Foundation

enum SortMode: String, CaseIterable, Identifiable {
    case recent = "Recently added"
    case oldest = "Oldest added"
    case alpha = "Alphabetical"
    case mostViewed = "Most viewed"
    case recentlyViewed = "Recently viewed"
    case liked = "Liked"
    case random = "Random"
    var id: String { rawValue }
}

/// Deterministic pseudo-random numbers so "Random" and "Discover" don't reshuffle on every redraw.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

/// Local-only ordering, recommendations and Discover. No network, no AI.
enum Discovery {
    static func sort(_ posts: [Post], _ mode: SortMode, seed: UInt64) -> [Post] {
        switch mode {
        case .recent: return posts.sorted { $0.createdAt > $1.createdAt }
        case .oldest: return posts.sorted { $0.createdAt < $1.createdAt }
        case .alpha:
            return posts.sorted {
                if $0.title.isEmpty != $1.title.isEmpty { return !$0.title.isEmpty }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        case .mostViewed: return posts.sorted { ($0.viewCount, $0.createdAt) > ($1.viewCount, $1.createdAt) }
        case .recentlyViewed:
            return posts.sorted { ($0.lastViewedAt ?? .distantPast) > ($1.lastViewedAt ?? .distantPast) }
        case .liked:
            return posts.sorted {
                if $0.liked != $1.liked { return $0.liked }
                return ($0.likedAt ?? .distantPast) > ($1.likedAt ?? .distantPast)
            }
        case .random:
            var rng = SeededRandom(seed: seed)
            return posts.sorted { $0.id < $1.id }.shuffled(using: &rng)
        }
    }

    static func continueWatching(_ posts: [Post]) -> [Post] {
        posts.filter { $0.inProgressVideo != nil }.sorted { ($0.lastViewedAt ?? .distantPast) > ($1.lastViewedAt ?? .distantPast) }
    }

    static func mostViewed(_ posts: [Post]) -> [Post] {
        posts.filter { $0.viewCount > 0 }.sorted { $0.viewCount > $1.viewCount }
    }

    /// Random, leaning toward what you've seen least.
    static func discover(_ posts: [Post], seed: UInt64) -> [Post] {
        var rng = SeededRandom(seed: seed ^ 0x5EED)
        return posts.sorted { $0.id < $1.id }
            .map { ($0, Double.random(in: 0..<1, using: &rng) / (1 + log(1 + Double($0.viewCount)))) }
            .sorted { $0.1 > $1.1 }
            .map { $0.0 }
    }

    static func recommended(_ posts: [Post], personalization: Bool, seed: UInt64, limit: Int) -> [Post] {
        var rng = SeededRandom(seed: seed ^ 0xBEEF)
        let base = posts.sorted { $0.id < $1.id }
        guard personalization else { return Array(base.shuffled(using: &rng).prefix(limit)) }
        var weights: [String: Double] = [:]
        for p in posts {
            let w = (p.liked ? 3.0 : 0.0) + log(1 + Double(p.viewCount))
            if w > 0 { for l in p.tagIds + p.categoryIds { weights[l, default: 0] += w } }
        }
        let scored = base.map { p -> (Post, Double) in
            let labels = p.tagIds + p.categoryIds
            let affinity = labels.isEmpty ? 0 : labels.reduce(0) { $0 + (weights[$1] ?? 0) } / sqrt(Double(labels.count))
            let fresh = p.viewCount == 0 ? 1.5 : 1 / (1 + Double(p.viewCount))
            return (p, affinity * fresh + Double.random(in: 0..<0.75, using: &rng))
        }
        return Array(scored.sorted { $0.1 > $1.1 }.prefix(limit).map { $0.0 })
    }

    static func related(_ posts: [Post], to post: Post, seed: UInt64, limit: Int) -> [Post] {
        var rng = SeededRandom(seed: seed ^ UInt64(abs(post.id.hashValue)))
        let ids = Set(post.tagIds + post.categoryIds)
        return Array(posts.filter { $0.id != post.id }
            .sorted { $0.id < $1.id }
            .map { p in (p, Double(Set(p.tagIds + p.categoryIds).intersection(ids).count) + Double.random(in: 0..<1, using: &rng)) }
            .sorted { $0.1 > $1.1 }
            .prefix(limit)
            .map { $0.0 })
    }

    static func trendingIds(_ posts: [Post]) -> Set<String> {
        let weekAgo = Date().addingTimeInterval(-7 * 86_400)
        return Set(posts.filter { $0.viewCount >= 3 && ($0.lastViewedAt ?? .distantPast) > weekAgo }
            .sorted { $0.viewCount > $1.viewCount }
            .prefix(3)
            .map { $0.id })
    }

    static func isNew(_ p: Post) -> Bool { Date().timeIntervalSince(p.createdAt) < 3 * 86_400 }

    @MainActor
    static func search(_ posts: [Post], query: String, store: LibraryStore) -> [Post] {
        let terms = query.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !terms.isEmpty else { return [] }
        let collections = Dictionary(uniqueKeysWithValues: store.doc.collections.map { ($0.id, $0.name) })
        return posts.filter { p in
            var text = p.title + " " + p.description
            for l in p.tagIds + p.categoryIds { text += " " + (store.label(l)?.name ?? "") }
            for c in p.collectionIds { text += " " + (collections[c] ?? "") }
            for m in p.items { text += " " + m.originalName }
            let lower = text.lowercased()
            return terms.allSatisfy { lower.contains($0) }
        }
    }
}

/// Optional placeholders for title templates. All resolved locally.
enum TitleTemplates {
    static let placeholders: [(String, String)] = [
        ("{n}", "Number of this post in the import"),
        ("{count}", "How many posts this import creates"),
        ("{date}", "Today's date"),
        ("{type}", "Video, Photo or Set"),
        ("{name}", "Original file name")
    ]

    static func resolve(_ template: String, index: Int, count: Int, type: String, fileName: String) -> String {
        guard template.contains("{") else { return template.trimmingCharacters(in: .whitespaces) }
        let date = DateFormatter.localizedString(from: Date(), dateStyle: .medium, timeStyle: .none)
        let name = (fileName as NSString).deletingPathExtension
        return template
            .replacingOccurrences(of: "{n}", with: "\(index + 1)")
            .replacingOccurrences(of: "{count}", with: "\(count)")
            .replacingOccurrences(of: "{date}", with: date)
            .replacingOccurrences(of: "{type}", with: type)
            .replacingOccurrences(of: "{name}", with: name)
            .trimmingCharacters(in: .whitespaces)
    }
}

enum Format {
    static func duration(_ ms: Int64) -> String {
        let total = max(0, ms / 1000)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    static func count(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000).replacingOccurrences(of: ".0M", with: "M") }
        if n >= 1_000 { return String(format: "%.1fK", Double(n) / 1_000).replacingOccurrences(of: ".0K", with: "K") }
        return "\(n)"
    }

    static func views(_ n: Int) -> String { n == 1 ? "1 view" : "\(count(n)) views" }

    static func relative(_ date: Date) -> String {
        let s = Int(Date().timeIntervalSince(date))
        if s < 60 { return "just now" }
        if s < 3600 { return "\(s / 60) min ago" }
        func p(_ n: Int, _ u: String) -> String { n == 1 ? "1 \(u) ago" : "\(n) \(u)s ago" }
        if s < 86_400 { return p(s / 3600, "hour") }
        if s < 86_400 * 7 { return p(s / 86_400, "day") }
        if s < 86_400 * 30 { return p(s / (86_400 * 7), "week") }
        if s < 86_400 * 365 { return p(s / (86_400 * 30), "month") }
        return p(s / (86_400 * 365), "year")
    }

    static func date(_ d: Date) -> String { DateFormatter.localizedString(from: d, dateStyle: .medium, timeStyle: .none) }
    static func dateTime(_ d: Date) -> String { DateFormatter.localizedString(from: d, dateStyle: .medium, timeStyle: .short) }
    static func bytes(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }
}
