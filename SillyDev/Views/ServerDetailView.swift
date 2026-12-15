import SwiftUI

struct ServerDetailView: View {
    let server: Server

    @EnvironmentObject private var appState: AppState
    @State private var resources: ServerResources?
    @State private var allocations: [Allocation] = []
    @State private var cpuHistory: [Double] = []
    @State private var memoryHistory: [Double] = []
    @State private var pendingPowerAction: PowerAction?
    @State private var powerActionInFlight: PowerAction?
    @State private var errorMessage: String?
    @State private var showConsole = false

    private var state: String {
        if server.isSuspended { return "suspended" }
        if let resources { return resources.state }
        let status = server.status ?? ""
        return status.isEmpty ? "offline" : status
    }

    private var isRunning: Bool { state == "running" }
    private var isOffline: Bool { state == "offline" }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 16) {
                    headerCard
                    if let errorMessage {
                        ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                    }
                    powerCard
                    consoleCard
                    statsCard
                    manageCard
                    detailsCard
                }
                .padding(16)
            }
        }
        .navigationTitle(server.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await pollResources() }
        .task { await loadAllocations() }
        .refreshable {
            await refreshResources()
            await loadAllocations()
        }
        .confirmationDialog(
            confirmationTitle,
            isPresented: confirmationBinding,
            titleVisibility: .visible
        ) {
            if let action = pendingPowerAction {
                Button(confirmationButtonTitle(action), role: .destructive) {
                    Task { await performPower(action) }
                }
            }
            Button("Cancel", role: .cancel) { pendingPowerAction = nil }
        } message: {
            Text(confirmationMessage)
        }
        .sheet(isPresented: $showConsole) {
            NavigationStack {
                ConsoleView(server: server)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showConsole = false }
                        }
                    }
            }
        }
    }

    // MARK: - Header

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                StatusDot(state: state, size: 14)
                Text(state.capitalized)
                    .font(.title3.bold())
                    .foregroundColor(stateColor(state))
                Spacer()
                if let resources, resources.uptimeMs > 0 {
                    Label(formatUptime(ms: Int64(resources.uptimeMs)), systemImage: "clock")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.secondary)
                }
            }
            Text("\(server.id) · \(server.node)")
                .font(.caption.monospaced())
                .foregroundColor(.secondary)
            let description = server.description ?? ""
            if !description.isEmpty {
                Text(description)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
            if server.isSuspended {
                Label("This server is suspended and can't be started.", systemImage: "pause.circle.fill")
                    .font(.caption)
                    .foregroundColor(.red)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    // MARK: - Power

    private var powerCard: some View {
        HStack(spacing: 10) {
            powerButton(.start, title: "Start", icon: "play.fill", color: .green,
                        disabled: isRunning || server.isSuspended || state == "starting")
            powerButton(.restart, title: "Restart", icon: "arrow.clockwise", color: .orange,
                        disabled: server.isSuspended)
            powerButton(.stop, title: "Stop", icon: "stop.fill", color: .red,
                        disabled: isOffline || server.isSuspended)
            powerButton(.kill, title: "Kill", icon: "bolt.slash.fill", color: .purple,
                        disabled: isOffline || server.isSuspended)
        }
    }

    private func powerButton(_ action: PowerAction, title: String, icon: String,
                             color: Color, disabled: Bool) -> some View {
        Button {
            if action == .stop || action == .kill {
                pendingPowerAction = action
            } else {
                Task { await performPower(action) }
            }
        } label: {
            VStack(spacing: 6) {
                if powerActionInFlight == action {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: icon)
                }
                Text(title).font(.caption.bold())
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(disabled ? Color.gray.opacity(0.25) : color.opacity(0.85))
            .foregroundColor(.white)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .disabled(disabled || powerActionInFlight != nil)
    }

    private var confirmationBinding: Binding<Bool> {
        Binding(
            get: { pendingPowerAction != nil },
            set: { if !$0 { pendingPowerAction = nil } }
        )
    }

    private var confirmationTitle: String {
        switch pendingPowerAction {
        case .stop: return "Stop \(server.name)?"
        case .kill: return "Kill \(server.name)?"
        default: return "Are you sure?"
        }
    }

    private var confirmationMessage: String {
        switch pendingPowerAction {
        case .stop:
            return "The server will shut down gracefully."
        case .kill:
            return "Kill stops the server immediately and can lose unsaved data. Only use it if Stop isn't working."
        default:
            return ""
        }
    }

    private func confirmationButtonTitle(_ action: PowerAction) -> String {
        action == .kill ? "Kill server" : "Stop server"
    }

    private func performPower(_ action: PowerAction) async {
        pendingPowerAction = nil
        powerActionInFlight = action
        defer { powerActionInFlight = nil }
        do {
            try await APIClient.shared.power(serverId: server.id, action: action)
            // Give the node a moment, then refresh state; polling continues anyway.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await refreshResources()
        } catch {
            handle(error)
        }
    }

    // MARK: - Console entry

    private var consoleCard: some View {
        Button {
            showConsole = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "terminal.fill")
                    .font(.title3)
                    .foregroundColor(Theme.accentSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Console")
                        .font(.headline)
                        .foregroundColor(.primary)
                    Text(isRunning ? "Live output and commands" : "Server is \(state) — start it to use the console")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundColor(.secondary)
            }
            .padding(16)
            .cardStyle()
        }
        .buttonStyle(.plain)
    }

    // MARK: - Stats

    private var statsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Resources")
                .font(.headline)

            if let resources {
                let cpuLimit = Double(server.limits.cpu)
                let memoryLimit = Int64(server.limits.memory) * 1024 * 1024
                let diskLimit = Int64(server.limits.disk) * 1024 * 1024

                UsageBar(
                    label: "CPU",
                    valueText: cpuLimit > 0
                        ? "\(formatPercent(resources.cpuAbsolute)) / \(formatPercent(cpuLimit))"
                        : formatPercent(resources.cpuAbsolute),
                    fraction: cpuLimit > 0 ? resources.cpuAbsolute / cpuLimit : 0,
                    color: Theme.accent
                )
                if cpuHistory.count > 1 {
                    SparklineView(values: cpuHistory, color: Theme.accent)
                        .frame(height: 36)
                }
                UsageBar(
                    label: "Memory",
                    valueText: memoryLimit > 0
                        ? "\(formatBytes(Int64(resources.memoryBytes))) / \(formatBytes(memoryLimit))"
                        : formatBytes(Int64(resources.memoryBytes)),
                    fraction: memoryLimit > 0 ? Double(resources.memoryBytes) / Double(memoryLimit) : 0,
                    color: Theme.accentSecondary
                )
                if memoryHistory.count > 1 {
                    SparklineView(values: memoryHistory, color: Theme.accentSecondary)
                        .frame(height: 36)
                }
                UsageBar(
                    label: "Disk",
                    valueText: diskLimit > 0
                        ? "\(formatBytes(Int64(resources.diskBytes))) / \(formatBytes(diskLimit))"
                        : formatBytes(Int64(resources.diskBytes)),
                    fraction: diskLimit > 0 ? Double(resources.diskBytes) / Double(diskLimit) : 0,
                    color: .orange
                )

                Divider().overlay(Theme.cardBorder)

                HStack {
                    statItem(icon: "arrow.down.circle", label: "Received",
                             value: formatBytes(Int64(resources.networkRxBytes)))
                    Spacer()
                    statItem(icon: "arrow.up.circle", label: "Sent",
                             value: formatBytes(Int64(resources.networkTxBytes)))
                    Spacer()
                    statItem(icon: "clock", label: "Uptime",
                             value: formatUptime(ms: Int64(resources.uptimeMs)))
                }
            } else {
                HStack(spacing: 10) {
                    ProgressView().tint(Theme.accent)
                    Text("Loading usage…")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func statItem(icon: String, label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(label, systemImage: icon)
                .font(.caption)
                .foregroundColor(.secondary)
            Text(value)
                .font(.subheadline.bold().monospacedDigit())
        }
    }

    // MARK: - Manage links

    private var manageCard: some View {
        VStack(spacing: 0) {
            manageRow(title: "Files", icon: "folder.fill", color: .blue) {
                FilesView(server: server)
            }
            Divider().overlay(Theme.cardBorder).padding(.leading, 52)
            manageRow(title: "Backups", icon: "archivebox.fill", color: .indigo) {
                BackupsView(server: server)
            }
            Divider().overlay(Theme.cardBorder).padding(.leading, 52)
            manageRow(title: "Schedules", icon: "calendar.badge.clock", color: .teal) {
                SchedulesView(server: server)
            }
            Divider().overlay(Theme.cardBorder).padding(.leading, 52)
            manageRow(title: "Startup", icon: "play.rectangle.fill", color: .orange) {
                StartupView(server: server)
            }
            Divider().overlay(Theme.cardBorder).padding(.leading, 52)
            manageRow(title: "Subusers", icon: "person.2.fill", color: .pink) {
                SubusersView(server: server)
            }
            Divider().overlay(Theme.cardBorder).padding(.leading, 52)
            manageRow(title: "Addresses", icon: "network", color: .cyan) {
                AllocationsView(server: server)
            }
            Divider().overlay(Theme.cardBorder).padding(.leading, 52)
            manageRow(title: "Activity", icon: "list.bullet.rectangle", color: .gray) {
                ServerActivityView(server: server)
            }
            Divider().overlay(Theme.cardBorder).padding(.leading, 52)
            manageRow(title: "Server Settings", icon: "gearshape.fill", color: .red) {
                ServerSettingsView(server: server)
            }
        }
        .cardStyle()
    }

    private func manageRow<Destination: View>(
        title: String, icon: String, color: Color,
        @ViewBuilder destination: @escaping () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundColor(.white)
                    .frame(width: 32, height: 32)
                    .background(color)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(title)
                    .font(.body)
                    .foregroundColor(.primary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Details

    private var detailsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Details")
                .font(.headline)

            detailRow(label: "Node", value: server.node)
            detailRow(label: "Identifier", value: server.id)
            detailRow(label: "UUID", value: server.uuid)
            detailRow(label: "Memory limit",
                      value: server.limits.memory > 0
                        ? formatBytes(Int64(server.limits.memory) * 1024 * 1024) : "Unlimited")
            detailRow(label: "Disk limit",
                      value: server.limits.disk > 0
                        ? formatBytes(Int64(server.limits.disk) * 1024 * 1024) : "Unlimited")
            detailRow(label: "CPU limit",
                      value: server.limits.cpu > 0 ? formatPercent(Double(server.limits.cpu)) : "Unlimited")

            if !allocations.isEmpty {
                Divider().overlay(Theme.cardBorder)
                Text("Addresses")
                    .font(.subheadline.bold())
                ForEach(allocations, id: \.id) { allocation in
                    HStack(spacing: 8) {
                        Text(allocationAddress(allocation))
                            .font(.subheadline.monospaced())
                        if allocation.isPrimary {
                            Text("Primary")
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Theme.accent.opacity(0.25))
                                .foregroundColor(Theme.accent)
                                .clipShape(Capsule())
                        }
                        Spacer()
                        let notes = allocation.notes ?? ""
                        if !notes.isEmpty {
                            Text(notes)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func detailRow(label: String, value: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.subheadline)
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.subheadline.monospaced())
                .multilineTextAlignment(.trailing)
        }
    }

    private func allocationAddress(_ allocation: Allocation) -> String {
        let alias = allocation.ipAlias ?? ""
        let host = alias.isEmpty ? allocation.ip : alias
        return "\(host):\(allocation.port)"
    }

    // MARK: - Data

    private func pollResources() async {
        await refreshResources()
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if Task.isCancelled { break }
            await refreshResources()
        }
    }

    private func refreshResources() async {
        do {
            let fetched = try await APIClient.shared.resources(serverId: server.id)
            resources = fetched
            appendHistory(cpu: fetched.cpuAbsolute, memory: Double(fetched.memoryBytes))
        } catch {
            handle(error)
        }
    }

    private func appendHistory(cpu: Double, memory: Double) {
        cpuHistory.append(cpu)
        memoryHistory.append(memory)
        if cpuHistory.count > 60 { cpuHistory.removeFirst(cpuHistory.count - 60) }
        if memoryHistory.count > 60 { memoryHistory.removeFirst(memoryHistory.count - 60) }
    }

    private func loadAllocations() async {
        do {
            allocations = try await APIClient.shared.allocations(serverId: server.id)
                .sorted { $0.isPrimary && !$1.isPrimary }
        } catch {
            handle(error)
        }
    }

    private func handle(_ error: Error) {
        if let apiError = error as? APIError, case .unauthorized = apiError {
            appState.signOut()
            return
        }
        // Polling errors shouldn't spam the banner once we have data.
        if resources == nil {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Sparkline

private struct SparklineView: View {
    let values: [Double]
    var color: Color = Theme.accent

    var body: some View {
        GeometryReader { geo in
            let maxValue = max(values.max() ?? 1, 0.0001)
            let minValue = min(values.min() ?? 0, maxValue)
            let range = max(maxValue - minValue, 0.0001)
            let stepX = values.count > 1 ? geo.size.width / CGFloat(values.count - 1) : geo.size.width

            ZStack {
                Path { path in
                    for (index, value) in values.enumerated() {
                        let x = CGFloat(index) * stepX
                        let y = geo.size.height
                            - CGFloat((value - minValue) / range) * (geo.size.height - 4)
                            - 2
                        if index == 0 {
                            path.move(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                }
                .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
        }
    }
}
