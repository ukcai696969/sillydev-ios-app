import SwiftUI

struct AccountView: View {
    @EnvironmentObject private var appState: AppState

    @State private var account: Account?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var pendingSignOut: SignOutAction?

    private enum SignOutAction {
        case signOut
        case changeKey

        var title: String {
            switch self {
            case .signOut: return "Sign out?"
            case .changeKey: return "Change API key?"
            }
        }

        var confirmTitle: String {
            switch self {
            case .signOut: return "Sign Out"
            case .changeKey: return "Change API Key"
            }
        }

        var message: String {
            switch self {
            case .signOut:
                return "Your API key will be removed from this device. You'll need it again to sign back in."
            case .changeKey:
                return "You'll be signed out so you can enter a different API key. Your current key will be removed from this device."
            }
        }
    }

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        switch (version, build) {
        case let (version?, build?) where version != build:
            return "\(version) (\(build))"
        case let (version?, _):
            return version
        case let (_, build?):
            return build
        default:
            return "—"
        }
    }

    // Pushed from Home, which provides the NavigationStack — this view
    // deliberately does not create its own, so the links below push onto
    // Home's stack.
    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            VStack(spacing: 0) {
                if let errorMessage, account != nil {
                    ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                }
                content
            }
        }
        .navigationTitle("Account")
        .confirmationDialog(
            pendingSignOut?.title ?? "",
            isPresented: signOutConfirmationBinding,
            titleVisibility: .visible
        ) {
            if let pendingSignOut {
                Button(pendingSignOut.confirmTitle, role: .destructive) {
                    appState.signOut()
                }
            }
            Button("Cancel", role: .cancel) { pendingSignOut = nil }
        } message: {
            Text(pendingSignOut?.message ?? "")
        }
        .task { await load() }
    }

    // MARK: - Subviews

    @ViewBuilder
    private var content: some View {
        if isLoading && account == nil {
            LoadingView(message: "Loading account…")
        } else if let account {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    profileCard(account)
                    detailsCard(account)
                    exploreCard
                    panelCard
                    aboutCard
                    actionsCard
                }
                .padding(16)
            }
            .refreshable { await load() }
        } else {
            ScrollView {
                VStack(spacing: 16) {
                    EmptyStateView(
                        systemImage: "person.crop.circle.badge.exclamationmark",
                        title: "Couldn't load your account",
                        message: errorMessage ?? "Pull to refresh, or check your API key in the panel."
                    )
                    Button {
                        Task { await load() }
                    } label: {
                        Label("Try Again", systemImage: "arrow.clockwise")
                            .bold()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .background(Theme.accent)
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 16)
                }
                .padding(.top, 40)
            }
            .refreshable { await load() }
        }
    }

    private func profileCard(_ account: Account) -> some View {
        HStack(spacing: 14) {
            Text(initials(for: account))
                .font(.title2.bold())
                .foregroundColor(.white)
                .frame(width: 58, height: 58)
                .background(
                    LinearGradient(
                        colors: [Theme.accent, Theme.accentSecondary],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text(account.fullName.isEmpty ? account.username : account.fullName)
                    .font(.title3.bold())
                    .foregroundColor(.primary)
                    .lineLimit(1)

                Text("@\(account.username)")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .lineLimit(1)

                Text(account.email)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .textSelection(.enabled)

                if account.isAdmin {
                    Label("Admin", systemImage: "shield.fill")
                        .font(.caption2.bold())
                        .foregroundColor(.yellow)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.yellow.opacity(0.15))
                        .clipShape(Capsule())
                        .padding(.top, 2)
                }
            }

            Spacer()
        }
        .padding(16)
        .cardStyle()
    }

    private func detailsCard(_ account: Account) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader("Account Details")
                .padding(.bottom, 8)
            detailRow(label: "Username", value: account.username)
            Divider().overlay(Theme.cardBorder)
            detailRow(label: "Email", value: account.email)
            Divider().overlay(Theme.cardBorder)
            detailRow(
                label: "Name",
                value: account.fullName.isEmpty ? "—" : account.fullName
            )
            Divider().overlay(Theme.cardBorder)
            detailRow(label: "Role", value: account.isAdmin ? "Admin" : "User")
            Divider().overlay(Theme.cardBorder)
            detailRow(label: "User ID", value: "\(account.id)")
        }
        .padding(16)
        .cardStyle()
    }

    /// Activity, sessions, email preferences, folders and monitoring.
    private var exploreCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader("Your Account")
                .padding(.bottom, 8)
            exploreRow(
                systemImage: "clock.arrow.circlepath",
                title: "Activity",
                subtitle: "Recent actions on your account"
            ) { AccountActivityView() }
            Divider().overlay(Theme.cardBorder)
            exploreRow(
                systemImage: "laptopcomputer.and.iphone",
                title: "Sessions",
                subtitle: "Browsers signed in to your account"
            ) { AccountSessionsView() }
            Divider().overlay(Theme.cardBorder)
            exploreRow(
                systemImage: "envelope.fill",
                title: "Email Preferences",
                subtitle: "Which emails the panel sends you"
            ) { NotificationPreferencesView() }
            Divider().overlay(Theme.cardBorder)
            exploreRow(
                systemImage: "folder.fill",
                title: "Folders",
                subtitle: "Dashboard folders for your servers"
            ) { AccountFoldersView() }
            Divider().overlay(Theme.cardBorder)
            exploreRow(
                systemImage: "waveform.path.ecg",
                title: "Monitoring",
                subtitle: "Errors, requests and events for your projects"
            ) { MonitoringView() }
        }
        .padding(16)
        .cardStyle()
    }

    private func exploreRow<Destination: View>(
        systemImage: String,
        title: String,
        subtitle: String,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .foregroundColor(Theme.accentSecondary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundColor(.secondary)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var panelCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader("Panel")
                .padding(.bottom, 8)

            if let panelURL = URL(string: "https://sillydev.co.uk/panel") {
                Link(destination: panelURL) {
                    HStack(spacing: 12) {
                        Image(systemName: "safari.fill")
                            .foregroundColor(Theme.accentSecondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Open Silly Development Panel")
                                .font(.subheadline.weight(.medium))
                                .foregroundColor(.primary)
                            Text("sillydev.co.uk/panel")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.caption.bold())
                            .foregroundColor(.secondary)
                    }
                    .contentShape(Rectangle())
                }
            }
        }
        .padding(16)
        .cardStyle()
    }

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader("About")
                .padding(.bottom, 8)
            detailRow(label: "App", value: "SillyDev")
            Divider().overlay(Theme.cardBorder)
            detailRow(label: "Version", value: appVersion)
            Divider().overlay(Theme.cardBorder)
            detailRow(label: "Service", value: "Silly Development")
        }
        .padding(16)
        .cardStyle()
    }

    private var actionsCard: some View {
        VStack(spacing: 10) {
            Button {
                pendingSignOut = .changeKey
            } label: {
                Label("Change API Key", systemImage: "key.fill")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
            }
            .background(Color.white.opacity(0.08))
            .foregroundColor(.primary)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            Button(role: .destructive) {
                pendingSignOut = .signOut
            } label: {
                Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
            }
            .background(Color.red.opacity(0.15))
            .foregroundColor(.red)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(16)
        .cardStyle()
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption.bold())
            .foregroundColor(.secondary)
            .textCase(.uppercase)
    }

    private func detailRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.subheadline)
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.subheadline)
                .foregroundColor(.primary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .padding(.vertical, 9)
    }

    // MARK: - Helpers

    private func initials(for account: Account) -> String {
        let first = account.firstName.first.map(String.init) ?? ""
        let last = account.lastName.first.map(String.init) ?? ""
        let combined = (first + last).uppercased()
        if !combined.isEmpty { return combined }
        return account.username.first.map { String($0).uppercased() } ?? "?"
    }

    private var signOutConfirmationBinding: Binding<Bool> {
        Binding(
            get: { pendingSignOut != nil },
            set: { if !$0 { pendingSignOut = nil } }
        )
    }

    // MARK: - Actions

    @MainActor
    private func load() async {
        if account == nil { isLoading = true }
        defer { isLoading = false }
        do {
            account = try await APIClient.shared.account()
            errorMessage = nil
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func handle(_ error: Error) {
        if let apiError = error as? APIError, case .unauthorized = apiError {
            appState.signOut()
            return
        }
        errorMessage = error.localizedDescription
    }
}
