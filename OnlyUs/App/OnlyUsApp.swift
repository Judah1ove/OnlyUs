import SwiftUI

enum VaultState {
    case opening
    case ready(LibraryStore, PlayerController, Importer)
    case failed(String)
}

@MainActor
final class AppModel: ObservableObject {
    @Published var state: VaultState = .opening

    func open() {
        state = .opening
        do {
            let vault = try Vault()
            let store = try LibraryStore(vault: vault)
            state = .ready(store, PlayerController(store: store), Importer(store: store))
        } catch {
            // Never reset or erase the library: show the problem and keep everything on disk.
            state = .failed(error.localizedDescription)
        }
    }
}

@main
struct OnlyUsApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            Group {
                switch model.state {
                case .opening:
                    SplashView().task { model.open() }
                case .ready(let store, let player, let importer):
                    RootView()
                        .environmentObject(store)
                        .environmentObject(player)
                        .environmentObject(importer)
                case .failed(let message):
                    VaultErrorView(message: message) { model.open() }
                }
            }
            .preferredColorScheme(.dark)
        }
    }
}

struct SplashView: View {
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            OUMonogram(height: 44)
        }
    }
}

struct VaultErrorView: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                OUMonogram(height: 36)
                Text("Only Us couldn't open your library").font(.title2.bold()).foregroundStyle(.white)
                Text(message).foregroundStyle(.secondary)
                Text("Only Us never resets or erases your library when something goes wrong. Your encrypted files are still on this iPhone.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Try again", action: retry)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.pink)
            }
            .padding(28)
        }
    }
}
