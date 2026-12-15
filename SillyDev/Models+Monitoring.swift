import Foundation

// MARK: - Monitoring models
//
// Wire shapes from the panel spec:
//   GET /monitoring/projects            Fractal list + meta {tier,
//                                       project_limit, can_create,
//                                       email_verified}
//   GET /monitoring/projects/summary    {data: {<uuid>: {unavailable,
//                                       status, last_heartbeat, errors,
//                                       requests, error_rate, p95,
//                                       events_today, instances,
//                                       latest_issue, hourly}}}
//   GET .../{project}/overview          plain JSON (no envelope), Unix
//                                       second times: status, instances,
//                                       totals, series, recent_*
//   GET .../{project}/issues            {data: [issue], pagination}
//   GET .../{project}/metrics           {metrics: [...], series_used,
//                                       series_limit}
//   GET .../{project}/events            {data: [event], next}
// All decoding is tolerant (Flex* helpers).

struct MonitoringProject: Identifiable, Hashable {
    struct LinkedServer: Identifiable, Hashable {
        var uuid: String
        var identifier: String
        var name: String
        var id: String { uuid.isEmpty ? identifier : uuid }
    }

    var uuid: String
    var name: String
    /// "free" or "paid" (paid while any owned server has a paid plan).
    var tier: String
    var disabled: Bool
    var suspensionReason: String?
    var keysCount: Int
    var keysLimit: Int
    var errorsPerDay: Int
    var eventsPerDay: Int
    var seriesLimit: Int
    var linkedServers: [LinkedServer]
    var createdAt: Date?

    var id: String { uuid }
}

struct MonitoringProjectsResult: Hashable {
    var projects: [MonitoringProject]
    var tier: String
    var projectLimit: Int
    var canCreate: Bool
    var emailVerified: Bool
}

/// 24-hour figures for one project, from /monitoring/projects/summary.
struct MonitoringProjectSummary: Hashable {
    /// True when the project's monitoring node could not be reached;
    /// every other field is then meaningless.
    var unavailable: Bool
    /// "up", "down" or "unknown".
    var status: String?
    var lastHeartbeat: Date?
    var errors: Int
    var requests: Int
    /// Fraction (0.0009 = 0.09%), nil when there were no requests.
    var errorRate: Double?
    /// p95 latency in milliseconds.
    var p95: Double?
    var eventsToday: Int
    var instances: Int
    var latestIssueTitle: String?
    var latestIssueType: String?
    var latestIssueLastSeen: Date?
}

struct MonitoringInstance: Identifiable, Hashable {
    var service: String
    var environment: String
    var instance: String
    var release: String?
    var runtime: String?
    var lastSeen: Date?

    var id: String { "\(service)-\(environment)-\(instance)" }
}

struct MonitoringOverview: Hashable {
    /// "up", "down" or "unknown".
    var status: String
    var lastHeartbeat: Date?
    var instances: [MonitoringInstance]
    var requests: Int
    var errors: Int
    var errorRate: Double?
    var p50: Double?
    var p95: Double?
    /// Values only (timestamps dropped) for a mini bar chart.
    var requestSeries: [Double]
    var errorSeries: [Double]
}

struct MonitoringIssue: Identifiable, Hashable {
    var fingerprint: String
    var type: String
    var title: String
    var culprit: String?
    /// "unresolved", "resolved" or "ignored".
    var status: String
    var count: Int
    var count24h: Int
    var firstSeen: Date?
    var lastSeen: Date?
    var environments: [String]
    var services: [String]
    /// Hourly counts for the last 24 hours, oldest first.
    var sparkline: [Int]

    var id: String { fingerprint.isEmpty ? "\(type)-\(title)" : fingerprint }

    var displayTitle: String {
        if title.isEmpty { return type }
        if type.isEmpty || title.hasPrefix(type) { return title }
        return "\(type): \(title)"
    }
}

struct MonitoringMetric: Identifiable, Hashable {
    var name: String
    /// "counter", "gauge" or "histogram".
    var type: String
    var tagKeys: [String]
    var series: Int
    var lastSeen: Date?

    var id: String { name }
}

struct MonitoringMetricsResult: Hashable {
    var metrics: [MonitoringMetric]
    var seriesUsed: Int
    var seriesLimit: Int
}

struct MonitoringEvent: Identifiable, Hashable {
    var eventId: Int
    var timestamp: Date?
    var name: String
    var service: String
    var environment: String
    var attributes: [String: String]

    var id: Int { eventId }

    var detailText: String? {
        let parts = [service, environment].filter { !$0.isEmpty }
        let attrs = attributes
            .filter { !$0.value.isEmpty }
            .sorted { $0.key < $1.key }
            .map { "\($0.key): \($0.value)" }
        let all = parts + attrs
        return all.isEmpty ? nil : all.joined(separator: " · ")
    }
}

