import Foundation

// MARK: - Models
//
// Plain value types mapped from the Silly Development client API
// (https://sillydev.co.uk/docs/panel/openapi.json). The wire format is
// Fractal: an item is `{object, attributes}`, a list is
// `{object: "list", data: [...], meta: {pagination: ...}}`.
// Decoding DTOs live in APIClient.swift; these types are what the UI uses.

// MARK: Server

struct Server: Identifiable, Hashable {
    /// Resource limits. Memory/disk/swap are MiB, cpu is % of one core
    /// (100 = 1 core), io is the block-IO weight (10...1000).
    /// 0 means unlimited for memory/disk/cpu; swap 0 = none, -1 = unlimited.
    struct Limits: Hashable {
        var memory: Int
        var disk: Int
        var cpu: Int
        var swap: Int
        var io: Int
        var threads: String?
        var oomDisabled: Bool

        init(memory: Int = 0, disk: Int = 0, cpu: Int = 0, swap: Int = 0,
             io: Int = 500, threads: String? = nil, oomDisabled: Bool = false) {
            self.memory = memory
            self.disk = disk
            self.cpu = cpu
            self.swap = swap
            self.io = io
            self.threads = threads
            self.oomDisabled = oomDisabled
        }
    }

    /// NOTE: the live spec's `feature_limits` only contains `allocations`
    /// and `backups` — there is no `databases` field. It is kept here as an
    /// optional so it decodes if the panel ever adds it.
    struct FeatureLimits: Hashable {
        var databases: Int?
        var allocations: Int
        var backups: Int

        init(databases: Int? = nil, allocations: Int = 0, backups: Int = 0) {
            self.databases = databases
            self.allocations = allocations
            self.backups = backups
        }
    }

    /// The 8-character identifier used in panel URLs and API paths.
    let id: String
    var uuid: String
    var name: String
    var description: String?
    /// Name of the node the server runs on, e.g. "London 3".
    var node: String
    /// nil when installed and available. Otherwise one of: "installing",
    /// "install_failed", "reinstall_failed", "suspended",
    /// "billing_suspended", "restoring_backup", "deleting".
    var status: String?
    var isSuspended: Bool
    var isInstalling: Bool
    var isTransferring: Bool
    var limits: Limits
    var featureLimits: FeatureLimits
    /// Docker image the server runs, e.g. "ghcr.io/pterodactyl/yolks:nodejs_22".
    var dockerImage: String?
    /// Startup command with variable values filled in.
    var invocation: String?
    /// Egg (runtime template) info; only present because APIClient asks for
    /// `include=egg`. Nil if the panel did not return it.
    var eggName: String?
    var eggUuid: String?
    var eggFeatures: [String]?
    /// Allocations are always included in server responses. Without the
    /// `allocation.read` permission only the primary one is listed.
    var allocations: [Allocation]
    /// Startup variables, always included unless the key lacks
    /// `startup.read` (then the panel sends a `null_resource` and this is []).
    var variables: [StartupVariable]
    var isOwner: Bool
    var isPaid: Bool
    var isNodeUnderMaintenance: Bool
    var sftpHost: String?
    var sftpPort: Int?

    /// Alias for `id` (the 8-character identifier).
    var identifier: String { id }

    /// Primary allocation, if any.
    var primaryAllocation: Allocation? {
        allocations.first(where: { $0.isPrimary }) ?? allocations.first
    }

    init(id: String, uuid: String, name: String, description: String? = nil,
         node: String = "", status: String? = nil,
         isSuspended: Bool = false, isInstalling: Bool = false,
         isTransferring: Bool = false,
         limits: Limits = Limits(), featureLimits: FeatureLimits = FeatureLimits(),
         dockerImage: String? = nil, invocation: String? = nil,
         eggName: String? = nil, eggUuid: String? = nil,
         eggFeatures: [String]? = nil,
         allocations: [Allocation] = [], variables: [StartupVariable] = [],
         isOwner: Bool = true, isPaid: Bool = false,
         isNodeUnderMaintenance: Bool = false,
         sftpHost: String? = nil, sftpPort: Int? = nil) {
        self.id = id
        self.uuid = uuid
        self.name = name
        self.description = description
        self.node = node
        self.status = status
        self.isSuspended = isSuspended
        self.isInstalling = isInstalling
        self.isTransferring = isTransferring
        self.limits = limits
        self.featureLimits = featureLimits
        self.dockerImage = dockerImage
        self.invocation = invocation
        self.eggName = eggName
        self.eggUuid = eggUuid
        self.eggFeatures = eggFeatures
        self.allocations = allocations
        self.variables = variables
        self.isOwner = isOwner
        self.isPaid = isPaid
        self.isNodeUnderMaintenance = isNodeUnderMaintenance
        self.sftpHost = sftpHost
        self.sftpPort = sftpPort
    }
}

