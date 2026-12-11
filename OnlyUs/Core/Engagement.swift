import Foundation

/// Simulated likes, views and comments, generated on the device from each post's id so the
/// numbers stay the same every time (no network, no AI). Your own likes, views and comments
/// are real and are added on top.
enum Engagement {
    struct FakeComment: Identifiable {
        let id: String
        let user: String
        let colorIndex: Int
        let text: String
        let date: Date
        let likes: Int
    }

    /// Stable 64-bit FNV-1a hash (Swift's hashValue changes every launch).
    static func stableSeed(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return h == 0 ? 1 : h
    }

    private static func rng(_ post: Post, _ salt: UInt64) -> SeededRandom {
        SeededRandom(seed: stableSeed(post.id) ^ salt)
    }

    /// Base likes: mostly hundreds to tens of thousands, occasionally a lot more.
    private static func baseLikes(_ post: Post) -> Int {
        var r = rng(post, 0x11CE)
        let u = Double.random(in: 0..<1, using: &r)
        let exponent = 2.2 + 2.4 * pow(u, 1.4)          // ~160 to ~400K, skewed low
        return Int(pow(10, exponent))
    }

    static func likes(_ post: Post) -> Int { baseLikes(post) + (post.liked ? 1 : 0) }

    static func views(_ post: Post) -> Int {
        var r = rng(post, 0x7135)
        let ratio = Double.random(in: 7...22, using: &r)
        return Int(Double(baseLikes(post)) * ratio) + post.viewCount
    }

    static func commentTotal(_ post: Post) -> Int {
        var r = rng(post, 0xC0)
        return max(3, Int(Double(baseLikes(post)) / Double.random(in: 18...45, using: &r)))
    }

    /// A readable sample of the simulated comments (not the full total).
    static func comments(_ post: Post, limit: Int = 40) -> [FakeComment] {
        var r = rng(post, 0xFACE)
        let count = min(limit, commentTotal(post))
        let span = max(60, Date().timeIntervalSince(post.createdAt))
        var used = Set<Int>()
        var out: [FakeComment] = []
        for i in 0..<count {
            var t = Int.random(in: 0..<texts.count, using: &r)
            if used.count < texts.count { while used.contains(t) { t = (t + 1) % texts.count } }
            used.insert(t)
            let u = Int.random(in: 0..<users.count, using: &r)
            let suffix = Int.random(in: 0..<4, using: &r) == 0 ? "\(Int.random(in: 1...99, using: &r))" : ""
            let age = span * pow(Double.random(in: 0..<1, using: &r), 2)
            let likeBase = Double(baseLikes(post)) / Double(8 + i * 6)
            let likes = Int(likeBase * Double.random(in: 0.05...1.2, using: &r))
            out.append(FakeComment(id: "\(post.id)-\(i)", user: users[u] + suffix, colorIndex: u % 6,
                                   text: texts[t], date: Date().addingTimeInterval(-age), likes: likes))
        }
        return out.sorted { $0.likes > $1.likes }
    }

    static let users = [
        "luna.vibes", "midnight_rose", "kay.bby", "jaylen.moves", "soft.aura", "nova_rae", "kingdre",
        "honey.mae", "velvet.skies", "tay.lor", "brookelynn", "marcus.j", "sweet_ari", "dani.daydream",
        "cocoa.kisses", "zay.wrld", "peachyjade", "the.real.mo", "starlit.em", "jordyn_xo", "bigtimetre",
        "amari.glow", "rosegold.rae", "kenji.k", "lexi.loves", "dom.ino", "summer.sage", "jasmine.blu",
        "tyreek.vibez", "ivy.and.oak", "mila.moon", "chris.p", "bella_bae", "noah.nights", "keke.palm",
        "sienna.sky", "dre.daily", "maya.mae", "camille.c", "renzo.r"
    ]

    static let texts = [
        "This is everything 😍", "Okay the vibes are unmatched 🔥", "Couple goals fr", "I've watched this 10 times",
        "The lighting 😮‍💨", "Y'all are too cute", "Main character energy", "Obsessed 🫶", "Need a part 2 asap",
        "This made my whole day", "How is this so good", "🔥🔥🔥", "😍😍😍", "No because why is this so perfect",
        "Petition for more of this", "The chemistry is crazy", "Can't stop replaying", "Instant favorite",
        "Love this for y'all", "10/10 no notes", "The way I smiled", "Wow 🥹", "Pure magic ✨",
        "Not me rewatching again", "This deserves way more love", "Top tier content", "Absolutely stunning",
        "Okay I see you 👀", "Best one yet", "Vibes on point", "Goals ❤️", "The energy here 💯",
        "Real love looks like this", "I need whatever y'all have", "Too smooth 😮‍💨", "Iconic honestly",
        "Saw this and had to comment", "Can we talk about how good this is", "Certified classic", "🥰🥰",
        "That ending though", "Everything about this 👏", "You two never miss", "Ate and left no crumbs",
        "Running it back again", "Need this on repeat", "Unreal 😳", "So wholesome", "This is art", "W post"
    ]
}

extension LibraryStore {
    var simulated: Bool { settings.simulatedEngagement }

    /// Likes to show, or nil when simulated engagement is off.
    func shownLikes(_ p: Post) -> Int? { simulated ? Engagement.likes(p) : nil }
    func shownViews(_ p: Post) -> Int { simulated ? Engagement.views(p) : p.viewCount }
    func shownComments(_ p: Post) -> Int { commentCount(p.id) + (simulated ? Engagement.commentTotal(p) : 0) }
}