// MARK: - DTOs

/// Unix seconds (int, double or string) -> Date.
private func unixDate(_ seconds: Int?) -> Date? {
    guard let seconds, seconds > 0 else { return nil }
    return Date(timeIntervalSince1970: TimeInterval(seconds))
}

struct MonitoringProjectDTO: Decodable {
    struct LimitsDTO: Decodable {
        let series: Int
        let errorsPerDay: Int
        let eventsPerDay: Int

        enum CodingKeys: String, CodingKey {
            case series
            case errorsPerDay = "errors_per_day"
            case eventsPerDay = "events_per_day"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            series = c.flexInt(.series)
            errorsPerDay = c.flexInt(.errorsPerDay)
            eventsPerDay = c.flexInt(.eventsPerDay)
        }
    }

    struct LinkedServerDTO: Decodable {
        let uuid: String
        let identifier: String
        let name: String

        enum CodingKeys: String, CodingKey {
            case uuid, identifier, name
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            uuid = c.flexString(.uuid)
            identifier = c.flexString(.identifier)
            name = c.flexString(.name)
        }
    }

    let uuid: String
    let name: String
    let tier: String
    let disabled: Bool
    let suspensionReason: String?
    let limits: LimitsDTO?
    let keysLimit: Int
    let servers: [LinkedServerDTO]
    let keysCount: Int
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case uuid, name, tier, disabled, limits, servers
        case suspensionReason = "suspension_reason"
        case keysLimit = "keys_limit"
        case keysCount = "keys_count"
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = c.flexString(.uuid)
        name = c.flexString(.name)
        tier = c.flexString(.tier, default: "free")
        disabled = c.flexBool(.disabled)
        suspensionReason = c.flexStringOpt(.suspensionReason)
        limits = (try? c.decodeIfPresent(LimitsDTO.self, forKey: .limits)) ?? nil
        keysLimit = c.flexInt(.keysLimit)
        servers = ((try? c.decodeIfPresent([LinkedServerDTO].self, forKey: .servers)) ?? nil) ?? []
        keysCount = c.flexInt(.keysCount)
        createdAt = c.flexStringOpt(.createdAt)
    }

    var model: MonitoringProject {
        MonitoringProject(
            uuid: uuid,
            name: name,
            tier: tier,
            disabled: disabled,
            suspensionReason: suspensionReason,
            keysCount: keysCount,
            keysLimit: keysLimit,
            errorsPerDay: limits?.errorsPerDay ?? 0,
            eventsPerDay: limits?.eventsPerDay ?? 0,
            seriesLimit: limits?.series ?? 0,
            linkedServers: servers.map {
                MonitoringProject.LinkedServer(uuid: $0.uuid, identifier: $0.identifier, name: $0.name)
            },
            createdAt: parsePanelISODate(createdAt)
        )
    }
}

struct MonitoringProjectsResponse: Decodable {
    struct MetaDTO: Decodable {
        let tier: String
        let projectLimit: Int
        let canCreate: Bool
        let emailVerified: Bool

        enum CodingKeys: String, CodingKey {
            case tier
            case projectLimit = "project_limit"
            case canCreate = "can_create"
            case emailVerified = "email_verified"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            tier = c.flexString(.tier, default: "free")
            projectLimit = c.flexInt(.projectLimit)
            canCreate = c.flexBool(.canCreate)
            emailVerified = c.flexBool(.emailVerified)
        }
    }

    let data: [FractalItem<MonitoringProjectDTO>]
    let meta: MetaDTO?

    enum CodingKeys: String, CodingKey {
        case data, meta
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        data = ((try? c.decodeIfPresent([FractalItem<MonitoringProjectDTO>].self, forKey: .data)) ?? nil) ?? []
        meta = (try? c.decodeIfPresent(MetaDTO.self, forKey: .meta)) ?? nil
    }

    var model: MonitoringProjectsResult {
        MonitoringProjectsResult(
            projects: data.map { $0.attributes.model },
            tier: meta?.tier ?? "free",
            projectLimit: meta?.projectLimit ?? 0,
            canCreate: meta?.canCreate ?? false,
            emailVerified: meta?.emailVerified ?? false
        )
    }
}

struct MonitoringSummaryResponse: Decodable {
    struct SummaryDTO: Decodable {
        struct LatestIssueDTO: Decodable {
            let type: String?
            let title: String?
            let lastSeen: Int?

            enum CodingKeys: String, CodingKey {
                case type, title
                case lastSeen = "last_seen"
            }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                type = c.flexStringOpt(.type)
                title = c.flexStringOpt(.title)
                lastSeen = c.flexIntOpt(.lastSeen)
            }
        }

