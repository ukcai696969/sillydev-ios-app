import Foundation

// MARK: - Server extras models (v2)
//
// Value types for the extra server features: subusers, schedule tasks,
// activity/history, alert settings and Docker image choices. Wire DTOs
// live in APIClient+ServerExtras.swift; shapes verified against
// https://sillydev.co.uk/docs/panel/openapi.json.

// MARK: Subusers

struct Subuser: Identifiable, Hashable {
    /// Account UUID; used as `{user}` in the subuser paths.
    var uuid: String
    var identifier: String
    var username: String
    var email: String
    var image: String?
    var twoFactorEnabled: Bool
    var createdAt: Date?
    /// Permission strings, e.g. "control.console", "file.read".
    var permissions: [String]
    /// When access ends by itself; nil = never.
    var expiresAt: Date?

    var id: String { uuid }

    init(uuid: String, identifier: String = "", username: String = "",
         email: String = "", image: String? = nil,
         twoFactorEnabled: Bool = false, createdAt: Date? = nil,
         permissions: [String] = [], expiresAt: Date? = nil) {
        self.uuid = uuid
        self.identifier = identifier
        self.username = username
        self.email = email
        self.image = image
        self.twoFactorEnabled = twoFactorEnabled
        self.createdAt = createdAt
        self.permissions = permissions
        self.expiresAt = expiresAt
    }
}

/// One group from `GET /permissions`, e.g. group "control" with keys
/// "start", "stop", ... A full permission string is "group.key".
struct PermissionGroup: Identifiable, Hashable {
    struct Entry: Identifiable, Hashable {
        /// Full permission string, e.g. "control.start".
        var permission: String
        var description: String
        var id: String { permission }
    }

    var name: String
    var description: String
    var entries: [Entry]

    var id: String { name }
}

// MARK: Schedule tasks

struct ScheduleTask: Identifiable, Hashable {
    var id: Int
    /// Place in the schedule, starting at 1.
    var sequenceId: Int
    /// "command", "power" or "backup".
    var action: String
    /// Command text, power signal ("start"/"stop"/"restart"/"kill"),
    /// or files to leave out of a backup.
    var payload: String
    /// Seconds to wait after the previous task before running.
    var timeOffset: Int
    var isQueued: Bool
    var continueOnFailure: Bool

    var summary: String {
        switch action {
        case "command": return payload.isEmpty ? "Command" : "Command: \(payload)"
        case "power": return "Power: \(payload)"
        case "backup": return payload.isEmpty ? "Backup" : "Backup (ignoring \(payload))"
        default: return action
        }
    }

    init(id: Int, sequenceId: Int = 0, action: String, payload: String = "",
         timeOffset: Int = 0, isQueued: Bool = false,
         continueOnFailure: Bool = false) {
        self.id = id
        self.sequenceId = sequenceId
        self.action = action
        self.payload = payload
        self.timeOffset = timeOffset
        self.isQueued = isQueued
        self.continueOnFailure = continueOnFailure
    }
}

// MARK: Activity

struct ServerActivityEntry: Identifiable, Hashable {
    /// Stable unique key (a hash, not a database ID).
    var id: String
    /// e.g. "server:power.start", "server:file.write".
    var event: String
    var isApi: Bool
    /// Only shown for your own actions.
    var ip: String?
    var descriptionText: String?
    var timestamp: Date?

    /// "server:power.start" -> "Power start" for display.
    var displayEvent: String {
        var text = event
        if text.hasPrefix("server:") { text = String(text.dropFirst("server:".count)) }
        text = text.replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: "_", with: " ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    init(id: String, event: String, isApi: Bool = false, ip: String? = nil,
         descriptionText: String? = nil, timestamp: Date? = nil) {
        self.id = id
        self.event = event
        self.isApi = isApi
        self.ip = ip
        self.descriptionText = descriptionText
        self.timestamp = timestamp
    }
}

// MARK: Resource history

struct ServerHistory: Hashable {
    struct Point: Identifiable, Hashable {
        /// Unix seconds.
        var ts: Int
        var cpuAvg: Double
        var cpuMax: Double
        var memoryAvg: Double
        var memoryMax: Double
        var memoryLimit: Double
        var networkRx: Double
        var networkTx: Double

        var id: Int { ts }
        var date: Date { Date(timeIntervalSince1970: TimeInterval(ts)) }
    }

    struct Event: Identifiable, Hashable {
        var ts: Int
        /// e.g. "started", "stopped", "crashed".
        var name: String

        var id: String { "\(ts)-\(name)" }
        var date: Date { Date(timeIntervalSince1970: TimeInterval(ts)) }
    }

    var resolution: Int
    var step: Int
    var points: [Point]
    var events: [Event]
    var eventsTruncated: Bool

    init(resolution: Int = 0, step: Int = 0, points: [Point] = [],
         events: [Event] = [], eventsTruncated: Bool = false) {
        self.resolution = resolution
        self.step = step
        self.points = points
        self.events = events
        self.eventsTruncated = eventsTruncated
    }
}

// MARK: Alert settings

struct ServerAlertSettings: Hashable {
    var email: Bool
    var crash: Bool
    var crashLoop: Bool
    var oom: Bool
    var disk: Bool
    var diskPercent: Int
    var diskPercentEditable: Bool
    var webhookSet: Bool
    /// "discord", "custom" or nil.
    var webhookType: String?
    /// Host + last few characters of the webhook address.
    var webhookMasked: String?
    var webhooksAvailable: Bool
    var paid: Bool
    var cooldownMinutes: Int
    var dailyLimit: Int

    init(email: Bool = false, crash: Bool = false, crashLoop: Bool = false,
         oom: Bool = false, disk: Bool = false, diskPercent: Int = 90,
         diskPercentEditable: Bool = false, webhookSet: Bool = false,
         webhookType: String? = nil, webhookMasked: String? = nil,
         webhooksAvailable: Bool = false, paid: Bool = false,
         cooldownMinutes: Int = 0, dailyLimit: Int = 0) {
        self.email = email
        self.crash = crash
        self.crashLoop = crashLoop
        self.oom = oom
        self.disk = disk
        self.diskPercent = diskPercent
        self.diskPercentEditable = diskPercentEditable
        self.webhookSet = webhookSet
        self.webhookType = webhookType
        self.webhookMasked = webhookMasked
        self.webhooksAvailable = webhooksAvailable
        self.paid = paid
        self.cooldownMinutes = cooldownMinutes
        self.dailyLimit = dailyLimit
    }
}

/// What to do with the alert webhook on update: the spec keeps it when
/// `webhook_url` is left out and removes it when sent as null.
enum AlertWebhookChange: Hashable {
    case keep
    case remove
    case set(String)
}

// MARK: Docker images

struct DockerImageOption: Identifiable, Hashable {
    /// Display name, e.g. "Node.js 22".
    var name: String
    /// Image value sent to the API, e.g. "ghcr.io/pterodactyl/yolks:nodejs_22".
    var image: String

    var id: String { image }
}
