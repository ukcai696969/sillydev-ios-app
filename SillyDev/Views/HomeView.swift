import SwiftUI

// MARK: - HomeView
//
// Dashboard tab: greeting/account header, balance summary, quick
// actions and a server overview. Each section loads independently so
// a billing failure never blanks the whole screen.

struct HomeView: View {
    @EnvironmentObject private var appState: AppState

    @State private var servers: [Server] = []
    /// Live resources keyed by server UUID (how `allResources` answers).
    @State private var resourcesByUUID: [String: ServerResources] = [:]
    @State private var billing: BillingOverview?
    @State private var billingError: String?
    @State private var serversError: String?
    @State private var isLoading = true
    @State private var hasLoaded = false

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 16) {
                        greetingCard
                        balanceCard
                        quickActions
                        serversSection
                    }
                    .padding(16)
                }
                .refreshable { await load() }
            }
            .navigationTitle("Home")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    NavigationLink {
                        AccountView()
                    } label: {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.title3)
                            .foregroundColor(Theme.accent)
                    }
                    .accessibilityLabel("Account")
                }
            }
            .task { await load() }
        }
    }

    // MARK: Greeting / account

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: return "Good morning"
        case 12..<18: return "Good afternoon"
        default: return "Good evening"
        }
    }

    private var greetingCard: some View {
        NavigationLink {
            AccountView()
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(Theme.accentGradient)
                        .frame(width: 52, height: 52)
                    Text(avatarInitial)
                        .font(.title2.bold())
                        .foregroundColor(.white)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(greeting)
                        .font(.subheadline)
                        .foregroundColor(Theme.mutedText)
                    Text(appState.account?.username ?? "Your account")
                        .font(.title3.bold())
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    if let email = appState.account?.email, !email.isEmpty {
                        Text(email)
                            .font(.caption)
                            .foregroundColor(Theme.mutedText)
                            .lineLimit(1)
                    }
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundColor(Theme.mutedText)
            }
            .padding(16)
            .cardStyle()
        }
        .buttonStyle(.plain)
    }

    private var avatarInitial: String {
        let name = appState.account?.username ?? ""
        guard let first = name.first else { return "?" }
        return String(first).uppercased()
    }

    // MARK: Balance

    @ViewBuilder
    private var balanceCard: some View {
        if let billing {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "creditcard.fill")
                        .font(.caption)
                    Text("Balance")
                        .font(.subheadline.bold())
                    Spacer()
                }
                .foregroundColor(Color.white.opacity(0.85))

                Text(formatPence(billing.balancePence))
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .foregroundColor(.white)

                if billing.pendingPence != 0 {
                    Text("Pending: \(formatPence(billing.pendingPence))")
                        .font(.caption)
                        .foregroundColor(Color.white.opacity(0.75))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(Theme.accentGradient)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.15), lineWidth: 1)
            )
            .shadow(color: Theme.accent.opacity(0.35), radius: 12, x: 0, y: 6)
        } else if let billingError {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "creditcard.fill")
                        .font(.caption)
                        .foregroundColor(Theme.mutedText)
                    Text("Balance")
                        .font(.subheadline.bold())
                        .foregroundColor(.primary)
                    Spacer()
                }
                Text("Couldn't load your balance. \(billingError)")
                    .font(.subheadline)
                    .foregroundColor(Theme.mutedText)
                Button {
                    Task { await loadBilling() }
                } label: {
                    Label("Retry", systemImage: "arrow.clockwise")
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Theme.accent)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .cardStyle()
        } else {
            HStack(spacing: 12) {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(Theme.accent)
                Text("Loading balance…")
                    .font(.subheadline)
                    .foregroundColor(Theme.mutedText)
                Spacer()
            }
            .padding(16)
            .cardStyle()
        }
    }

    // MARK: Quick actions

    private var quickActions: some View {
        HStack(spacing: 12) {
            NavigationLink {
                CreateServerView()
            } label: {
                quickActionLabel(
                    systemImage: "plus.circle.fill",
                    title: "Create server",
                    subtitle: "Deploy a new server"
                )
            }
            .buttonStyle(.plain)

            NavigationLink {
                AccountView()
            } label: {
                quickActionLabel(
                    systemImage: "person.crop.circle.fill",
                    title: "Account",
                    subtitle: "Settings & API key"
                )
            }
            .buttonStyle(.plain)
        }
    }

    private func quickActionLabel(systemImage: String, title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundColor(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .foregroundColor(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundColor(Theme.mutedText)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .cardStyle()
    }

    // MARK: Servers overview

    private var runningCount: Int {
        servers.filter { resourcesByUUID[$0.uuid]?.state == "running" }.count
    }

    private var offlineCount: Int {
        servers.filter { resourcesByUUID[$0.uuid]?.state == "offline" }.count
    }

    private var hasResources: Bool { !resourcesByUUID.isEmpty }

    @ViewBuilder
    private var serversSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Your servers")
                    .font(.headline)
                    .foregroundColor(.primary)
                Spacer()
                if hasLoaded && serversError == nil {
                    Text("\(servers.count)")
                        .font(.subheadline.bold())
                        .foregroundColor(Theme.mutedText)
                }
            }

            if isLoading && !hasLoaded {
                HStack(spacing: 12) {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(Theme.accent)
                    Text("Loading servers…")
                        .font(.subheadline)
                        .foregroundColor(Theme.mutedText)
                    Spacer()
                }
                .padding(16)
                .cardStyle()
            } else if let serversError, servers.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ErrorBanner(message: serversError)
                    Button {
                        Task { await loadServers() }
                    } label: {
                        Label("Retry", systemImage: "arrow.clockwise")
                            .font(.subheadline.bold())
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Theme.accent)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            } else if servers.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "server.rack")
                        .font(.title)
                        .foregroundColor(Theme.accent)
                    Text("No servers yet")
                        .font(.headline)
                        .foregroundColor(.primary)
                    Text("Create your first server to get started.")
                        .font(.subheadline)
                        .foregroundColor(Theme.mutedText)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(20)
                .cardStyle()
            } else {
                HStack(spacing: 12) {
                    statCard(value: "\(servers.count)", label: "Total", color: Theme.accent)
                    statCard(
                        value: hasResources ? "\(runningCount)" : "—",
                        label: "Running",
                        color: Theme.positive
                    )
                    statCard(
                        value: hasResources ? "\(offlineCount)" : "—",
                        label: "Offline",
                        color: Theme.mutedText
                    )
                }

                if let serversError {
                    ErrorBanner(message: serversError) { self.serversError = nil }
                }

                ForEach(Array(servers.prefix(5)), id: \.id) { server in
                    NavigationLink {
                        ServerDetailView(server: server)
                    } label: {
                        serverRow(server)
                    }
                    .buttonStyle(.plain)
                }

                if servers.count > 5 {
                    Text("+\(servers.count - 5) more in the Servers tab")
                        .font(.caption)
                        .foregroundColor(Theme.mutedText)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
        }
    }

    private func statCard(value: String, label: String, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.title2.bold())
                .foregroundColor(color)
            Text(label)
                .font(.caption)
                .foregroundColor(Theme.mutedText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .cardStyle()
    }

    private func state(for server: Server) -> String {
        if server.isSuspended { return "suspended" }
        if let resources = resourcesByUUID[server.uuid] { return resources.state }
        let status = server.status ?? ""
        return status.isEmpty ? "offline" : status
    }

    private func serverRow(_ server: Server) -> some View {
        let state = state(for: server)
        return HStack(spacing: 10) {
            StatusDot(state: state)
            VStack(alignment: .leading, spacing: 2) {
                Text(server.name)
                    .font(.headline)
                    .foregroundColor(.primary)
                    .lineLimit(1)
                Text(server.node.isEmpty ? server.id : "\(server.id) · \(server.node)")
                    .font(.caption.monospaced())
                    .foregroundColor(Theme.mutedText)
                    .lineLimit(1)
            }
            Spacer()
            Text(state.capitalized)
                .font(.caption.bold())
                .foregroundColor(stateColor(state))
            Image(systemName: "chevron.right")
                .font(.caption.bold())
                .foregroundColor(Theme.mutedText)
        }
        .padding(16)
        .cardStyle()
    }

    // MARK: Loading

    @MainActor
    private func load() async {
        if !hasLoaded { isLoading = true }
        async let accountRefresh: Void = appState.refreshAccount()
        async let billingLoad: Void = loadBilling()
        async let serversLoad: Void = loadServers()
        _ = await (accountRefresh, billingLoad, serversLoad)
        isLoading = false
        hasLoaded = true
    }

    @MainActor
    private func loadBilling() async {
        do {
            billing = try await APIClient.shared.billingOverview()
            billingError = nil
        } catch {
            if isUnauthorized(error) {
                appState.signOut()
                return
            }
            // Keep any balance we already have; only surface the error
            // when there is nothing to show.
            if billing == nil {
                billingError = error.localizedDescription
            }
        }
    }

    @MainActor
    private func loadServers() async {
        do {
            let fetched = try await APIClient.shared.servers()
            servers = fetched.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            serversError = nil
            // Live state for the running/offline counts. A failure here
            // is non-fatal: rows fall back to each server's status.
            if let resources = try? await APIClient.shared.allResources(uuids: fetched.map { $0.uuid }) {
                resourcesByUUID = resources
            }
        } catch {
            if isUnauthorized(error) {
                appState.signOut()
                return
            }
            serversError = error.localizedDescription
        }
    }

    private func isUnauthorized(_ error: Error) -> Bool {
        if let apiError = error as? APIError, case .unauthorized = apiError {
            return true
        }
        return false
    }
}