// MARK: Server resources

struct ServerResources: Hashable {
    /// "offline", "starting", "running" or "stopping".
    var state: String
    /// CPU use as % of one core (150 = 1.5 cores).
    var cpuAbsolute: Double
    var memoryBytes: Int64
    var diskBytes: Int64
    var networkRxBytes: Int64
    var networkTxBytes: Int64
    /// Milliseconds since the server started; 0 when offline.
    var uptimeMs: Int64
    var isSuspended: Bool
    /// True while the node is still loading the server after a restart.
    var isBooting: Bool

    var isRunning: Bool { state == "running" }

    init(state: String, cpuAbsolute: Double = 0, memoryBytes: Int64 = 0,
         diskBytes: Int64 = 0, networkRxBytes: Int64 = 0,
         networkTxBytes: Int64 = 0, uptimeMs: Int64 = 0,
         isSuspended: Bool = false, isBooting: Bool = false) {
        self.state = state
        self.cpuAbsolute = cpuAbsolute
        self.memoryBytes = memoryBytes
        self.diskBytes = diskBytes
        self.networkRxBytes = networkRxBytes
        self.networkTxBytes = networkTxBytes
        self.uptimeMs = uptimeMs
        self.isSuspended = isSuspended
        self.isBooting = isBooting
    }
}

// MARK: Account

struct Account: Identifiable, Hashable {
    var id: Int
    var username: String
    var email: String
    var firstName: String
    var lastName: String
    var language: String
    /// Wire name is `admin`.
    var isAdmin: Bool

    var fullName: String {
        [firstName, lastName].filter { !$0.isEmpty }.joined(separator: " ")
    }

    init(id: Int, username: String, email: String, firstName: String = "",
         lastName: String = "", language: String = "en", isAdmin: Bool = false) {
        self.id = id
        self.username = username
        self.email = email
        self.firstName = firstName
        self.lastName = lastName
        self.language = language
        self.isAdmin = isAdmin
    }
}

// MARK: Files

struct FileObject: Identifiable, Hashable {
    /// File/folder name without its directory. Also the identity.
    var name: String
    /// Permissions as `ls -l` shows them, e.g. "-rw-r--r--".
    var mode: String
    /// Permission bits in octal, e.g. "644".
    var modeBits: String
    var size: Int64
    var isFile: Bool
    var isSymlink: Bool
    var mimetype: String
    var createdAt: Date?
    var modifiedAt: Date?

    var id: String { name }
    var isDirectory: Bool { !isFile }

    init(name: String, mode: String = "", modeBits: String = "",
         size: Int64 = 0, isFile: Bool = true, isSymlink: Bool = false,
         mimetype: String = "", createdAt: Date? = nil, modifiedAt: Date? = nil) {
        self.name = name
        self.mode = mode
        self.modeBits = modeBits
        self.size = size
        self.isFile = isFile
        self.isSymlink = isSymlink
        self.mimetype = mimetype
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }
}

// MARK: Backups

struct Backup: Identifiable, Hashable {
    var uuid: String
    var name: String
    var ignoredFiles: [String]
    /// Hex digest only. The wire field is `checksum` in the form
    /// "sha1:<hex>" (null until the backup succeeds); the "sha1:" prefix
    /// is stripped here. `checksum` keeps the raw value.
    var sha1Hash: String?
    var checksum: String?
    var bytes: Int64
    var createdAt: Date?
    /// Null while the backup is still in progress.
    var completedAt: Date?
    var isSuccessful: Bool
    var isLocked: Bool
    /// "none", "uploading", "uploaded" or "failed" (copy in the server's
    /// own bucket), when the panel reports it.
    var remoteState: String?
    var isDaily: Bool
    var isOnlyRemote: Bool

    var id: String { uuid }
    var isInProgress: Bool { completedAt == nil }

    init(uuid: String, name: String, ignoredFiles: [String] = [],
         sha1Hash: String? = nil, checksum: String? = nil, bytes: Int64 = 0,
         createdAt: Date? = nil, completedAt: Date? = nil,
         isSuccessful: Bool = false, isLocked: Bool = false,
         remoteState: String? = nil, isDaily: Bool = false,
         isOnlyRemote: Bool = false) {
        self.uuid = uuid
        self.name = name
        self.ignoredFiles = ignoredFiles
        self.sha1Hash = sha1Hash
        self.checksum = checksum
        self.bytes = bytes
        self.createdAt = createdAt
        self.completedAt = completedAt
        self.isSuccessful = isSuccessful
        self.isLocked = isLocked
        self.remoteState = remoteState
        self.isDaily = isDaily
        self.isOnlyRemote = isOnlyRemote
    }
}

// MARK: Schedules

