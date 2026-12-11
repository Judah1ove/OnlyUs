import SwiftUI
import PhotosUI

struct ProfileView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var nav: AppNav
    @Environment(\.accent) private var accent
    @State private var tab = 0

    var body: some View {
        let s = store.settings
        let posts = store.posts
        ZStack {
            ScreenBackground()
            ScrollView {
                VStack(spacing: 0) {
                    ZStack(alignment: .topTrailing) {
                        banner
                        GlassIconButton(systemImage: "gearshape", size: 40) { nav.push(.settings) }
                            .padding(.trailing, 16).padding(.top, 6)
                    }
                    HStack(alignment: .bottom) {
                        ProfileAvatar(size: 92)
                            .background(Circle().fill(Color.black))
                        Spacer()
                        Button { nav.push(.editProfile) } label: {
                            Text("Edit profile").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                                .padding(.horizontal, 16).padding(.vertical, 9)
                                .glass(radius: 18)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .offset(y: -40)
                    .padding(.bottom, -40)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(s.displayName.isEmpty ? "Only Us" : s.displayName).font(.title2.weight(.heavy)).foregroundStyle(.white)
                        Text(s.atHandle).font(.subheadline).foregroundStyle(Theme.dim)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.top, 10)

                    stats(posts).padding(.horizontal, 16).padding(.top, 14)

                    VStack(spacing: 0) {
                        NavRow(icon: "square.grid.2x2", title: "Library management", detail: "\(posts.count)") { nav.push(.library) }
                        Divider().overlay(Color.white.opacity(0.06))
                        NavRow(icon: "heart", title: "Liked", detail: "\(posts.filter(\.liked).count)") { nav.push(.liked) }
                        Divider().overlay(Color.white.opacity(0.06))
                        NavRow(icon: "clock.arrow.circlepath", title: "History") { nav.push(.history) }
                        Divider().overlay(Color.white.opacity(0.06))
                        NavRow(icon: "rectangle.stack", title: "Collections", detail: "\(store.doc.collections.count)") { nav.push(.collectionManager) }
                    }
                    .glass(radius: 18)
                    .padding(.horizontal, 16).padding(.top, 16)

                    if !store.doc.collections.isEmpty { collectionsRow }

                    CategorySelector(options: ["Posts", "Videos", "Photos", "Liked"], selection: $tab)
                        .padding(.top, 20).padding(.bottom, 12)

                    let shown: [Post] = {
                        let sorted = Discovery.sort(posts, .recent, seed: 0)
                        switch tab {
                        case 1: return sorted.filter(\.hasVideo)
                        case 2: return sorted.filter { !$0.hasVideo }
                        case 3: return Discovery.sort(posts.filter(\.liked), .liked, seed: 0)
                        default: return sorted
                        }
                    }()
                    if shown.isEmpty {
                        EmptyStateView(title: "Nothing here yet", message: "Posts you add will show up on your profile.",
                                       actionTitle: posts.isEmpty ? "Add media" : nil) { nav.showAdd = true }
                    } else {
                        PostGrid(posts: shown) { nav.push(.viewer($0.id)) }
                    }
                }
                .padding(.bottom, 110)
            }
        }
    }

    private var banner: some View {
        let v = store.settings.bannerVersion
        return ZStack {
            LinearGradient(colors: [accent.opacity(0.55), Theme.plum, .black], startPoint: .topLeading, endPoint: .bottomTrailing)
            if v > 0 { VaultImage(key: "banner:\(v)", background: .clear) }
            LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom)
        }
        .frame(height: 200)
        .frame(maxWidth: .infinity)
        .clipped()
    }

    private func stats(_ posts: [Post]) -> some View {
        let videos = posts.reduce(0) { $0 + $1.videoItems.count }
        let photos = posts.reduce(0) { $0 + $1.items.count } - videos
        let liked = posts.filter(\.liked).count
        return HStack(spacing: 0) {
            stat("\(posts.count)", "Posts")
            stat("\(videos)", "Videos")
            stat("\(photos)", "Photos")
            if store.simulated {
                stat(Format.count(posts.reduce(0) { $0 + Engagement.likes($1) }), "Likes")
            } else {
                stat("\(liked)", "Liked")
            }
        }
        .padding(.vertical, 12)
        .glass(radius: 18)
    }

    private func stat(_ n: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(n).font(.headline.weight(.heavy)).foregroundStyle(.white)
            Text(label).font(.caption).foregroundStyle(Theme.dim)
        }
        .frame(maxWidth: .infinity)
    }

    private var collectionsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(store.doc.collections) { c in
                    let members = store.posts.filter { $0.collectionIds.contains(c.id) }
                    Button { nav.push(.collection(c.id)) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            VaultImage(key: members.first?.coverKey)
                                .frame(width: 150, height: 96)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            Text(c.name).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                            Text("\(members.count) post\(members.count == 1 ? "" : "s")").font(.caption2).foregroundStyle(Theme.dim)
                        }
                        .frame(width: 150, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 16)
    }
}

struct EditProfileView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var handle = ""
    @State private var avatarItem: PhotosPickerItem?
    @State private var bannerItem: PhotosPickerItem?
    @State private var loaded = false

    var body: some View {
        ZStack {
            ScreenBackground()
            VStack(spacing: 0) {
                ScreenHeader(title: "Edit profile") {
                    Button("Save") { save() }.font(.headline)
                }
                Form {
                    Section {
                        HStack(spacing: 16) {
                            ProfileAvatar(size: 72)
                            VStack(alignment: .leading, spacing: 10) {
                                PhotosPicker(selection: $avatarItem, matching: .images) {
                                    Label("Choose profile photo", systemImage: "person.crop.circle")
                                }
                                if store.settings.avatarVersion > 0 {
                                    Button("Remove photo", role: .destructive) { store.setProfileImage(avatar: true, jpeg: nil) }
                                }
                            }
                        }
                        PhotosPicker(selection: $bannerItem, matching: .images) {
                            Label("Choose banner image", systemImage: "photo.on.rectangle")
                        }
                        if store.settings.bannerVersion > 0 {
                            Button("Remove banner", role: .destructive) { store.setProfileImage(avatar: false, jpeg: nil) }
                        }
                    } footer: {
                        Text("Profile images are encrypted and stored only inside Only Us.")
                    }
                    .listRowBackground(Color.white.opacity(0.06))

                    Section("Name") {
                        TextField("Display name", text: $name)
                        HStack(spacing: 2) {
                            Text("@").foregroundStyle(Theme.dim)
                            TextField("username", text: $handle)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.06))
                }
                .scrollContentBackground(.hidden)
            }
        }
        .onAppear {
            guard !loaded else { return }
            name = store.settings.displayName
            handle = store.settings.handle
            loaded = true
        }
        .onChange(of: avatarItem) { item in load(item, avatar: true) }
        .onChange(of: bannerItem) { item in load(item, avatar: false) }
    }

    private func load(_ item: PhotosPickerItem?, avatar: Bool) {
        guard let item else { return }
        Task {
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let img = ImageCache.downsample(data, maxPixel: avatar ? 600 : 1600),
                  let jpeg = img.jpegData(compressionQuality: 0.88) else {
                store.notify("That image couldn't be used")
                return
            }
            store.setProfileImage(avatar: avatar, jpeg: jpeg)
            if avatar { avatarItem = nil } else { bannerItem = nil }
        }
    }

    private func save() {
        store.updateSettings { s in
            s.displayName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            s.handle = handle.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "@", with: "")
        }
        store.notify("Profile saved")
        dismiss()
    }
}