        let unavailable: Bool
        let status: String?
        let lastHeartbeat: Int?
        let errors: Int
        let requests: Int
        let errorRate: Double?
        let p95: Double?
        let eventsToday: Int
        let instances: Int
        let latestIssue: LatestIssueDTO?

        enum CodingKeys: String, CodingKey {
            case unavailable, status, errors, requests, p95, instances
            case lastHeartbeat = "last_heartbeat"
            case errorRate = "error_rate"
            case eventsToday = "events_today"
            case latestIssue = "latest_issue"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            unavailable = c.flexBool(.unavailable)
            status = c.flexStringOpt(.status)
            lastHeartbeat = c.flexIntOpt(.lastHeartbeat)
            errors = c.flexInt(.errors)
            requests = c.flexInt(.requests)
            errorRate = c.flexDoubleOpt(.errorRate)
            p95 = c.flexDoubleOpt(.p95)
            eventsToday = c.flexInt(.eventsToday)
            instances = c.flexInt(.instances)
            latestIssue = (try? c.decodeIfPresent(LatestIssueDTO.self, forKey: .latestIssue)) ?? nil
        }

        var model: MonitoringProjectSummary {
            MonitoringProjectSummary(
                unavailable: unavailable,
                status: status,
                lastHeartbeat: unixDate(lastHeartbeat),
                errors: errors,
                requests: requests,
                errorRate: errorRate,
                p95: p95,
                eventsToday: eventsToday,
                instances: instances,
                latestIssueTitle: latestIssue?.title,
                latestIssueType: latestIssue?.type,
                latestIssueLastSeen: unixDate(latestIssue?.lastSeen)
            )
        }
    }

    /// Keyed by project UUID.
    let data: [String: SummaryDTO]

    enum CodingKeys: String, CodingKey { case data }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        data = ((try? c.decodeIfPresent([String: SummaryDTO].self, forKey: .data)) ?? nil) ?? [:]
    }
}

struct MonitoringOverviewDTO: Decodable {
    struct InstanceDTO: Decodable {
        let service: String
        let environment: String
        let instance: String
        let release: String?
        let runtime: String?
        let lastSeen: Int?

        enum CodingKeys: String, CodingKey {
            case service, environment, instance, release, runtime
            case lastSeen = "last_seen"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            service = c.flexString(.service)
            environment = c.flexString(.environment)
            instance = c.flexString(.instance)
            release = c.flexStringOpt(.release)
            runtime = c.flexStringOpt(.runtime)
            lastSeen = c.flexIntOpt(.lastSeen)
        }

        var model: MonitoringInstance {
            MonitoringInstance(service: service, environment: environment,
                               instance: instance, release: release,
                               runtime: runtime, lastSeen: unixDate(lastSeen))
        }
    }

    struct TotalsDTO: Decodable {
        let requests: Int
        let errors: Int
        let errorRate: Double?
        let p50: Double?
        let p95: Double?

        enum CodingKeys: String, CodingKey {
            case requests, errors, p50, p95
            case errorRate = "error_rate"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            requests = c.flexInt(.requests)
            errors = c.flexInt(.errors)
            errorRate = c.flexDoubleOpt(.errorRate)
            p50 = c.flexDoubleOpt(.p50)
            p95 = c.flexDoubleOpt(.p95)
        }
    }

    let status: String
    let lastHeartbeat: Int?
    let instances: [InstanceDTO]
    let totals: TotalsDTO?
    /// e.g. {"requests": [[unix, value], ...], "errors": [...]}
    let series: [String: [[Double]]]

    enum CodingKeys: String, CodingKey {
        case status, instances, totals, series
        case lastHeartbeat = "last_heartbeat"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = c.flexString(.status, default: "unknown")
        lastHeartbeat = c.flexIntOpt(.lastHeartbeat)
        instances = ((try? c.decodeIfPresent([InstanceDTO].self, forKey: .instances)) ?? nil) ?? []
        totals = (try? c.decodeIfPresent(TotalsDTO.self, forKey: .totals)) ?? nil
        series = ((try? c.decodeIfPresent([String: [[Double]]].self, forKey: .series)) ?? nil) ?? [:]
    }

    var model: MonitoringOverview {
        MonitoringOverview(
            status: status,
            lastHeartbeat: unixDate(lastHeartbeat),
            instances: instances.map { $0.model },
            requests: totals?.requests ?? 0,
            errors: totals?.errors ?? 0,
            errorRate: totals?.errorRate,
            p50: totals?.p50,
            p95: totals?.p95,
            requestSeries: (series["requests"] ?? []).compactMap { $0.count > 1 ? $0[1] : nil },
            errorSeries: (series["errors"] ?? []).compactMap { $0.count > 1 ? $0[1] : nil }
        )
    }
}