struct Schedule: Identifiable, Hashable {
    var id: Int
    var name: String
    // The five cron fields (wire: nested `cron` object).
    var cronMinute: String
    var cronHour: String
    var cronDayOfMonth: String
    var cronMonth: String
    var cronDayOfWeek: String
    var isActive: Bool
    var isProcessing: Bool
    var lastRunAt: Date?
    var nextRunAt: Date?
    // Extra fields the panel returns; needed to send a full update body
    // without silently resetting them (see APIClient.setScheduleActive).
    var onlyWhenOnline: Bool
    /// IANA time zone the cron fields are read in, e.g. "Europe/London".
    var timezone: String?
    var notifyOnFailure: Bool
    var lastRunFailed: Bool
    var lastFailure: String?

    /// "minute hour day-of-month month day-of-week"
    var cronExpression: String {
        [cronMinute, cronHour, cronDayOfMonth, cronMonth, cronDayOfWeek]
            .joined(separator: " ")
    }

    init(id: Int, name: String,
         cronMinute: String = "*", cronHour: String = "*",
         cronDayOfMonth: String = "*", cronMonth: String = "*",
         cronDayOfWeek: String = "*",
         isActive: Bool = false, isProcessing: Bool = false,
         lastRunAt: Date? = nil, nextRunAt: Date? = nil,
         onlyWhenOnline: Bool = false, timezone: String? = nil,
         notifyOnFailure: Bool = false, lastRunFailed: Bool = false,
         lastFailure: String? = nil) {
        self.id = id
        self.name = name
        self.cronMinute = cronMinute
        self.cronHour = cronHour
        self.cronDayOfMonth = cronDayOfMonth
        self.cronMonth = cronMonth
        self.cronDayOfWeek = cronDayOfWeek
        self.isActive = isActive
        self.isProcessing = isProcessing
        self.lastRunAt = lastRunAt
        self.nextRunAt = nextRunAt
        self.onlyWhenOnline = onlyWhenOnline
        self.timezone = timezone
        self.notifyOnFailure = notifyOnFailure
        self.lastRunFailed = lastRunFailed
        self.lastFailure = lastFailure
    }
}

// MARK: Startup variables

struct StartupVariable: Identifiable, Hashable {
    var name: String
    var description: String?
    /// Environment variable name; also the identity and the `key` used
    /// when updating the variable.
    var envVariable: String
    var defaultValue: String?
    var serverValue: String?
    var isEditable: Bool
    /// Laravel validation rules, e.g. "required|string|max:64".
    var rules: String

    var id: String { envVariable }

    init(name: String, description: String? = nil, envVariable: String,
         defaultValue: String? = nil, serverValue: String? = nil,
         isEditable: Bool = false, rules: String = "") {
        self.name = name
        self.description = description
        self.envVariable = envVariable
        self.defaultValue = defaultValue
        self.serverValue = serverValue
        self.isEditable = isEditable
        self.rules = rules
    }
}

// MARK: Allocations

struct Allocation: Identifiable, Hashable {
    var id: Int
    var ip: String
    var ipAlias: String?
    var port: Int
    var notes: String?
    /// Wire name is `is_default`.
    var isPrimary: Bool

    /// Host to show/connect to: alias if set, otherwise the IP.
    var host: String { ipAlias ?? ip }
    var address: String { "\(host):\(port)" }

    init(id: Int, ip: String, ipAlias: String? = nil, port: Int,
         notes: String? = nil, isPrimary: Bool = false) {
        self.id = id
        self.ip = ip
        self.ipAlias = ipAlias
        self.port = port
        self.notes = notes
        self.isPrimary = isPrimary
    }
}

// MARK: Power

enum PowerAction: String, CaseIterable, Hashable {
    case start
    case stop
    case restart
    case kill
}

// MARK: Errors

enum APIError: LocalizedError {
    /// HTTP 401 — missing, invalid or expired API key.
    case unauthorized
    /// HTTP 429. `retryAfter` is the `Retry-After` header in seconds.
    case rateLimited(retryAfter: Int?)
    /// Any other error response; `detail` is the panel's human-readable
    /// message from `errors[0].detail`.
    case server(code: String, detail: String)
    /// Transport failure (offline, DNS, TLS, timeout...).
    case network(Error)
    /// The response body did not match the expected shape.
    case decoding

    var errorDescription: String? {
        switch self {
        case .unauthorized:
            return "Your API key was not accepted. Check it and try again."
        case .rateLimited(let retryAfter):
            if let retryAfter {
                return "Too many requests. Try again in \(retryAfter) seconds."
            }
            return "Too many requests. Wait a moment and try again."
        case .server(_, let detail):
            return detail
        case .network(let error):
            return "Network error: \(error.localizedDescription)"
        case .decoding:
            return "The panel sent a response the app could not read."
        }
    }
}
