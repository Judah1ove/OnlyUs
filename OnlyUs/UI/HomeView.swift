import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var nav: AppNav
    @State private var sort: SortMode = .recent
    @State private var discoverSeed = UInt64.random(in: 1...UInt64.max)
    @State private var confirmExplicit = false

    private let sections = ["Home", "Discover", "Videos", "Photos"]

    var body: some View {
        ZStack {
            ScreenBackground()
            ScrollView {
                VStack(spacing: 16) {
                    header
                    CategorySelector(options: sections, selection: $nav.homeSection)
                    if store.posts.isEmpty {
                        EmptyStateView(title: "Your private library",
                                       message: "Add photos and videos from your iPhone. They're copied into Only Us, encrypted, and never leave this device.",
                                       actionTitle: "Add media") { nav.showAdd = true }
                    } else {
                        content
                    }
                }
                .padding(.bottom, 110)
            }
            .refreshable { discoverSeed = UInt64.random(in: 1...UInt64.max) }
        }
        .alert("Turn on Explicit mode?", isPresented: $confirmExplicit) {
            Button("Cancel", role: .cancel) {}
            Button("OK") { store.updateSettings { $0.explicitMode = true } }
        } message: {
            Text("Explicit mode switches tags and random comments to your explicit comment packs. Make sure only the two of you can see this screen.")
        }
    }

    private var header: some View {
        HStack {
            Wordmark()
            Spacer()
            Button {
                if store.settings.explicitMode { store.updateSettings { $0.explicitMode = false } } else { confirmExplicit = true }
            } label: {
                Text("18+").font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).frame(height: 32)
                    .background(Capsule().fill(store.settings.explicitMode ? Theme.accent(store.settings.accentHex) : Color.white.opacity(0.1)))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(store.settings.explicitMode ? "Explicit mode on" : "Explicit mode off")
            GlassIconButton(systemImage: "plus", size: 40) { nav.showAdd = true }
                .accessibilityLabel("Add media")
            GlassIconButton(systemImage: "magnifyingglass", size: 40) { nav.push(.search) }
                .accessibilityLabel("Search")
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    @ViewBuilder private var content: some View {
        let posts = store.posts
        let trending = Discovery.trendingIds(posts)
        switch nav.homeSection {
        case 0:
            let cont = Discovery.continueWatching(posts)
            if !cont.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle(text: "Continue watching").padding(.horizontal, 16)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(cont.prefix(12)) { p in
                                CompactCard(post: p) { open(p) }.frame(width: 220)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
            }
            let collections = store.doc.collections.filter { c in posts.contains { $0.collectionIds.contains(c.id) } }
            if !collections.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(collections) { c in
                            Chip(text: c.name) { nav.push(.collection(c.id)) }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            let rec = Discovery.recommended(posts, personalization: store.settings.personalization, seed: store.sessionSeed, limit: 6)
            let recIds = Set(rec.map(\.id))
            PostFeed(posts: rec + Discovery.sort(posts.filter { !recIds.contains($0.id) }, .recent, seed: 0), trending: trending, open: open)
        case 1:
            PostFeed(posts: Discovery.discover(posts, seed: discoverSeed), trending: trending, open: open)
        case 2:
            let videos = posts.filter { $0.hasVideo }
            sortBar(count: videos.count, noun: "video")
            if videos.isEmpty {
                EmptyStateView(title: "No videos yet", message: "Videos you add will show up here.")
            } else {
                PostFeed(posts: Discovery.sort(videos, sort, seed: store.sessionSeed), trending: trending, open: open)
            }
        default:
            let photos = posts.filter { !$0.hasVideo }
            sortBar(count: photos.count, noun: "post")
            if photos.isEmpty {
                EmptyStateView(title: "No photos yet", message: "Photos and photo sets you add will show up here.")
            } else {
                PostFeed(posts: Discovery.sort(photos, sort, seed: store.sessionSeed), trending: trending, open: open)
            }
        }
    }

    private func sortBar(count: Int, noun: String) -> some View {
        HStack {
            Text(count == 1 ? "1 \(noun)" : "\(count) \(noun)s").font(.subheadline).foregroundStyle(Theme.dim)
            Spacer()
            Menu {
                Picker("Sort", selection: $sort) {
                    ForEach(SortMode.allCases) { Text($0.rawValue).tag($0) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(sort.rawValue)
                    Image(systemName: "chevron.down").font(.caption.weight(.bold))
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .glass(radius: 12)
            }
        }
        .padding(.horizontal, 16)
    }

    private func open(_ p: Post) {
        #if DEBUG
        NSLog("[OU] card tapped \(p.title)")
        #endif
        nav.push(.viewer(p.id))
    }
}

struct SearchView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var nav: AppNav
    @State private var query = ""

    var body: some View {
        ZStack {
            ScreenBackground()
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    BackButton()
                    GlassSearchField(placeholder: "Search titles, tags, collections", text: $query, autofocus: true)
                }
                .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)

                ScrollView {
                    if query.trimmingCharacters(in: .whitespaces).isEmpty {
                        browse
                    } else {
                        let results = Discovery.search(store.posts, query: query, store: store)
                        if results.isEmpty {
                            EmptyStateView(title: "No matches", message: "Try another word, tag or collection name.")
                        } else {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("\(results.count) result\(results.count == 1 ? "" : "s")")
                                    .font(.subheadline).foregroundStyle(Theme.dim).padding(.horizontal, 16)
                                PostGrid(posts: results) { nav.push(.viewer($0.id)) }
                            }
                        }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
    }

    @ViewBuilder private var browse: some View {
        VStack(alignment: .leading, spacing: 18) {
            let cats = store.labels(.category)
            if !cats.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle(text: "Categories")
                    LabelChips(labels: cats)
                }
            }
            let tags = store.labels(.tag)
            if !tags.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle(text: "Tags")
                    LabelChips(labels: tags)
                }
            }
            if !store.doc.collections.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle(text: "Collections")
                    FlowLayout(spacing: 6) {
                        ForEach(store.doc.collections) { c in Chip(text: c.name) { nav.push(.collection(c.id)) } }
                    }
                }
            }
            if cats.isEmpty && tags.isEmpty && store.doc.collections.isEmpty {
                Text("Search looks through titles, descriptions, tags, categories, collections and file names — all on this iPhone.")
                    .font(.subheadline).foregroundStyle(Theme.dim)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 40)
    }
}

struct BackButton: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View { GlassIconButton(systemImage: "chevron.left", size: 40) { dismiss() } }
}