struct MonitoringIssueDTO: Decodable {
    let fingerprint: String
    let type: String
    let title: String
    let culprit: String?
    let status: String
    let count: Int
    let count24h: Int
    let firstSeen: Int?
    let lastSeen: Int?
    let environments: [String]
    let services: [String]
    let sparkline: [Int]

    enum CodingKeys: String, CodingKey {
        case fingerprint, type, title, culprit, status, count
        case environments, services, sparkline
        case count24h = "count_24h"
        case firstSeen = "first_seen"
        case lastSeen = "last_seen"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fingerprint = c.flexString(.fingerprint)
        type = c.flexString(.type)
        title = c.flexString(.title)
        culprit = c.flexStringOpt(.culprit)
        status = c.flexString(.status, default: "unresolved")
        count = c.flexInt(.count)
        count24h = c.flexInt(.count24h)
        firstSeen = c.flexIntOpt(.firstSeen)
        lastSeen = c.flexIntOpt(.lastSeen)
        environments = Self.stringList(c, .environments)
        services = Self.stringList(c, .services)
        let rawSpark = ((try? c.decodeIfPresent([FlexInt].self, forKey: .sparkline)) ?? nil) ?? []
        sparkline = rawSpark.map { $0.value ?? 0 }
    }

    private static func stringList(
        _ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys
    ) -> [String] {
        let raw = ((try? container.decodeIfPresent([FlexString].self, forKey: key)) ?? nil) ?? []
        return raw.compactMap { $0.value }
    }

    var model: MonitoringIssue {
        MonitoringIssue(
            fingerprint: fingerprint, type: type, title: title,
            culprit: culprit, status: status, count: count,
            count24h: count24h, firstSeen: unixDate(firstSeen),
            lastSeen: unixDate(lastSeen), environments: environments,
            services: services, sparkline: sparkline
        )
    }
}

struct MonitoringIssuesResponse: Decodable {
    let data: [MonitoringIssueDTO]

    enum CodingKeys: String, CodingKey { case data }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        data = ((try? c.decodeIfPresent([MonitoringIssueDTO].self, forKey: .data)) ?? nil) ?? []
    }
}

struct MonitoringMetricsResponse: Decodable {
    struct MetricDTO: Decodable {
        let name: String
        let type: String
        let tagKeys: [String]
        let series: Int
        let lastSeen: Int?

        enum CodingKeys: String, CodingKey {
            case name, type, series
            case tagKeys = "tag_keys"
            case lastSeen = "last_seen"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = c.flexString(.name)
            type = c.flexString(.type)
            let rawTags = ((try? c.decodeIfPresent([FlexString].self, forKey: .tagKeys)) ?? nil) ?? []
            tagKeys = rawTags.compactMap { $0.value }
            series = c.flexInt(.series)
            lastSeen = c.flexIntOpt(.lastSeen)
        }

        var model: MonitoringMetric {
            MonitoringMetric(name: name, type: type, tagKeys: tagKeys,
                             series: series, lastSeen: unixDate(lastSeen))
        }
    }

    let metrics: [MetricDTO]
    let seriesUsed: Int
    let seriesLimit: Int

    enum CodingKeys: String, CodingKey {
        case metrics
        case seriesUsed = "series_used"
        case seriesLimit = "series_limit"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        metrics = ((try? c.decodeIfPresent([MetricDTO].self, forKey: .metrics)) ?? nil) ?? []
        seriesUsed = c.flexInt(.seriesUsed)
        seriesLimit = c.flexInt(.seriesLimit)
    }

    var model: MonitoringMetricsResult {
        MonitoringMetricsResult(metrics: metrics.map { $0.model },
                                seriesUsed: seriesUsed, seriesLimit: seriesLimit)
    }
}

struct MonitoringEventsResponse: Decodable {
    struct EventDTO: Decodable {
        let eventId: Int
        let ts: Int?
        let name: String
        let service: String
        let environment: String
        let attributes: [String: String]

        enum CodingKeys: String, CodingKey {
            case id, ts, name, service, environment, attributes
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            eventId = c.flexInt(.id)
            ts = c.flexIntOpt(.ts)
            name = c.flexString(.name)
            service = c.flexString(.service)
            environment = c.flexString(.environment)
            let raw = ((try? c.decodeIfPresent([String: FlexString].self, forKey: .attributes)) ?? nil) ?? [:]
            attributes = raw.compactMapValues { $0.value }
        }

        var model: MonitoringEvent {
            MonitoringEvent(eventId: eventId, timestamp: unixDate(ts),
                            name: name, service: service,
                            environment: environment, attributes: attributes)
        }
    }

    let data: [EventDTO]

    enum CodingKeys: String, CodingKey { case data }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        data = ((try? c.decodeIfPresent([EventDTO].self, forKey: .data)) ?? nil) ?? []
    }
}
