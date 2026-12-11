import SwiftUI

/// Shown after picking media: choose how the picks become posts, then import.
struct ImportSheet: View {
    let sources: [PickedSource]
    var fromShare = false
    var onCancel: (() -> Void)? = nil
    var completion: ((Set<Int>) -> Void)? = nil
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var importer: Importer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent
    @State private var options = ImportOptions()
    @State private var started = false

    var body: some View {
        let videos = sources.filter { $0.isVideo }.count
        let photos = sources.count - videos
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "lock.shield").font(.title2).foregroundStyle(accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(summary(videos: videos, photos: photos)).font(.headline)
                            Text(fromShare ? "Shared to Only Us. Finish importing to encrypt them into your library. Your originals stay untouched."
                                           : "Copied into Only Us and encrypted. Your originals stay untouched.")
                                .font(.caption).foregroundStyle(Theme.dim)
                        }
                    }
                }
                .listRowBackground(Color.white.opacity(0.06))

                if sources.count > 1 {
                    Section("Posts") {
                        Picker("Create", selection: $options.grouping) {
                            Text("\(sources.count) separate posts").tag(Grouping.separate)
                            Text("One post with \(sources.count) items").tag(Grouping.single)
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                    .listRowBackground(Color.white.opacity(0.06))
                }

                Section {
                    TextField("Title (optional)", text: $options.title)
                    if !store.doc.presets.isEmpty {
                        Toggle("Use a random title preset", isOn: $options.randomPreset)
                            .disabled(!options.title.trimmingCharacters(in: .whitespaces).isEmpty)
                        Menu {
                            ForEach(store.doc.presets) { p in Button(p.text) { options.title = p.text } }
                        } label: {
                            Label("Choose a preset", systemImage: "text.badge.star")
                        }
                    }
                    TextField("Description (optional)", text: $options.description, axis: .vertical)
                        .lineLimit(1...4)
                } header: {
                    Text("Details")
                } footer: {
                    Text("Titles can use {n}, {count}, {date}, {type} and {name}. Leave empty for no title.")
                }
                .listRowBackground(Color.white.opacity(0.06))

                Section {
                    LabelTokenField(title: "Tags", kind: .tag, names: $options.tags)
                    LabelTokenField(title: "Categories", kind: .category, names: $options.categories)
                }
                .listRowBackground(Color.white.opacity(0.06))

                if !store.doc.collections.isEmpty {
                    Section("Add to collections") {
                        ForEach(store.doc.collections) { c in
                            Button {
                                if let i = options.collectionIds.firstIndex(of: c.id) { options.collectionIds.remove(at: i) }
                                else { options.collectionIds.append(c.id) }
                            } label: {
                                HStack {
                                    Text(c.name).foregroundStyle(.white)
                                    Spacer()
                                    Image(systemName: options.collectionIds.contains(c.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(options.collectionIds.contains(c.id) ? accent : Theme.dim)
                                }
                            }
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.06))
                }

                Section {
                    Toggle("Like right away", isOn: $options.liked)
                    if store.settings.explicitMode {
                        Toggle("18+ post", isOn: $options.explicit)
                    }
                } footer: {
                    if store.settings.explicitMode { Text("18+ posts get 18+ comments, including your 18+ packs for their tags.") }
                }
                .listRowBackground(Color.white.opacity(0.06))
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(fromShare ? "Shared to Only Us" : "Import")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(fromShare ? "Later" : "Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import") {
                        started = true
                        importer.start(sources, options: options, completion: completion)
                        dismiss()
                    }
                    .fontWeight(.bold)
                    .disabled(importer.progress?.running == true)
                }
            }
        }
        .onDisappear { if !started { onCancel?() } }
    }

    private func summary(videos: Int, photos: Int) -> String {
        var parts: [String] = []
        if videos > 0 { parts.append(videos == 1 ? "1 video" : "\(videos) videos") }
        if photos > 0 { parts.append(photos == 1 ? "1 photo" : "\(photos) photos") }
        return parts.joined(separator: " and ")
    }
}
