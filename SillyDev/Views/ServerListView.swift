import SwiftUI

struct ServerListView: View {
    @EnvironmentObject private var appState: AppState
    @State private var servers: [Server] = []
    @State private var resourcesById: [String: ServerResources] = [:]
    @State private var searchText = ""
    @State private var isLoading = true
    @State private var errorMessage: String?

    private var filteredServers: [Server] {
        let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return servers }
        return servers.filter {
            $0.name.lowercased().contains(query)
                || $0.id.lowercased().contains(query)
                || $0.node.lowercased().contains(query)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()

                if isLoading && servers.isEmpty {
                    LoadingView(message: "Loading servers…")
                } else if servers.isEmpty {
                    EmptyStateView(
                        systemImage: "server.rack",
                        title: "No servers",
                        message: errorMessage ?? "This API key can't see any servers yet."
                    )
                } else if filteredServers.isEmpty {
                    EmptyStateView(
                        systemImage: "magnifyingglass",
                        title: "No matches",
                        message: "No server matches \"\(searchText)\"."
                    )
                } else {
                    serverList
                }
            }
            .navigationTitle("Servers")
            .searchable(text: $searchText, prompt: "Search servers")
            .task { await load() }
            .refreshable { await load() }
            .alert("Something went wrong", isPresented: errorAlertBinding) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private var errorAlertBinding: Binding<Bool> {
        Binding(
            get: { errorMessage != nil && !servers.isEmpty },
            set: { if !$0 { errorMessage = nil } }
        )
    }

    private var serverList: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                ForEach(filteredServers, id: \.id) { server in
                    NavigationLink {
                        ServerDetailView(server: server)
                    } label: {
                        ServerRowView(server: server, resources: resourcesById[server.id])
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
    }

    private func load() async {
        if servers.isEmpty { isLoading = true }
        defer { isLoading = false }
        do {
            let fetched = try await APIClient.shared.servers()
            servers = fetched.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            errorMessage = nil
            await loadResources(for: fetched)
        } catch {
            handle(error)
        }
    }

    /// Fetch usage for every server concurrently; failures for individual
    /// servers just leave that card without bars.
    private func loadResources(for servers: [Server]) async {
        await withTaskGroup(of: (String, ServerResources?).self) { group in
            for server in servers {
                group.addTask {
                    let resources = try? await APIClient.shared.resources(serverId: server.id)
                    return (server.id, resources)
                }
            }
            for await (id, resources) in group {
                if let resources {
                    resourcesById[id] = resources
                }
            }
        }
    }

    private func handle(_ error: Error) {
        if let apiError = error as? APIError, case .unauthorized = apiError {
            appState.signOut()
            return
        }
        errorMessage = error.localizedDescription
    }
}

// MARK: - Row

private struct ServerRowView: View {
    let server: Server
    let resources: ServerResources?

    private var state: String {
        if server.isSuspended { return "suspended" }
        if let resources { return resources.state }
        let status = server.status ?? ""
        return status.isEmpty ? "offline" : status
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                StatusDot(state: state)
                VStack(alignment: .leading, spacing: 2) {
                    Text(server.name)
                        .font(.headline)
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text("\(server.id) · \(server.node)")
                        .font(.caption.monospaced())
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text(state.capitalized)
                    .font(.caption.bold())
                    .foregroundColor(stateColor(state))
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundColor(.secondary)
            }

            if let resources {
                usageBars(resources)
            } else if server.isSuspended {
                Text("Suspended")
                    .font(.caption)
                    .foregroundColor(.red)
            }
        }
        .padding(16)
        .cardStyle()
    }

    @ViewBuilder
    private func usageBars(_ resources: ServerResources) -> some View {
        let cpuLimit = Double(server.limits.cpu)
        let memoryLimit = Int64(server.limits.memory) * 1024 * 1024
        let diskLimit = Int64(server.limits.disk) * 1024 * 1024

        VStack(spacing: 8) {
            UsageBar(
                label: "CPU",
                valueText: cpuLimit > 0
                    ? "\(formatPercent(resources.cpuAbsolute)) / \(formatPercent(cpuLimit))"
                    : formatPercent(resources.cpuAbsolute),
                fraction: cpuLimit > 0 ? resources.cpuAbsolute / cpuLimit : 0,
                color: Theme.accent
            )
            UsageBar(
                label: "Memory",
                valueText: memoryLimit > 0
                    ? "\(formatBytes(Int64(resources.memoryBytes))) / \(formatBytes(memoryLimit))"
                    : formatBytes(Int64(resources.memoryBytes)),
                fraction: memoryLimit > 0 ? Double(resources.memoryBytes) / Double(memoryLimit) : 0,
                color: Theme.accentSecondary
            )
            UsageBar(
                label: "Disk",
                valueText: diskLimit > 0
                    ? "\(formatBytes(Int64(resources.diskBytes))) / \(formatBytes(diskLimit))"
                    : formatBytes(Int64(resources.diskBytes)),
                fraction: diskLimit > 0 ? Double(resources.diskBytes) / Double(diskLimit) : 0,
                color: .orange
            )
        }
    }
}
