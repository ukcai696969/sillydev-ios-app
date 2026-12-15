import SwiftUI

// MARK: - Account extras
//
// Pushed from AccountView (which lives inside Home's NavigationStack), so
// none of these has its own NavigationStack. Activity, sessions and
// notification preferences are read-only through the API — sessions can
// only be signed out and email preferences only changed in the panel in a
// browser, per the spec. Folders can be created here.

/// "5 minutes ago" / "2 days ago", or "—" for nil.
func relativePanelDate(_ date: Date?) -> String {
    guard let date else { return "—" }
    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .full
    return formatter.localizedString(for: date, relativeTo: Date())
}

/// "15 Dec 2026, 13:25", or "—" for nil.
func absolutePanelDate(_ date: Date?) -> String {
    guard let date else { return "—" }
    let formatter = DateFormatter()
    formatter.dateStyle = .medium
    formatter.timeStyle = .short
    return formatter.string(from: date)
}

/// Panel folder colour name -> SwiftUI colour.
func accountFolderColor(_ colour: String) -> Color {
    switch colour.lowercased() {
    case "red": return .red
    case "orange": return .orange
    case "amber": return .yellow
    case "green": return .green
    case "teal": return .teal
    case "blue": return .blue
    case "violet": return .purple
    case "pink": return .pink
    default: return .gray
    }
}

// MARK: - Activity

struct AccountActivityView: View {
    @EnvironmentObject private var appState: AppState

