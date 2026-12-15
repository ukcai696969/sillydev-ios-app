import SwiftUI
import UIKit

@main
struct SillyDevApp: App {
    @StateObject private var appState = AppState()

    init() {
        Self.configureBarAppearances()
    }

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

    /// Dark purple tab bar / navigation bar to match the SillyDev web UI
    /// (iOS 16-safe appearance APIs). Colours mirror `Theme` in
    /// Components.swift.
    private static func configureBarAppearances() {
        // Theme.background (~#14101F) and a lighter purple for the tab bar.
        let background = UIColor(red: 0.08, green: 0.06, blue: 0.12, alpha: 1)
        let tabBarBackground = UIColor(red: 0.10, green: 0.07, blue: 0.17, alpha: 1)
        let hairline = UIColor.white.withAlphaComponent(0.09)
        // Lighter than Theme.accent so the selected tab stays readable.
        let selected = UIColor(red: 0.62, green: 0.48, blue: 1.0, alpha: 1)
        let unselected = UIColor.white.withAlphaComponent(0.55)

        let tabAppearance = UITabBarAppearance()
        tabAppearance.configureWithOpaqueBackground()
        tabAppearance.backgroundColor = tabBarBackground
        tabAppearance.shadowColor = hairline

        let itemAppearance = UITabBarItemAppearance()
        itemAppearance.normal.iconColor = unselected
        itemAppearance.normal.titleTextAttributes = [.foregroundColor: unselected]
        itemAppearance.selected.iconColor = selected
        itemAppearance.selected.titleTextAttributes = [.foregroundColor: selected]
        tabAppearance.stackedLayoutAppearance = itemAppearance
        tabAppearance.inlineLayoutAppearance = itemAppearance
        tabAppearance.compactInlineLayoutAppearance = itemAppearance

        UITabBar.appearance().standardAppearance = tabAppearance
        UITabBar.appearance().scrollEdgeAppearance = tabAppearance

        let navAppearance = UINavigationBarAppearance()
        navAppearance.configureWithOpaqueBackground()
        navAppearance.backgroundColor = background
        navAppearance.shadowColor = hairline
        navAppearance.titleTextAttributes = [.foregroundColor: UIColor.white]
        navAppearance.largeTitleTextAttributes = [.foregroundColor: UIColor.white]

        UINavigationBar.appearance().standardAppearance = navAppearance
        UINavigationBar.appearance().scrollEdgeAppearance = navAppearance
        UINavigationBar.appearance().compactAppearance = navAppearance
    }
}

struct MainTabView: View {
    var body: some View {
        TabView {
            HomeView()
                .tabItem {
                    Label("Home", systemImage: "house")
                }

            ServerListView()
                .tabItem {
                    Label("Servers", systemImage: "server.rack")
                }

            DatabasesView()
                .tabItem {
                    Label("Databases", systemImage: "cylinder.split.1x2")
                }

            BillingView()
                .tabItem {
                    Label("Billing", systemImage: "creditcard")
                }
        }
    }
}
