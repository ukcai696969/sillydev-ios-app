import SwiftUI

@main
struct SillyDevApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            Group {
                if appState.isAuthenticated {
                    MainTabView()
                } else {
                    OnboardingView()
                }
            }
            .environmentObject(appState)
            .preferredColorScheme(.dark)
            .tint(Theme.accent)
        }
    }
}

struct MainTabView: View {
    var body: some View {
        TabView {
            ServerListView()
                .tabItem {
                    Label("Servers", systemImage: "server.rack")
                }

            AccountView()
                .tabItem {
                    Label("Account", systemImage: "person.crop.circle")
                }
        }
    }
}
