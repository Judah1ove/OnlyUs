import Foundation

/// Simulated likes, views and comments, generated on the device from each post's id so the
/// numbers stay the same every time (no network, no AI). Comments come from the comment packs
/// that match the post's tags. Anything can be overridden by hand.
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

    /// Generated likes: mostly hundreds to tens of thousands, occasionally a lot more.
    private static func baseLikes(_ post: Post) -> Int {
        var r = rng(post, 0x11CE)
        let u = Double.random(in: 0..<1, using: &r)
        return Int(pow(10, 2.2 + 2.4 * pow(u, 1.4)))
    }

    static func likes(_ post: Post) -> Int { post.likeCount ?? (baseLikes(post) + (post.liked ? 1 : 0)) }

    static func views(_ post: Post) -> Int {
        if let v = post.viewOverride { return v }
        var r = rng(post, 0x7135)
        return Int(Double(likes(post)) * Double.random(in: 7...22, using: &r)) + post.viewCount
    }

    static func generatedCommentTotal(_ post: Post) -> Int {
        var r = rng(post, 0xC0)
        return max(3, Int(Double(likes(post)) / Double.random(in: 18...45, using: &r)))
    }

    static func reposts(_ post: Post) -> Int {
        var r = rng(post, 0x2E90)
        return Int(Double(likes(post)) * Double.random(in: 0.01...0.08, using: &r))
    }

    static func upvotes(_ post: Post) -> Int {
        var r = rng(post, 0x0B07)
        return Int(Double(likes(post)) * Double.random(in: 0.3...0.9, using: &r)) + (post.liked ? 1 : 0)
    }

    static func randomUser(_ r: inout SeededRandom) -> (String, Int) {
        let u = Int.random(in: 0..<users.count, using: &r)
        let suffix = Int.random(in: 0..<4, using: &r) == 0 ? "\(Int.random(in: 1...99, using: &r))" : ""
        return (users[u] + suffix, u % 6)
    }

    static func randomUser() -> (String, Int) {
        var r = SeededRandom(seed: UInt64.random(in: 1...UInt64.max))
        return randomUser(&r)
    }

    struct Pool { var tagged: [String]; var general: [String] }

    /// Comments that fit a post: from the enabled packs (in the chosen comment style) whose
    /// tag matches one of the post's tags or categories, plus general reactions.
    static func pool(for tagNames: [String], packs: [CommentPack], style: CommentStyle, explicit: Bool) -> Pool {
        let names = Set(tagNames.map { normalize($0) })
        func fits(_ p: CommentPack) -> Bool {
            guard let st = p.style else { return true }
            if st == "explicit" { return explicit }
            return style == .mix || st == style.rawValue
        }
        let candidates = packs.filter { $0.enabled && fits($0) && names.contains(normalize($0.tag)) }
        // In Explicit mode, explicit packs come first whenever one matches.
        let ordered = candidates.filter { $0.style == "explicit" } + candidates.filter { $0.style != "explicit" }
        var base: [String]
        switch style {
        case .slang: base = generalSlang
        case .classic: base = general
        case .mix: base = generalSlang + general
        }
        // 18+ posts: the general 18+ comments lead, then everyday reactions.
        if explicit { base = CommentPacks.universal18 + base.prefix(30) }
        return Pool(tagged: unique(ordered.flatMap(\.comments)), general: unique(base))
    }

    private static func unique(_ list: [String]) -> [String] {
        var seen = Set<String>()
        return list.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// A readable sample of the simulated comments (not the full total). No comment text and
    /// no username appears twice on the same post. When tags match, most comments come from
    /// those tags' packs and they rank at the top.
    static func comments(_ post: Post, pool: Pool, likeOverrides: [String: Int], hidden: Set<String>, limit: Int = 40) -> [FakeComment] {
        var r = rng(post, 0xFACE ^ stableSeed((pool.tagged + pool.general).joined(separator: "|")))
        let tagged = pool.tagged.shuffled(using: &r)
        let general = pool.general.shuffled(using: &r)
        let wanted = min(limit, generatedCommentTotal(post))
        let tagShare = tagged.isEmpty ? 0 : min(tagged.count, max(wanted * 3 / 4, min(wanted, tagged.count)))
        let picksT = Array(tagged.prefix(tagShare))
        let picksG = Array(general.prefix(max(0, wanted - picksT.count)))
        // Two tag comments, then a general one, and so on, so tag comments lead.
        var texts: [String] = []
        var ti = 0, gi = 0
        while ti < picksT.count || gi < picksG.count {
            for _ in 0..<2 where ti < picksT.count { texts.append(picksT[ti]); ti += 1 }
            if gi < picksG.count { texts.append(picksG[gi]); gi += 1 }
        }
        let span = max(60, Date().timeIntervalSince(post.createdAt))
        var usedUsers = Set<String>()
        var out: [FakeComment] = []
        for (i, text) in texts.enumerated() {
            var (user, color) = randomUser(&r)
            var tries = 0
            while usedUsers.contains(user) && tries < 20 { (user, color) = randomUser(&r); tries += 1 }
            usedUsers.insert(user)
            let age = span * pow(Double.random(in: 0..<1, using: &r), 2)
            let likeBase = Double(likes(post)) / Double(6 + i * 5)
            let generated = Int(likeBase * Double.random(in: 0.35...1.1, using: &r))
            let id = "\(post.id)-\(i)"
            guard !hidden.contains(id) else { continue }
            out.append(FakeComment(id: id, user: user, colorIndex: color, text: text,
                                   date: Date().addingTimeInterval(-age), likes: likeOverrides[id] ?? generated))
        }
        return out.sorted { $0.likes > $1.likes }
    }

    static func normalize(_ s: String) -> String {
        s.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static let users = [
        "luna.vibes", "midnight_rose", "kay.bby", "jaylen.moves", "soft.aura", "nova_rae", "kingdre",
        "honey.mae", "velvet.skies", "tay.lor", "brookelynn", "marcus.j", "sweet_ari", "dani.daydream",
        "cocoa.kisses", "zay.wrld", "peachyjade", "the.real.mo", "starlit.em", "jordyn_xo", "bigtimetre",
        "amari.glow", "rosegold.rae", "kenji.k", "lexi.loves", "dom.ino", "summer.sage", "jasmine.blu",
        "tyreek.vibez", "ivy.and.oak", "mila.moon", "chris.p", "bella_bae", "noah.nights", "keke.palm",
        "sienna.sky", "dre.daily", "maya.mae", "camille.c", "renzo.r", "night.owl.88", "sk8r.jay",
        "creole.queen", "tre.walker", "angel.face", "lowkey.lex", "big.mike", "southern.belle",
        "yungdre_", "certifiedlover.k", "jaylasworld", "2wavy.marcus", "kingkash_", "itsjustnia", "lilmamii.jas",
        "tre.da.goat", "dmvfinest", "atl.kenny", "shesoboujee__", "realtalkrome", "hoodcelebrity.j", "zaddy.zo",
        "mookie.tv", "thatgirlkiara", "drippy.dom", "lexxx.o", "nawfside.nate", "ceo.of.vibes", "bigsteppa_",
        "slimthick.ty", "jus.chillin.j", "kashmoney23", "prettyprincess.b", "coldest.kev", "baddie.bre"
    ]

    /// General reactions for any video, used alongside tag comments (and alone when no tag matches).
    static let generalSlang = [
        "this video fire 🔥", "i love this 😍", "must be nice 🙄", "i need me something like this 😮‍💨",
        "nah this crazy 😭", "who let her be this fine 😩", "the way i ran this back 5 times 😭", "LMAOO not at 2am 💀",
        "she ate fr 🍽️", "this the content i be needing 🙏", "twin you outdid yourself 😭🔥", "y'all wildin 😭",
        "say less 🔥", "bro got the cheat codes 🎮", "i need a wife like this ong 💍", "WHY is this on my feed rn 😭",
        "ain't no way 😳", "this hard asl 🔥", "i'm screaming 😭😭", "no thoughts just 🔥", "you a lucky man fr fr 🍀",
        "she bad bad 😍", "bro posted this like we wasn't gon notice 😭", "real ones know 🤞", "highkey obsessed 🫠",
        "this should be illegal 🚨", "need part 2 like YESTERDAY ⏰", "on GOD 😭🔥", "who gave y'all permission 😭",
        "the energy is immaculate ✨", "not me watching this at work 💀", "she know she fine 😮‍💨", "this type of love tho 🥹",
        "ong this my favorite page 💯", "bookmarked for research purposes 🤓", "the replay button getting abused rn 🔁",
        "ok i see you 👀", "y'all really be outside 😭", "certified W 🏆", "sheesh 🥶", "bro living my dream 😩",
        "i'm weak 😭", "ts hard fr 🔥", "lowkey goals highkey jealous 😒", "no bc why is this so good 😭",
        "must be nice having somebody like that 🙄", "i'm tired of being single bro 😭", "y'all made me text my ex 💀",
        "the way my jaw dropped 😮", "i felt this one 😩", "somebody come get y'all 😭", "this got me feeling some type of way 🫣",
        "now that's what i'm talking about 💯", "W post W couple 🏆", "y'all keep doing this to me 😩", "ok who's cutting onions 🥹",
        "bro won at life 🏅", "i could never 😭", "pause… nah this crazy 😭", "the vibes tho 🌙", "this is my roman empire 🏛️",
        "y'all ate this up 🍽️🔥", "not the whole timeline seeing this 😭", "her? HIM? both 😭", "y'all in love for real 💕",
        "chemistry off the charts 🧪", "y'all locked in 🔒", "y'all eating and leaving no crumbs 🍽️", "my screen got hot 🥵",
        "who else came back for this 🙋", "i'm not even mad i'm impressed 👏", "this the one 💯", "rate this a 10/10 no cap",
        "that's my type of energy ⚡", "the camera work tho 🎥", "can't believe this free 😭", "my phone almost slipped 📱💀",
        "y'all making it look easy 😮‍💨", "i'm in love with y'all love 🥰", "something about this one 😩", "goals goals goals 🎯",
        "bro said watch this 😭", "a whole movie 🎬", "the confidence 😮‍💨", "y'all don't miss 🎯", "this is art fr 🖼️",
        "can't stop watching 👀", "fine as hell 🔥", "this got me blushing 😳", "ok y'all win 🏳️", "i'm saving this 📌",
        "my FYP is blessed today 🙏", "they don't make love like this no more 💔", "lucky lucky lucky 🍀", "this a whole mood 🌙",
        "can i have what they having 🙄", "y'all doing too much and i love it 😭", "the passion tho ❤️‍🔥",
        "who taught y'all this 😭", "best thing i seen all day 🔥", "y'all built for each other 🧩", "i'd never leave the house 🏠",
        "it's giving everything 💅", "major W 🏆", "i'm deceased 💀", "this hit different at night 🌃", "y'all crazy for this 😭🔥"
    ]

    static let general = [
        "This is everything 😍", "Okay the vibes are unmatched 🔥", "Couple goals fr", "I've watched this 10 times",
        "The lighting 😮‍💨", "Y'all are too cute", "Main character energy", "Obsessed 🫶", "Need a part 2 asap",
        "This made my whole day", "How is this so good", "🔥🔥🔥", "😍😍😍", "No because why is this so perfect",
        "Petition for more of this", "The chemistry is crazy", "Can't stop replaying", "Instant favorite",
        "Love this for y'all", "10/10 no notes", "The way I smiled", "Wow 🥹", "Pure magic ✨",
        "Not me rewatching again", "This deserves way more love", "Top tier content", "Absolutely stunning",
        "Okay I see you 👀", "Best one yet", "Vibes on point", "Goals ❤️", "The energy here 💯",
        "Real love looks like this", "I need whatever y'all have", "Too smooth 😮‍💨", "Iconic honestly",
        "Can we talk about how good this is", "Certified classic", "🥰🥰", "That ending though",
        "Everything about this 👏", "You two never miss", "Ate and left no crumbs", "Running it back again",
        "Unreal 😳", "This is art", "W post"
    ]
}

/// Built-in comment packs. Every pack can be edited or deleted, and you can add your own
/// tags with your own comments in Settings → Comment packs.
enum CommentPacks {
    static func pack(_ tag: String, _ comments: [String]) -> CommentPack {
        CommentPack(id: "builtin-" + Engagement.normalize(tag), tag: tag, comments: comments, style: "classic")
    }

    static let classic: [CommentPack] = [
        pack("booty", ["That booty is unreal 🍑", "Lord have mercy 🍑", "The way it moves 😮‍💨", "Built different fr",
                       "Cake for days 🎂", "That view though 👀", "Somebody's eating good 🍑", "I'd never leave the house",
                       "The shape is crazy", "🍑🍑🍑"]),
        pack("thick", ["Thick in all the right places 😍", "Thickness is a blessing 🙏", "Those curves though",
                       "Built like a dream", "Thick and gorgeous", "He's a lucky man fr", "The thighs 😮‍💨", "Pure perfection"]),
        pack("curvy", ["Curves for days 😍", "That figure is insane", "Hourglass goals", "Every curve 🔥",
                       "God took His time 🙏", "Curvy and confident 💯", "Shape on point"]),
        pack("wife", ["Wifey material for real", "Marriage done right ❤️", "Lucky husband alert 🚨", "She's a keeper",
                      "Wife goals 😍", "Happy wife happy life 😏", "This is why you put a ring on it 💍", "Married and still on fire 🔥"]),
        pack("husband", ["He knows exactly what he's doing 😏", "Husband goals", "She's a lucky woman", "Protect this man at all costs",
                         "Marriage looks good on him", "That's a real one", "He's not playing around 👀"]),
        pack("couple", ["Y'all are perfect together", "The chemistry is off the charts 🔥", "Couple goals for real",
                        "Matching energy 💯", "Love to see it", "Y'all can't keep your hands off each other 😂", "Real love right here ❤️"]),
        pack("lingerie", ["That fit is everything 😍", "Lace looks good on you", "The color on her skin 🔥",
                          "Gift wrapped 🎁", "Dressed to impress 😮‍💨", "Who picked this out? Good choice", "Stunning in that set"]),
        pack("shower", ["Steamy 💦", "Shower time just hit different", "Wet look is a whole vibe 💦", "Water bill worth it 😂",
                        "That glow though", "Hot water ran out for sure 😏"]),
        pack("morning", ["Best way to start the day ☀️", "Good morning indeed 😏", "Morning vibes on point",
                         "Who needs coffee 😂", "Rise and shine 🔥", "Late for work and worth it"]),
        pack("date night", ["Date night done right 🍷", "Dinner was just the appetizer 😏", "Dressed up to get undressed",
                            "Y'all know how to end a night", "Best date night ever", "The after party 🔥"]),
        pack("pov", ["The POV is crazy 😮‍💨", "Felt like I was there 👀", "Best angle ever", "Camera work on point 🎥",
                     "That view though", "POV goals"]),
        pack("dance", ["She can move 💃", "Rhythm on point", "The way she dances 😍", "Hypnotizing", "Body rolls for days",
                       "Put a song on and it's over 🎶"]),
        pack("tease", ["The tease is unreal 😩", "Stop playing with us 😂", "Slow and patient, I see you", "That smirk though 😏",
                       "She knows what she's doing", "Driving him crazy for real"]),
        pack("romantic", ["So much love in this ❤️", "Candles and everything 🕯️", "Slow and sweet 🥰", "This is intimacy",
                          "Romance isn't dead", "Y'all really love each other"]),
        pack("fit", ["Those gym hours paying off 💪", "Fit couple goals", "Abs for days", "Toned to perfection",
                     "The discipline shows", "Athletic and gorgeous 🔥"]),
        pack("tattoos", ["The ink is so sexy", "Tattoos looking right 🔥", "Inked and gorgeous", "Love the art on her",
                         "Tatted up and fine 😮‍💨"]),
        pack("redhead", ["Redheads are a different breed 🔥", "That red hair though 😍", "Ginger goddess", "Fire hair, fire everything"]),
        pack("blonde", ["Blonde bombshell 💛", "That blonde hair 😍", "Golden goddess", "Blondes do have more fun 😏"]),
        pack("brunette", ["Brunettes always win 🤎", "Those brown locks 😍", "Brunette beauty", "Dark hair, deadly vibes"]),
        pack("bedroom", ["The bedroom is the best room 😏", "Sheets never stood a chance", "Do not disturb 🚫", "Neighbors heard everything 😂",
                         "Late nights like this 🌙"])
    ]

    static func slang(_ tag: String, _ comments: [String]) -> CommentPack {
        CommentPack(id: "slang-" + Engagement.normalize(tag), tag: tag, comments: comments, style: "slang")
    }

    static let slangPacks: [CommentPack] = [
        slang("booty", ["that thang SAT 😭", "she got a whole donk back there", "the cake is caking 🎂", "bro is eating GOOD 🍑",
                        "how she fit in them jeans tho 😭", "i'd never get nothing done in that house fr", "she built like a stallion fr 🐎",
                        "the jiggle got me deceased 💀", "ass so fat it got its own zip code 😭", "now THAT'S a donk",
                        "back so big she need a permit 😭", "that's a blessing fr 🙏", "the way it moved 😩"]),
        slang("pawg", ["PAWG of the year no cap 🏆", "she white and THICK?? 😭", "bro found the rarest pokémon fr", "snow bunny got that donk 🐰",
                       "pawg energy all day", "how she got all that and she white 😭😭", "cornbread fed fr 😭🌽", "white girl with a donk is crazy work",
                       "bro hit the lottery 🎰", "she built different for real for real", "the pawg allegations are TRUE 😭"]),
        slang("bbw", ["big girls do it better fr 😮‍💨", "BBW supremacy 🙌", "all that woman 😍", "soft and gorgeous", "more to love and he know it",
                      "thick queens stay winning 👑", "plus size and fine as hell", "she carrying the whole timeline", "the softness 😩",
                      "big & beautiful is an understatement"]),
        slang("bbc", ["bro was blessed fr 😭", "she married UP fr", "now i see why she smiling like that 😭", "bro really said watch this 😭",
                      "king behavior 👑", "she knew exactly what she signed up for 😭", "bro the main character fr", "certified big dog energy 🐕",
                      "the confidence is crazy bro 😭", "he got her looking back like that 😭", "bro packing fr 😭"]),
        slang("snowbunny", ["snow bunny season ❄️🐰", "bro got him a snow bunny fr", "she not playing about him 😭", "❄️🐰🔥",
                            "snow bunny and she THICK?? 😭", "bro found the one fr"]),
        slang("thick", ["she thick asl", "thick thick 😮‍💨", "thighs for days fr", "thicker than a snicker 😭", "bro wife is THICK thick",
                        "them thighs could end me", "thickness got me weak 😩", "praying for a girl this thick 🙏", "slim thick perfection"]),
        slang("curvy", ["curves on curves 😮‍💨", "that shape is crazy", "hourglass ain't even the word", "the waist to hip ratio 😭",
                        "god took his time fr 🙏", "she shaped like a coke bottle"]),
        slang("wife", ["wifey on another level 😭", "hubby you winning fr", "married life looking GOOD 😭", "put a ring on it and he WON 💍",
                       "this why i'm getting married 😭", "wife material and then some", "bro wife is a whole 10", "she locked in fr ❤️"]),
        slang("husband", ["hubby know what he doing 😏", "bro is HIM", "she lucky lucky", "protect him at all costs 😭",
                          "husband of the year no cap", "he don't miss"]),
        slang("couple", ["y'all nasty 😭❤️", "bonnie and clyde fr", "y'all can't keep y'all hands off each other 😭", "couple goals for real for real",
                         "the chemistry is crazy work", "find you somebody who look at you like that", "y'all them ones"]),
        slang("lingerie", ["the fit is DEADLY", "she wrapped up like a gift 🎁", "lace got me in a chokehold", "victoria's secret who?",
                           "that set did NOT come to play", "who picked that out bc 🔥"]),
        slang("shower", ["water bill hitting different 😭", "steam on 💦", "wet and wild ok 😮‍💨", "shower sesh go crazy",
                         "y'all ran out of hot water fr 😭"]),
        slang("morning", ["good morning to HIM 😭", "best alarm clock ever", "late to work for THIS 😭", "morning routine go crazy",
                          "rise and grind type beat 😭"]),
        slang("date night", ["date night was the appetizer 😭", "the after party go crazy", "dinner and a show fr", "she dressed up just to get undressed 😏"]),
        slang("pov", ["this pov got me weak", "the angle is CRAZY", "felt like i was there 😭", "camera man deserve a raise 🎥", "pov: you won"]),
        slang("dance", ["she got moves twin", "throw it back queen 🍑", "she twerking for the timeline 😭", "the rhythm is crazy",
                        "she move like that?? 😭"]),
        slang("tease", ["she teasing him crazy 😭", "the patience he got is insane", "she know what she doing 😏", "stop playing with us 😭",
                        "the tease go crazy"]),
        slang("romantic", ["this the love i want fr", "y'all really in love 🥹", "soft life fr", "romance ain't dead 😭"]),
        slang("fit", ["gym paid off fr 💪", "abs and all that?? 😭", "fit couple goals", "the discipline shows twin"]),
        slang("tattoos", ["tatted & fine is a deadly combo", "the ink go crazy", "tats on her look right 🔥"]),
        slang("redhead", ["redheads hit different 🔥", "ginger and fine?? 😭", "that red hair got me"]),
        slang("blonde", ["blonde bombshell fr 💛", "blondes really have more fun 😭", "golden girl"]),
        slang("brunette", ["brunettes stay winning 🤎", "she brunette and BAD", "dark hair deadly vibes"]),
        slang("bedroom", ["neighbors heard EVERYTHING 😭", "do not disturb sign ON 🚫", "the sheets never stood a chance", "headboard taking damage 😭"])
    ]

    static func explicitPack(_ tag: String, _ comments: [String]) -> CommentPack {
        CommentPack(id: "explicit-" + Engagement.normalize(tag), tag: tag, comments: comments, style: "explicit")
    }

    /// 18+ packs (your pack, with a few more added in the same style). Used only on posts
    /// marked 18+, while 18+ mode is on.
    static let explicitPacks: [CommentPack] = [
        explicitPack("blowjob", ["she got bro seeing his ancestors 😭", "mf forgot what planet he on", "that eye contact would be my downfall", "bro is NOT coming back from this", "somebody check his pulse", "look at his face lmaoooo", "his soul left the building 😭", "bro gon be quiet for a week", "she said hold still 😭", "bro gripping the sheets for dear life"]),
        explicitPack("backshots", ["nah that arch is disrespectful asf", "bruh living better than all of us", "that camera angle ain't fair", "whoever filmed this knew what tf they was doing", "good LORD", "bro hit the damn lottery", "the sound effects alone 😭", "bro on a mission fr", "that arch got a degree", "somebody turn the bass down 😭"]),
        explicitPack("doggy", ["man wtf they putting in the food nowadays", "that arch needs to be studied", "she built like somebody's answered prayer", "ain't a respectful thought in my head", "gyattt damn", "my digital footprint is cooked", "the arch is architectural", "bro got the best seat in the house", "she ain't come to play", "my grandma would pray for me rn"]),
        explicitPack("cowgirl", ["somebody play pony by ginuwine 😂", "she said move tf out the way", "bro just happy to be there", "she running the whole damn operation", "yeehaw mf", "he ain't got a worry in the world", "she got him pinned fr", "bro letting her drive and it shows", "she the CEO today", "horse girl energy 🐎"]),
        explicitPack("reverse cowgirl", ["THE VIEW????", "man I know bro be thanking God", "whoever chose this angle deserves a raise", "respectfully, disrespectfully, all of the above", "that camera doing community service", "oh she showing tf out", "angle of the year 🏆", "bro got front row tickets", "that view is a public service", "she knew exactly where the camera was 😭"]),
        explicitPack("missionary", ["nah that eye contact would have me catching feelings", "bro looking at her like she the only woman on earth", "this the type of chemistry I need", "why am I smiling like an idiot", "somebody in love fr", "damn they're cute together tho", "classic never goes out of style", "the forehead kisses got me 🥹", "slow and serious fr", "they forgot the world existed"]),
        explicitPack("riding", ["somebody get her a cowboy hat 😭", "she ain't playing no damn games", "bro just along for the journey", "all that damn confidence", "this mf living a good life", "she got more stamina than me at the gym", "she put in WORK", "cardio queen fr", "bro just holding on 😭", "she don't need no help"]),
        explicitPack("standing", ["my knees could never", "tf kinda core strength is this", "bro been hitting the gym for a reason", "my back hurt just watching", "somebody call the olympic committee", "couldn't be me with my weak ass legs", "bro deadlifting for real", "strength and conditioning type beat", "his legs deserve a sponsorship", "physics teacher shaking rn"]),
        explicitPack("spooning", ["this why I ain't getting out of bed", "morning plans officially cancelled", "y'all sleeping on this category", "cozy as hell", "this and a rainy morning", "ain't nobody answering that alarm", "lazy sunday type beat", "coziest shit i've seen all week", "y'all not getting up till noon"]),
        explicitPack("69", ["teamwork going crazy 😂", "finally some equality around here", "both employees working overtime", "mathematics was never my strong suit", "somebody said equal opportunity lmfao", "efficiency at its finest", "group project and both did their part 😂", "teamwork makes the dream work fr", "most fair thing i've ever seen"]),
        explicitPack("quickie", ["bro got a shift at 8", "lunch break activities is crazy", "ain't even turn the tv off 😭", "mf on a tight schedule", "somebody got somewhere to be", "punctuality is important apparently", "in and out like a drive thru 😭", "speedrun any%", "set a timer and still won"]),
        explicitPack("sloppy", ["absolutely zero composure", "nah they wild asf", "ain't nobody thinking straight", "they forgot that damn camera existed", "not a single ounce of professionalism 😂", "whole situation chaotic", "y'all need a mop 😭", "manners left the chat", "chaos is the whole vibe"]),
        explicitPack("facial", ["that ending caught me off guard ngl", "her reaction got me weak", "the facial expression afterward 😭", "well damn", "nobody warned me about the ending", "bro lmaoooo", "plot twist ending 😭", "the finale was crazy", "she ain't even flinch"]),
        explicitPack("creampie", ["bro gonna be buying a minivan soon 😂", "somebody check the calendar", "that man smiling a little too hard", "ain't no way bruh", "well that's one way to end a video", "these comments finna be diabolical", "baby shower invites in the mail 😭", "bro said no plan B", "that ending is a lifestyle choice"]),
        explicitPack("toys", ["she got the whole damn inventory", "amazon prime came in clutch", "how much that electricity bill", "mf got accessories", "the setup is crazy lmao", "somebody been shopping", "batteries not included 😭", "she got a whole arsenal", "bro got competition fr"]),
        explicitPack("roleplay", ["she deserve an oscar for this shit", "bro did NOT break character", "where tf did they get the costumes", "method acting going crazy", "netflix better take notes", "somebody give these mfs a production budget", "the script went crazy", "award season loading", "y'all practicing for a sequel?"])
    ]

    static var explicitTags: [String] { explicitPacks.map(\.tag) }

    /// General 18+ comments for any 18+ post, whatever its tags.
    static let universal18: [String] = [
        "she fine as a mf",
        "i'd embarrass myself ngl",
        "respectfully i ain't being respectful",
        "she could ruin my credit and i'd apologize",
        "down horrendous rn",
        "mannnnn listen",
        "i'm no better than a man",
        "lord i see what you do for others",
        "whatever bro did to deserve her I need the tutorial",
        "my screen time finna be ridiculous",
        "she got me acting ignorant",
        "i'd fold so damn fast",
        "this woman is a national treasure",
        "nah delete my account after this",
        "somebody confiscate my phone",
        "i'm looking disrespectfully idc",
        "the shit I wanna say would get me banned",
        "generational levels of fine",
        "bro better never fumble",
        "I ain't got no shame anymore",
        "what a beautiful day to have eyes",
        "god damn god damn GOD DAMN",
        "nah i'm sick 😭",
        "i'm finna mind my business before I get in trouble",
        "i need to go touch grass after this",
        "this not safe for my mental",
        "y'all tryna get me in trouble",
        "who let y'all be this nasty 😭",
        "i'm telling my pastor 😭",
        "my phone getting hot for no reason",
        "i'm putting my phone face down",
        "the devil working overtime on my feed",
        "i ain't seen nothing 👀",
        "thank you for your service 🫡",
        "y'all should've charged for this",
        "nah this ain't fair to the single people"
    ]

    static let builtIn: [CommentPack] = slangPacks + classic + explicitPacks
}

extension LibraryStore {
    var simulated: Bool { settings.simulatedEngagement }

    /// Likes to show, or nil when simulated engagement is off.
    func shownLikes(_ p: Post) -> Int? { simulated ? Engagement.likes(p) : nil }
    func shownViews(_ p: Post) -> Int { simulated ? Engagement.views(p) : p.viewCount }
    func shownComments(_ p: Post) -> Int {
        guard simulated else { return commentCount(p.id) }
        return p.commentTotal ?? (commentCount(p.id) + Engagement.generatedCommentTotal(p))
    }

    func commentPool(_ p: Post) -> Engagement.Pool {
        Engagement.pool(for: (tags(of: p) + categories(of: p)).map(\.name), packs: commentPacks, style: settings.commentStyle,
                        explicit: settings.explicitMode && (p.explicit ?? false))
    }

    func fakeComments(_ p: Post, limit: Int = 40) -> [Engagement.FakeComment] {
        guard simulated else { return [] }
        return Engagement.comments(p, pool: commentPool(p), likeOverrides: doc.fakeCommentLikes ?? [:],
                                   hidden: Set(doc.hiddenFakeComments ?? []), limit: limit)
    }
}
