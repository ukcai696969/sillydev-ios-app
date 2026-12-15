import SwiftUI

/// Create a free server (GET/POST /server-creation).
///
/// Self-contained with its own NavigationStack and a Cancel/Done button,
/// so it works presented as a sheet from Home or pushed. Free servers are
/// one fixed size and placed on whichever node has room — the spec offers
/// no plans or locations here; paid servers are ordered in the panel.
struct CreateServerView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var options: ServerCreationOptions?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var name = ""
    @State private var serverDescription = ""
    @State private var selectedRuntimeKey: String?
    @State private var selectedVersionName: String?
    @State private var isCreating = false
    @State private var created: CreatedServerInfo?

    private var selectedRuntime: CreationRuntime? {
        options?.runtimes.first(where: { $0.key == selectedRuntimeKey })
    }

    private var canSubmit: Bool {
        guard let options, !isCreating, created == nil else { return false }
        return options.canCreate && selectedRuntime != nil
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()

                VStack(spacing: 0) {
                    if let errorMessage, options != nil {
                        ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                            .padding(.horizontal, 16)
                            .padding(.top, 12)
                    }
                    content
                }
            }
            .navigationTitle("Create Server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(created == nil ? "Cancel" : "Done") { dismiss() }
                        .disabled(isCreating)
                }
            }
            .task { await load() }
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if let created {
            successView(created)
        } else if isLoading && options == nil {
            LoadingView(message: "Loading creation options…")
        } else if let options {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    allowanceCard(options)
                    if options.isSecondAccountBlocked {
                        noticeCard(
                            systemImage: "person.crop.circle.badge.xmark",
                            text: "This account was found to be a second account, so it can't create free servers. One person may hold one account."
                        )
                    } else if options.isSecondAccountWarning {
                        noticeCard(
                            systemImage: "exclamationmark.triangle.fill",
                            text: "This account looks like a second account, so its servers have to be created in the panel, which shows a notice first."
                        )
                        openPanelButton(title: "Create in the Panel")
                    } else if !options.canCreate {
                        noticeCard(
                            systemImage: "server.rack",
                            text: "You've used your free server allowance (\(options.serversOwned) of \(options.limit)). Delete a free server, or order a paid one in the panel."
                        )
                        openPanelButton(title: "See Paid Servers in the Panel")
                    }
                    detailsCard
                    runtimeCard(options)
                    if let runtime = selectedRuntime, runtime.versions.count > 1 {
                        versionCard(runtime)
                    }
                    specsCard
                    createButton
                    paidNote
                }
                .padding(16)
            }
            .refreshable { await load() }
        } else {
            ScrollView {
                VStack(spacing: 16) {
                    EmptyStateView(
                        systemImage: "server.rack",
                        title: "Couldn't load creation options",
                        message: errorMessage ?? "Pull to refresh and try again."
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

    private func successView(_ created: CreatedServerInfo) -> some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 64))
                .foregroundColor(.green)
            Text("Server created")
                .font(.title2.bold())
            VStack(spacing: 4) {
                Text(created.name.isEmpty ? created.identifier : created.name)
                    .font(.headline)
                if !created.identifier.isEmpty {
                    Text(created.identifier)
                        .font(.subheadline.monospaced())
                        .foregroundColor(.secondary)
                        .textSelection(.enabled)
                }
            }
            Text("It's installing now and won't start on its own — upload your code first, then start it from your server list.")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button {
                dismiss()
            } label: {
                Text("Done")
                    .bold()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .background(Theme.accent)
            .foregroundColor(.white)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 16)
            Spacer()
        }
    }

    // MARK: - Cards

    private func allowanceCard(_ options: ServerCreationOptions) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "server.rack")
                .font(.title3)
                .foregroundColor(Theme.accentSecondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Free servers: \(options.serversOwned) of \(options.limit) used")
                    .font(.subheadline.weight(.semibold))
                Text(options.canCreate
                     ? "You can create another free server."
                     : "No free servers left on this account.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
        .padding(16)
        .cardStyle()
    }

    private func noticeCard(systemImage: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: systemImage)
                .foregroundColor(.orange)
            Text(text)
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .cardStyle()
    }

    private func openPanelButton(title: String) -> some View {
        Button {
            if let url = URL(string: "https://sillydev.co.uk/panel") {
                openURL(url)
            }
        } label: {
            Label(title, systemImage: "safari.fill")
                .font(.subheadline.bold())
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
        }
        .background(Color.white.opacity(0.08))
        .foregroundColor(.primary)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var detailsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Server Details")
            VStack(alignment: .leading, spacing: 6) {
                Text("Name (optional)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                TextField("Leave empty for a generated name", text: $name)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Description (optional)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                TextField("What will this server do?", text: $serverDescription, axis: .vertical)
                    .lineLimit(2...4)
                    .padding(12)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(16)
        .cardStyle()
    }

    private func runtimeCard(_ options: ServerCreationOptions) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader("Runtime")
                .padding(.bottom, 8)
            if options.runtimes.isEmpty {
                Text("No runtimes are on offer right now.")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .padding(.vertical, 8)
            }
            ForEach(options.runtimes) { runtime in
                Button {
                    select(runtime)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: runtimeIcon(runtime.key))
                            .foregroundColor(Theme.accentSecondary)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(runtime.label)
                                .font(.subheadline.weight(.medium))
                                .foregroundColor(.primary)
                            if let version = runtime.defaultVersion {
                                Text("Default version: \(version.label)")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                        Spacer()
                        if runtime.key == selectedRuntimeKey {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(Theme.accent)
                        }
                    }
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if runtime.id != options.runtimes.last?.id {
                    Divider().overlay(Theme.cardBorder)
                }
            }
        }
        .padding(16)
        .cardStyle()
    }

    private func versionCard(_ runtime: CreationRuntime) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("\(runtime.label) Version")
            Picker("Version", selection: versionBinding(runtime)) {
                ForEach(runtime.versions) { version in
                    Text(version.isDefault ? "\(version.label) (default)" : version.label)
                        .tag(version.name)
                }
            }
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .cardStyle()
    }

    private var specsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader("Free Server Size")
                .padding(.bottom, 8)
            specRow(label: "Memory", value: "256 MiB")
            Divider().overlay(Theme.cardBorder)
            specRow(label: "Disk", value: "1024 MiB")
            Divider().overlay(Theme.cardBorder)
            specRow(label: "CPU", value: "25% of one core")
            Divider().overlay(Theme.cardBorder)
            specRow(label: "Ports", value: "1")
            Text("Placed on whichever node has room — there's no location to pick.")
                .font(.caption)
                .foregroundColor(.secondary)
                .padding(.top, 8)
        }
        .padding(16)
        .cardStyle()
    }

    private var createButton: some View {
        Button {
            Task { await create() }
        } label: {
            HStack(spacing: 8) {
                if isCreating {
                    ProgressView()
                        .tint(.white)
                }
                Text(isCreating ? "Creating…" : "Create Free Server")
                    .bold()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
        }
        .background(canSubmit ? Theme.accent : Color.white.opacity(0.12))
        .foregroundColor(canSubmit ? .white : .secondary)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .disabled(!canSubmit)
    }

    private var paidNote: some View {
        Button {
            if let url = URL(string: "https://sillydev.co.uk/panel") {
                openURL(url)
            }
        } label: {
            Text("Need more power? Paid servers are ordered in the panel — payment never happens in this app.")
                .font(.caption)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption.bold())
            .foregroundColor(.secondary)
            .textCase(.uppercase)
    }

    private func specRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.subheadline)
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.subheadline)
        }
        .padding(.vertical, 8)
    }

    private func runtimeIcon(_ key: String) -> String {
        switch key.lowercased() {
        case "nodejs": return "hexagon.fill"
        case "python": return "chevron.left.forwardslash.chevron.right"
        case "bun": return "hare.fill"
        case "ruby": return "diamond.fill"
        case "lua": return "moon.fill"
        default: return "server.rack"
        }
    }

    private func versionBinding(_ runtime: CreationRuntime) -> Binding<String> {
        Binding(
            get: { selectedVersionName ?? runtime.defaultVersion?.name ?? "" },
            set: { selectedVersionName = $0 }
        )
    }

    private func select(_ runtime: CreationRuntime) {
        selectedRuntimeKey = runtime.key
        selectedVersionName = runtime.defaultVersion?.name
    }

    // MARK: - Actions

    @MainActor
    private func load() async {
        if options == nil { isLoading = true }
        defer { isLoading = false }
        do {
            let loaded = try await APIClient.shared.serverCreationOptions()
            options = loaded
            errorMessage = nil
            if selectedRuntimeKey == nil, let first = loaded.runtimes.first {
                select(first)
            }
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func create() async {
        guard let runtime = selectedRuntime, !isCreating else { return }
        isCreating = true
        defer { isCreating = false }
        do {
            created = try await APIClient.shared.createServer(
                name: name,
                description: serverDescription,
                runtime: runtime.key,
                version: selectedVersionName
            )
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