    @State private var entries: [AccountActivityEntry] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                if let errorMessage, !entries.isEmpty {
                    ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                }
                content
            }
        }
        .navigationTitle("Activity")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && entries.isEmpty {
            LoadingView(message: "Loading activity…")
        } else if entries.isEmpty {
            ScrollView {
                EmptyStateView(
                    systemImage: "clock.arrow.circlepath",
                    title: "No activity yet",
                    message: errorMessage ?? "Things you do in the panel and with your API key will show up here."
                )
                .padding(.top, 40)
            }
            .refreshable { await load() }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(entries) { entry in
                        entryCard(entry)
                    }
                }
                .padding(16)
            }
            .refreshable { await load() }
        }
    }

    private func entryCard(_ entry: AccountActivityEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(entry.humanEvent)
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if entry.isAPI {
                    Text("API")
                        .font(.caption2.bold())
                        .foregroundColor(Theme.accentSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Theme.accentSecondary.opacity(0.15))
                        .clipShape(Capsule())
                }
            }
            if let detail = entry.detailText {
                Text(detail)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .textSelection(.enabled)
            }
            HStack(spacing: 8) {
                Text(relativePanelDate(entry.timestamp))
                Text("·")
                Text(absolutePanelDate(entry.timestamp))
                if let ip = entry.ip, !ip.isEmpty {
                    Text("·")
                    Text(ip)
                        .textSelection(.enabled)
                }
            }
            .font(.caption2)
            .foregroundColor(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    @MainActor
    private func load() async {
        if entries.isEmpty { isLoading = true }
        defer { isLoading = false }
        do {
            entries = try await APIClient.shared.accountActivity()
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

// MARK: - Sessions

struct AccountSessionsView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.openURL) private var openURL

    @State private var sessions: [AccountSession] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                if let errorMessage, !sessions.isEmpty {
                    ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                }
                content
            }
        }
        .navigationTitle("Sessions")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && sessions.isEmpty {
            LoadingView(message: "Loading sessions…")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if sessions.isEmpty {
                        EmptyStateView(
                            systemImage: "laptopcomputer.and.iphone",
                            title: "No browser sessions",
                            message: errorMessage ?? "No browsers are signed in to your account right now."
                        )
                        .padding(.top, 24)
                    } else {
                        ForEach(sessions) { session in
                            sessionCard(session)
                        }
                    }
                    noteCard
                }
                .padding(16)
            }
            .refreshable { await load() }
        }
    }

    private func sessionCard(_ session: AccountSession) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "globe")
                    .foregroundColor(Theme.accentSecondary)
                Text(session.title)
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if session.isCurrent {
                    Text("This device")
                        .font(.caption2.bold())
                        .foregroundColor(.green)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.15))
                        .clipShape(Capsule())
                }
            }
            if let ip = session.ipAddress, !ip.isEmpty {
                detailRow(label: "IP address", value: ip)
            }
            detailRow(label: "Last active", value: relativePanelDate(session.lastActiveAt))
            detailRow(label: "Signed in", value: absolutePanelDate(session.createdAt))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private var noteCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Browsers can only be signed out from the panel in a browser — not with an API key, so there's no sign-out button here. This app's own API key isn't a browser session and doesn't appear above.")
                .font(.caption)
                .foregroundColor(.secondary)
            Button {
                if let url = URL(string: "https://sillydev.co.uk/panel") {
                    openURL(url)
                }
            } label: {
                Label("Open the Panel", systemImage: "safari.fill")
                    .font(.subheadline.bold())
            }
            .foregroundColor(Theme.accentSecondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func detailRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.caption)
                .textSelection(.enabled)
        }
    }

    @MainActor
    private func load() async {
        if sessions.isEmpty { isLoading = true }
        defer { isLoading = false }
        do {
            sessions = try await APIClient.shared.accountSessions()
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

// MARK: - Notification preferences

struct NotificationPreferencesView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.openURL) private var openURL

    @State private var preferences: [AccountNotificationPreference] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                if let errorMessage, !preferences.isEmpty {
                    ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                }
                content
            }
        }
        .navigationTitle("Email Preferences")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && preferences.isEmpty {
            LoadingView(message: "Loading preferences…")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if preferences.isEmpty {
                        EmptyStateView(
                            systemImage: "envelope",
                            title: "No email preferences",
                            message: errorMessage ?? "The panel didn't return any email categories."
                        )
                        .padding(.top, 24)
                    } else {
                        ForEach(preferences) { preference in
                            preferenceCard(preference)
                        }
                    }
                    noteCard
                }
                .padding(16)
            }
            .refreshable { await load() }
        }
    }

    private func preferenceCard(_ preference: AccountNotificationPreference) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(preference.label)
                        .font(.subheadline.weight(.semibold))
                    if preference.locked {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
                if let description = preference.preferenceDescription, !description.isEmpty {
                    Text(description)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Text(preference.locked
                     ? "Always on — these can't be turned off."
                     : (preference.optedIn ? "You're receiving these." : "You're not receiving these."))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Image(systemName: preference.optedIn ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.title3)
                .foregroundColor(preference.optedIn ? .green : .secondary)
                .accessibilityLabel(preference.optedIn ? "On" : "Off")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private var noteCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Email preferences can only be changed in the panel in a browser — the API is read-only for these, so this screen just shows the current setting.")
                .font(.caption)
                .foregroundColor(.secondary)
            Button {
                if let url = URL(string: "https://sillydev.co.uk/panel") {
                    openURL(url)
                }
            } label: {
                Label("Change in the Panel", systemImage: "safari.fill")
                    .font(.subheadline.bold())
            }
            .foregroundColor(Theme.accentSecondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    @MainActor
    private func load() async {
        if preferences.isEmpty { isLoading = true }
        defer { isLoading = false }
        do {
            preferences = try await APIClient.shared.notificationPreferences()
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

// MARK: - Folders

struct AccountFoldersView: View {
    @EnvironmentObject private var appState: AppState

    @State private var folders: AccountFolders?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var newFolderName = ""
    @State private var newFolderColour = "blue"
    @State private var isCreating = false

    private let colours = ["slate", "red", "orange", "amber", "green",
                           "teal", "blue", "violet", "pink"]

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                if let errorMessage, folders != nil {
                    ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                }
                content
            }
        }
        .navigationTitle("Folders")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && folders == nil {
            LoadingView(message: "Loading folders…")
        } else if let folders {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if folders.folders.isEmpty {
                        EmptyStateView(
                            systemImage: "folder",
                            title: "No folders yet",
                            message: "Folders group your servers, databases, websites and monitoring projects on the dashboard."
                        )
                        .padding(.top, 24)
                    } else {
                        ForEach(folders.folders) { folder in
                            folderRow(folder, count: folders.itemCounts[folder.id] ?? 0)
                        }
                    }
                    createCard(folders)
                }
                .padding(16)
            }
            .refreshable { await load() }
        } else {
            ScrollView {
                EmptyStateView(
                    systemImage: "folder.badge.questionmark",
                    title: "Couldn't load folders",
                    message: errorMessage ?? "Pull to refresh and try again."
                )
                .padding(.top, 40)
            }
            .refreshable { await load() }
        }
    }

    private func folderRow(_ folder: AccountFolder, count: Int) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill")
                .foregroundColor(accountFolderColor(folder.colour))
            Text(folder.name)
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(count == 1 ? "1 item" : "\(count) items")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(14)
        .cardStyle()
    }

    private func createCard(_ folders: AccountFolders) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("NEW FOLDER")
                .font(.caption.bold())
                .foregroundColor(.secondary)
            if folders.max > 0 {
                Text("\(folders.folders.count) of \(folders.max) folders used.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            TextField("Folder name", text: $newFolderName)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .padding(12)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            HStack(spacing: 10) {
                ForEach(colours, id: \.self) { colour in
                    Button {
                        newFolderColour = colour
                    } label: {
                        Circle()
                            .fill(accountFolderColor(colour))
                            .frame(width: 26, height: 26)
                            .overlay(
                                Circle()
                                    .stroke(Color.white,
                                            lineWidth: colour == newFolderColour ? 2 : 0)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(colour)
                }
            }
            Button {
                Task { await create() }
            } label: {
                HStack(spacing: 8) {
                    if isCreating {
                        ProgressView().tint(.white)
                    }
                    Text(isCreating ? "Creating…" : "Create Folder")
                        .bold()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
            }
            .background(canCreate ? Theme.accent : Color.white.opacity(0.12))
            .foregroundColor(canCreate ? .white : .secondary)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .disabled(!canCreate)
            Text("File servers into folders from the panel dashboard.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(16)
        .cardStyle()
    }

    private var canCreate: Bool {
        !isCreating
            && !newFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @MainActor
    private func load() async {
        if folders == nil { isLoading = true }
        defer { isLoading = false }
        do {
            folders = try await APIClient.shared.accountFolders()
            errorMessage = nil
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func create() async {
        guard canCreate else { return }
        isCreating = true
        defer { isCreating = false }
        do {
            folders = try await APIClient.shared.createAccountFolder(
                name: newFolderName, colour: newFolderColour
            )
            newFolderName = ""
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
