import SwiftUI

// MARK: - Monitoring
//
// Pushed from AccountView (inside Home's NavigationStack), so no own
// NavigationStack here. Read-only: projects list merged with the 24-hour
// summary, and a project detail with overview, issues, metrics and events.

/// "up" -> green, "down" -> red, anything else -> gray.
func monitoringStatusColor(_ status: String?) -> Color {
    switch status?.lowercased() {
    case "up": return .green
    case "down": return .red
    default: return .gray
    }
}

/// Error-rate fraction (0.0009) -> "0.09%".
func monitoringErrorRateText(_ rate: Double?) -> String {
    guard let rate else { return "—" }
    return String(format: "%.2f%%", rate * 100)
}

/// Latency milliseconds -> "231 ms".
func monitoringLatencyText(_ ms: Double?) -> String {
    guard let ms else { return "—" }
    if ms >= 1000 {
        return String(format: "%.2f s", ms / 1000)
    }
    return String(format: "%.0f ms", ms)
}

// MARK: - Projects list

struct MonitoringView: View {
    @EnvironmentObject private var appState: AppState

    @State private var result: MonitoringProjectsResult?
    @State private var summaries: [String: MonitoringProjectSummary] = [:]
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                if let errorMessage, result != nil {
                    ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                }
                content
            }
        }
        .navigationTitle("Monitoring")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && result == nil {
            LoadingView(message: "Loading monitoring projects…")
        } else if let result {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    headerCard(result)
                    if result.projects.isEmpty {
                        EmptyStateView(
                            systemImage: "waveform.path.ecg",
                            title: "No monitoring projects",
                            message: "Create a project in the panel and add its key to your code to start collecting errors, requests and events."
                        )
                        .padding(.top, 24)
                    } else {
                        ForEach(result.projects) { project in
                            NavigationLink {
                                MonitoringProjectDetailView(project: project)
                            } label: {
                                projectCard(project, summary: summaries[project.uuid])
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
            }
            .refreshable { await load() }
        } else {
            ScrollView {
                EmptyStateView(
                    systemImage: "waveform.path.ecg",
                    title: "Couldn't load monitoring",
                    message: errorMessage ?? "Pull to refresh and try again."
                )
                .padding(.top, 40)
            }
            .refreshable { await load() }
        }
    }

    private func headerCard(_ result: MonitoringProjectsResult) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform.path.ecg")
                .font(.title3)
                .foregroundColor(Theme.accentSecondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(result.projects.count) of \(result.projectLimit) projects · \(result.tier.capitalized) limits")
                    .font(.subheadline.weight(.semibold))
                Text("Figures are the last 24 hours.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
        .padding(16)
        .cardStyle()
    }

    private func projectCard(_ project: MonitoringProject,
                             summary: MonitoringProjectSummary?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Circle()
                    .fill(project.disabled ? .red : monitoringStatusColor(summary?.status))
                    .frame(width: 10, height: 10)
                Text(project.name)
                    .font(.headline)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(project.tier.capitalized)
                    .font(.caption2.bold())
                    .foregroundColor(Theme.accentSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Theme.accentSecondary.opacity(0.15))
                    .clipShape(Capsule())
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundColor(.secondary)
            }

            if project.disabled {
                Text(project.suspensionReason ?? "Suspended by an administrator — data sent to this project is refused.")
                    .font(.caption)
                    .foregroundColor(.red)
            } else if let summary, summary.unavailable {
                Text("Monitoring node unreachable right now — figures unavailable.")
                    .font(.caption)
                    .foregroundColor(.orange)
            } else if let summary {
                HStack(spacing: 16) {
                    figure(label: "Requests", value: "\(summary.requests)")
                    figure(label: "Errors", value: "\(summary.errors)")
                    figure(label: "Error rate", value: monitoringErrorRateText(summary.errorRate))
                    figure(label: "p95", value: monitoringLatencyText(summary.p95))
                }
                if let title = summary.latestIssueTitle, !title.isEmpty {
                    Text("Latest issue: \(title)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Text("Last heartbeat \(relativePanelDate(summary.lastHeartbeat)) · \(summary.instances) instance\(summary.instances == 1 ? "" : "s") · \(summary.eventsToday) events today")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            } else {
                Text("No summary yet — pull to refresh.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func figure(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.subheadline.bold().monospacedDigit())
            Text(label)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }

    @MainActor
    private func load() async {
        if result == nil { isLoading = true }
        defer { isLoading = false }
        do {
            result = try await APIClient.shared.monitoringProjects()
            errorMessage = nil
        } catch {
            handle(error)
            return
        }
        // Summary is best-effort: the list still shows without it.
        if let loaded = try? await APIClient.shared.monitoringSummary() {
            summaries = loaded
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

// MARK: - Project detail

struct MonitoringProjectDetailView: View {
    let project: MonitoringProject

    @EnvironmentObject private var appState: AppState

    @State private var range = "24h"
    @State private var overview: MonitoringOverview?
    @State private var issues: [MonitoringIssue] = []
    @State private var metrics: MonitoringMetricsResult?
    @State private var events: [MonitoringEvent] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    private let ranges = ["1h", "6h", "24h", "7d", "30d"]

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                if let errorMessage, overview != nil {
                    ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                }
                content
            }
        }
        .navigationTitle(project.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onChange(of: range) { _ in
            Task { await load() }
        }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && overview == nil {
            LoadingView(message: "Loading project…")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    rangePicker
                    if let overview {
                        overviewCard(overview)
                        if !overview.instances.isEmpty {
                            instancesCard(overview.instances)
                        }
                    } else if let errorMessage {
                        EmptyStateView(
                            systemImage: "waveform.path.ecg",
                            title: "Overview unavailable",
                            message: errorMessage
                        )
                        .padding(.top, 16)
                    }
                    issuesCard
                    metricsCard
                    eventsCard
                    projectInfoCard
                }
                .padding(16)
            }
            .refreshable { await load() }
        }
    }

    private var rangePicker: some View {
        Picker("Range", selection: $range) {
            ForEach(ranges, id: \.self) { value in
                Text(value).tag(value)
            }
        }
        .pickerStyle(.segmented)
    }

    // MARK: Cards

    private func overviewCard(_ overview: MonitoringOverview) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Circle()
                    .fill(monitoringStatusColor(overview.status))
                    .frame(width: 10, height: 10)
                Text(overview.status.capitalized)
                    .font(.headline)
                Spacer()
                Text("Heartbeat \(relativePanelDate(overview.lastHeartbeat))")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            HStack(spacing: 16) {
                figure(label: "Requests", value: "\(overview.requests)")
                figure(label: "Errors", value: "\(overview.errors)")
                figure(label: "Error rate", value: monitoringErrorRateText(overview.errorRate))
                figure(label: "p95", value: monitoringLatencyText(overview.p95))
            }
            if overview.requestSeries.count > 1 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Requests over \(range)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    miniBarChart(values: overview.requestSeries, color: Theme.accent)
                }
            }
            if overview.errorSeries.contains(where: { $0 > 0 }) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Errors over \(range)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    miniBarChart(values: overview.errorSeries, color: .red)
                }
            }
        }
        .padding(16)
        .cardStyle()
    }

    private func miniBarChart(values: [Double], color: Color, height: CGFloat = 44) -> some View {
        let peak = max(values.max() ?? 1, 1)
        return HStack(alignment: .bottom, spacing: 2) {
            ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(color.opacity(value > 0 ? 0.9 : 0.25))
                    .frame(maxWidth: .infinity)
                    .frame(height: max(3, height * value / peak))
            }
        }
        .frame(height: height, alignment: .bottom)
    }

    private func instancesCard(_ instances: [MonitoringInstance]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader("Instances")
                .padding(.bottom, 8)
            ForEach(instances) { instance in
                VStack(alignment: .leading, spacing: 2) {
                    Text([instance.service, instance.environment]
                        .filter { !$0.isEmpty }
                        .joined(separator: " · "))
                        .font(.subheadline.weight(.medium))
                    Text([
                        instance.release.map { "release \($0)" },
                        instance.runtime,
                        "seen \(relativePanelDate(instance.lastSeen))",
                    ].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 6)
                if instance.id != instances.last?.id {
                    Divider().overlay(Theme.cardBorder)
                }
            }
        }
        .padding(16)
        .cardStyle()
    }

    private var issuesCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader("Open Issues")
                .padding(.bottom, 8)
            if issues.isEmpty {
                Text("No unresolved issues. 🎉")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .padding(.vertical, 6)
            }
            ForEach(issues) { issue in
                VStack(alignment: .leading, spacing: 4) {
                    Text(issue.displayTitle)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                    if let culprit = issue.culprit, !culprit.isEmpty {
                        Text(culprit)
                            .font(.caption.monospaced())
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Text("\(issue.count) total · \(issue.count24h) in 24h · last \(relativePanelDate(issue.lastSeen))")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    if issue.sparkline.count > 1 {
                        miniBarChart(values: issue.sparkline.map(Double.init), color: .orange, height: 24)
                    }
                }
                .padding(.vertical, 8)
                if issue.id != issues.last?.id {
                    Divider().overlay(Theme.cardBorder)
                }
            }
        }
        .padding(16)
        .cardStyle()
    }

    private var metricsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader("Metrics")
                .padding(.bottom, 8)
            if let metrics {
                Text("\(metrics.seriesUsed) of \(metrics.seriesLimit) series used")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.bottom, 6)
                if metrics.metrics.isEmpty {
                    Text("No metrics recorded yet.")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .padding(.vertical, 6)
                }
                ForEach(metrics.metrics) { metric in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(metric.name)
                                .font(.subheadline.monospaced())
                                .lineLimit(1)
                            Text([
                                metric.type,
                                metric.tagKeys.isEmpty ? nil : "tags: \(metric.tagKeys.joined(separator: ", "))",
                                "seen \(relativePanelDate(metric.lastSeen))",
                            ].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption2)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text("\(metric.series) series")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 6)
                    if metric.id != metrics.metrics.last?.id {
                        Divider().overlay(Theme.cardBorder)
                    }
                }
            } else {
                Text("Metrics unavailable right now.")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .padding(.vertical, 6)
            }
        }
        .padding(16)
        .cardStyle()
    }

    private var eventsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader("Recent Events")
                .padding(.bottom, 8)
            if events.isEmpty {
                Text("No events in this range.")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .padding(.vertical, 6)
            }
            ForEach(events) { event in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(event.name)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Spacer()
                        Text(relativePanelDate(event.timestamp))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    if let detail = event.detailText {
                        Text(detail)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.vertical, 6)
                if event.id != events.last?.id {
                    Divider().overlay(Theme.cardBorder)
                }
            }
        }
        .padding(16)
        .cardStyle()
    }

    private var projectInfoCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader("Project")
                .padding(.bottom, 8)
            infoRow(label: "Tier", value: project.tier.capitalized)
            Divider().overlay(Theme.cardBorder)
            infoRow(label: "Keys", value: "\(project.keysCount) of \(project.keysLimit)")
            Divider().overlay(Theme.cardBorder)
            infoRow(label: "Errors / day", value: "\(project.errorsPerDay)")
            Divider().overlay(Theme.cardBorder)
            infoRow(label: "Events / day", value: "\(project.eventsPerDay)")
            if !project.linkedServers.isEmpty {
                Divider().overlay(Theme.cardBorder)
                infoRow(
                    label: "Linked servers",
                    value: project.linkedServers.map { $0.name }.joined(separator: ", ")
                )
            }
            Divider().overlay(Theme.cardBorder)
            infoRow(label: "Created", value: absolutePanelDate(project.createdAt))
        }
        .padding(16)
        .cardStyle()
    }

    // MARK: Helpers

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption.bold())
            .foregroundColor(.secondary)
            .textCase(.uppercase)
    }

    private func figure(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.subheadline.bold().monospacedDigit())
            Text(label)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.subheadline)
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.subheadline)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 8)
    }

    // MARK: Actions

    @MainActor
    private func load() async {
        if overview == nil { isLoading = true }
        defer { isLoading = false }
        // Each section loads independently so one failing endpoint (e.g.
        // the monitoring node being unreachable) doesn't blank the rest.
        do {
            overview = try await APIClient.shared.monitoringOverview(
                projectUUID: project.uuid, range: range
            )
            errorMessage = nil
        } catch {
            handle(error)
        }
        if let loaded = try? await APIClient.shared.monitoringIssues(projectUUID: project.uuid) {
            issues = loaded
        }
        if let loaded = try? await APIClient.shared.monitoringMetrics(projectUUID: project.uuid) {
            metrics = loaded
        }
        if let loaded = try? await APIClient.shared.monitoringEvents(
            projectUUID: project.uuid, range: range
        ) {
            events = loaded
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
