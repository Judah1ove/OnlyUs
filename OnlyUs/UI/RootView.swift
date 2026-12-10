import SwiftUI

// First build check only; replaced by the full app shell.
struct RootView: View {
    @EnvironmentObject private var store: LibraryStore
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 16) {
                Wordmark()
                Text("\(store.posts.count) posts").foregroundStyle(.secondary)
            }
        }
    }
}
