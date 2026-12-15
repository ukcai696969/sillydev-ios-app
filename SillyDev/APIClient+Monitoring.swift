import Foundation

// MARK: - Monitoring API (read-only)
//
// GET /monitoring/projects                       projects + account meta
// GET /monitoring/projects/summary               24h figures per project
// GET /monitoring/projects/{project}/overview    status/totals/instances
// GET /monitoring/projects/{project}/issues      grouped errors
// GET /monitoring/projects/{project}/metrics     recorded metric names
// GET /monitoring/projects/{project}/events      recorded events
//
// {project} is the project UUID. Data endpoints answer plain JSON with
// Unix-second times (no Fractal envelope) and 503 while the monitoring
// service is unreachable; the list answers 409 while monitoring is off.

extension APIClient {

    /// `GET /monitoring/projects`
    func monitoringProjects() async throws -> MonitoringProjectsResult {
        let response: MonitoringProjectsResponse = try await get("monitoring/projects")
        return response.model
    }

    /// `GET /monitoring/projects/summary` — keyed by project UUID. A
    /// project whose node is unreachable comes back `unavailable: true`
    /// instead of failing the whole call.
    func monitoringSummary() async throws -> [String: MonitoringProjectSummary] {
        let response: MonitoringSummaryResponse = try await get("monitoring/projects/summary")
        return response.data.mapValues { $0.model }
    }

    /// `GET /monitoring/projects/{project}/overview?range=24h`
    /// Range is one of 1h, 6h, 24h, 7d, 30d, 90d, 1y.
    func monitoringOverview(projectUUID: String, range: String = "24h") async throws -> MonitoringOverview {
        let dto: MonitoringOverviewDTO = try await get(
            "monitoring/projects/\(escapeSegment(projectUUID))/overview",
            query: [URLQueryItem(name: "range", value: range)]
        )
        return dto.model
    }

    /// `GET /monitoring/projects/{project}/issues?status=unresolved&per_page=50`
    /// Status is unresolved, resolved, ignored or all.
    func monitoringIssues(projectUUID: String, status: String = "unresolved") async throws -> [MonitoringIssue] {
        let response: MonitoringIssuesResponse = try await get(
            "monitoring/projects/\(escapeSegment(projectUUID))/issues",
            query: [
                URLQueryItem(name: "status", value: status),
                URLQueryItem(name: "per_page", value: "50"),
            ]
        )
        return response.data.map { $0.model }
    }

    /// `GET /monitoring/projects/{project}/metrics`
    func monitoringMetrics(projectUUID: String) async throws -> MonitoringMetricsResult {
        let response: MonitoringMetricsResponse = try await get(
            "monitoring/projects/\(escapeSegment(projectUUID))/metrics"
        )
        return response.model
    }

    /// `GET /monitoring/projects/{project}/events?range=24h&limit=50`
    func monitoringEvents(projectUUID: String, range: String = "24h") async throws -> [MonitoringEvent] {
        let response: MonitoringEventsResponse = try await get(
            "monitoring/projects/\(escapeSegment(projectUUID))/events",
            query: [
                URLQueryItem(name: "range", value: range),
                URLQueryItem(name: "limit", value: "50"),
            ]
        )
        return response.data.map { $0.model }
    }
}
