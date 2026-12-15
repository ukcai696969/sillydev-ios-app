import Foundation

// MARK: - Database models
//
// Mapped from the Silly Development client API
// (https://sillydev.co.uk/docs/panel/openapi.json), Databases tag.
//
// Shapes (verified against the spec):
// - `GET /databases` is NOT a Fractal list. It is a Fractal item
//   `{object: "user_database_list", attributes: {limit, owned, can_create,
//   quota_bytes, free_limits, plans, paid_limits, orders, versions,
//   databases: [{object: "user_database", attributes: {...}}, ...]}}`.
// - Create / delete / rotate-password / readonly / restore answer with a
//   single `{object: "user_database", attributes: {...}}` item, including
//   the plain-text password. Passwords are only ever shown/copied at the
//   user's request and are never logged.
// - `GET /databases/{id}/backups` is `{object:
//   "user_database_backup_list", attributes: {enabled, plan, manual_left_today,
//   failures, backing_up, last_manual_error, backups: [...], database}}`
//   where each backup is a plain object (id/kind/created_at/size_bytes/
//   keep_until/pinned), not a Fractal item.
// - Backup download streams a gzipped SQL dump (`application/gzip`) and
//   needs the Authorization header, so there is no shareable URL: the app
//   downloads the bytes and offers them through the share sheet.
// - Engines are "mariadb", "postgres" and "valkey" (Redis-compatible).
//   A Valkey store has no database name to pick; its `valkey` object
//   carries tls_port / eviction_policy / memory figures.
// - Money on database plans is pence, like the rest of billing.

/// A version a database can be created or moved to (`versions`).
struct DatabaseVersionInfo: Identifiable, Hashable {
    var id: Int
    /// "mariadb", "postgres" or "valkey".
    var engine: String
    /// e.g. "MariaDB 11.4".
    var name: String
    var serverVersion: String
    /// "recommended", "older" or nil.
    var label: String?
    /// "active", "legacy" or "retired". Only active takes new databases.
    var status: String
    var host: String
    var port: Int

    var isActive: Bool { status == "active" }
    var engineDisplayName: String { databaseEngineDisplayName(engine) }

    init(id: Int, engine: String = "", name: String = "",
         serverVersion: String = "", label: String? = nil,
         status: String = "", host: String = "", port: Int = 0) {
        self.id = id
        self.engine = engine
        self.name = name
        self.serverVersion = serverVersion
        self.label = label
        self.status = status
        self.host = host
        self.port = port
    }
}

/// A paid database plan (`plans` in `GET /databases` and
/// `database_plans` in `GET /billing`). Plans differ only in disk.
struct DatabasePlan: Identifiable, Hashable {
    var key: String
    var name: String
    /// Monthly price in pence.
    var pricePence: Int
    var quotaMB: Int
    var quotaBytes: Int64
    /// Human size from the API, e.g. "1 GB".
    var size: String
    /// A year's price in pence; nil while yearly billing is off.
    var yearlyPricePence: Int?
    var yearlyByCard: Bool

    var id: String { key }

    func pricePence(yearly: Bool) -> Int {
        guard yearly else { return pricePence }
        if let yearlyPricePence { return yearlyPricePence }
        return Int((Double(pricePence) * 12.0 * 0.9).rounded())
    }

    init(key: String, name: String, pricePence: Int, quotaMB: Int = 0,
         quotaBytes: Int64 = 0, size: String = "",
         yearlyPricePence: Int? = nil, yearlyByCard: Bool = false) {
        self.key = key
        self.name = name
        self.pricePence = pricePence
        self.quotaMB = quotaMB
        self.quotaBytes = quotaBytes
        self.size = size
        self.yearlyPricePence = yearlyPricePence
        self.yearlyByCard = yearlyByCard
    }
}

/// What a database's user may do. 0 queries/updates per hour = no limit.
struct DatabaseLimitsInfo: Hashable {
    var maxConnections: Int
    var maxQueriesPerHour: Int
    var maxUpdatesPerHour: Int
    var maxStatementSeconds: Int

    init(maxConnections: Int = 0, maxQueriesPerHour: Int = 0,
         maxUpdatesPerHour: Int = 0, maxStatementSeconds: Int = 0) {
        self.maxConnections = maxConnections
        self.maxQueriesPerHour = maxQueriesPerHour
        self.maxUpdatesPerHour = maxUpdatesPerHour
        self.maxStatementSeconds = maxStatementSeconds
    }
}

/// The paid plan a database is on (`subscription`, null when free).
/// Also the shape inside `database_subscriptions` in `GET /billing`.
struct DatabaseSubscriptionInfo: Hashable {
    var status: String
    var planKey: String
    var planName: String
    /// Monthly price in pence.
    var planPricePence: Int?
    var planSize: String?
    /// "month" or "year".
    var interval: String
    var scheduledInterval: String?
    /// What one period on `interval` costs, in pence.
    var periodPricePence: Int?
    var intervalSwitchAvailable: Bool
    var intervalSwitchReason: String?
    /// Plan key it moves to at period end ("free" for back to free), if any.
    var scheduledPlan: String?
    var currentPeriodEnd: Date?
    var paymentIssue: BillingPaymentIssue?

    var isYearly: Bool { interval == "year" }

    init(status: String = "", planKey: String = "", planName: String = "",
         planPricePence: Int? = nil, planSize: String? = nil,
         interval: String = "month", scheduledInterval: String? = nil,
         periodPricePence: Int? = nil, intervalSwitchAvailable: Bool = false,
         intervalSwitchReason: String? = nil, scheduledPlan: String? = nil,
         currentPeriodEnd: Date? = nil,
         paymentIssue: BillingPaymentIssue? = nil) {
        self.status = status
        self.planKey = planKey
        self.planName = planName
        self.planPricePence = planPricePence
        self.planSize = planSize
        self.interval = interval
        self.scheduledInterval = scheduledInterval
        self.periodPricePence = periodPricePence
        self.intervalSwitchAvailable = intervalSwitchAvailable
        self.intervalSwitchReason = intervalSwitchReason
        self.scheduledPlan = scheduledPlan
        self.currentPeriodEnd = currentPeriodEnd
        self.paymentIssue = paymentIssue
    }
}

/// The opt-in read-only login (`readonly`, null until one is added).
/// Username/password are null for someone without `connection.view`.
struct ReadonlyLogin: Hashable {
    var username: String?
    var password: String?
    var createdAt: Date?

    init(username: String? = nil, password: String? = nil, createdAt: Date? = nil) {
        self.username = username
        self.password = password
        self.createdAt = createdAt
    }
}

/// Extra figures for a Valkey (Redis) store (`valkey`, null for SQL).
struct ValkeyInfo: Hashable {
    var tlsPort: Int?
    var evictionPolicy: String?
    var memoryBytes: Int64
    var usedMemoryBytes: Int64
    var keys: Int?
    var clients: Int?
    var online: Bool?
    var idleDeletionAt: Date?

    init(tlsPort: Int? = nil, evictionPolicy: String? = nil,
         memoryBytes: Int64 = 0, usedMemoryBytes: Int64 = 0,
         keys: Int? = nil, clients: Int? = nil, online: Bool? = nil,
         idleDeletionAt: Date? = nil) {
        self.tlsPort = tlsPort
        self.evictionPolicy = evictionPolicy
        self.memoryBytes = memoryBytes
        self.usedMemoryBytes = usedMemoryBytes
        self.keys = keys
        self.clients = clients
        self.online = online
        self.idleDeletionAt = idleDeletionAt
    }
}

/// One of the account's databases, with its connection details.
struct UserDatabase: Identifiable, Hashable {
    var id: Int
    /// The name the owner gave it.
    var label: String
    /// "mariadb", "postgres" or "valkey".
    var engine: String
    /// The database name to connect to (empty for Valkey stores).
    var name: String
    var username: String
    /// Current password, plain text from the API. Never log this.
    var password: String
    var host: String
    var port: Int
    var version: DatabaseVersionInfo?
    /// "ready", "moving", "restoring" or "deleting".
    var status: String
    var sizeBytes: Int64?
    var quotaBytes: Int64
    var limits: DatabaseLimitsInfo
    var subscription: DatabaseSubscriptionInfo?
    var suspended: Bool
    /// "admin", "abuse", "unpaid", "over_quota" or "plan_ended".
    var suspensionReason: String?
    var suspensionMessage: String?
    var deletionDueAt: Date?
    var createdAt: Date?
    var readonly: ReadonlyLogin?
    var valkey: ValkeyInfo?
    var canUndoRestore: Bool
    var lastRestoreError: String?
    var lastDeleteError: String?
    var lastMoveError: String?

    var isPaid: Bool { subscription != nil }
    var isValkey: Bool { engine == "valkey" }
    var engineDisplayName: String { databaseEngineDisplayName(engine) }
    var versionDisplayName: String { version?.name ?? engineDisplayName }

    /// Fraction of quota used, when both figures are known.
    var quotaFraction: Double? {
        guard let sizeBytes, quotaBytes > 0 else { return nil }
        return Double(sizeBytes) / Double(quotaBytes)
    }

    /// A connection string with credentials percent-encoded, for copying
    /// into an app's config. Only built when the user asks to copy it.
    var connectionString: String {
        let user = percentEncodeCredential(username)
        let pass = percentEncodeCredential(password)
        switch engine {
        case "postgres":
            return "postgresql://\(user):\(pass)@\(host):\(port)/\(percentEncodeCredential(name))"
        case "valkey":
            return "redis://\(user):\(pass)@\(host):\(port)"
        default:
            return "mysql://\(user):\(pass)@\(host):\(port)/\(percentEncodeCredential(name))"
        }
    }

    init(id: Int, label: String = "", engine: String = "", name: String = "",
         username: String = "", password: String = "", host: String = "",
         port: Int = 0, version: DatabaseVersionInfo? = nil,
         status: String = "", sizeBytes: Int64? = nil, quotaBytes: Int64 = 0,
         limits: DatabaseLimitsInfo = DatabaseLimitsInfo(),
         subscription: DatabaseSubscriptionInfo? = nil,
         suspended: Bool = false, suspensionReason: String? = nil,
         suspensionMessage: String? = nil, deletionDueAt: Date? = nil,
         createdAt: Date? = nil, readonly: ReadonlyLogin? = nil,
         valkey: ValkeyInfo? = nil, canUndoRestore: Bool = false,
         lastRestoreError: String? = nil, lastDeleteError: String? = nil,
         lastMoveError: String? = nil) {
        self.id = id
        self.label = label
        self.engine = engine
        self.name = name
        self.username = username
        self.password = password
        self.host = host
        self.port = port
        self.version = version
        self.status = status
        self.sizeBytes = sizeBytes
        self.quotaBytes = quotaBytes
        self.limits = limits
        self.subscription = subscription
        self.suspended = suspended
        self.suspensionReason = suspensionReason
        self.suspensionMessage = suspensionMessage
        self.deletionDueAt = deletionDueAt
        self.createdAt = createdAt
        self.readonly = readonly
        self.valkey = valkey
        self.canUndoRestore = canUndoRestore
        self.lastRestoreError = lastRestoreError
        self.lastDeleteError = lastDeleteError
        self.lastMoveError = lastMoveError
    }
}

/// A paid database order that has not finished yet (`orders`).
struct DatabaseOrder: Identifiable, Hashable {
    var uuid: String
    /// "awaiting_payment", "provisioning" or "pending_deployment".
    var status: String
    var plan: String
    var databaseId: Int?
    var label: String
    var newDatabase: Bool
    var createdAt: Date?

    var id: String { uuid }

    init(uuid: String, status: String = "", plan: String = "",
         databaseId: Int? = nil, label: String = "",
         newDatabase: Bool = false, createdAt: Date? = nil) {
        self.uuid = uuid
        self.status = status
        self.plan = plan
        self.databaseId = databaseId
        self.label = label
        self.newDatabase = newDatabase
        self.createdAt = createdAt
    }
}

/// Everything `GET /databases` returns in one response.
struct DatabaseOverview: Hashable {
    /// How many free databases the account may have (paid ones don't count).
    var limit: Int
    /// How many free databases it has.
    var owned: Int
    var canCreate: Bool
    /// A free database's disk quota in bytes.
    var quotaBytes: Int64
    var versions: [DatabaseVersionInfo]
    var databases: [UserDatabase]
    /// Paid plans on sale; empty when billing is off.
    var plans: [DatabasePlan]
    var orders: [DatabaseOrder]

    /// Versions that take new databases.
    var activeVersions: [DatabaseVersionInfo] { versions.filter { $0.isActive } }

    init(limit: Int = 0, owned: Int = 0, canCreate: Bool = false,
         quotaBytes: Int64 = 0, versions: [DatabaseVersionInfo] = [],
         databases: [UserDatabase] = [], plans: [DatabasePlan] = [],
         orders: [DatabaseOrder] = []) {
        self.limit = limit
        self.owned = owned
        self.canCreate = canCreate
        self.quotaBytes = quotaBytes
        self.versions = versions
        self.databases = databases
        self.plans = plans
        self.orders = orders
    }
}

// MARK: Database backups

/// One database backup. `id` is like "20261205T024100Z-3fa2c1".
struct DatabaseBackupEntry: Identifiable, Hashable {
    var id: String
    /// "daily", "manual", "pre_restore" or "final".
    var kind: String
    var createdAt: Date?
    /// Stored (compressed) size.
    var sizeBytes: Int64
    var keepUntil: Date?
    var pinned: Bool
    /// Version it was made on, e.g. "PostgreSQL 17".
    var version: String?

    var kindDisplayName: String {
        switch kind {
        case "daily": return "Daily"
        case "manual": return "Manual"
        case "pre_restore": return "Before restore"
        case "final": return "Final"
        default: return kind.isEmpty ? "Backup" : kind.capitalized
        }
    }

    init(id: String, kind: String = "", createdAt: Date? = nil,
         sizeBytes: Int64 = 0, keepUntil: Date? = nil, pinned: Bool = false,
         version: String? = nil) {
        self.id = id
        self.kind = kind
        self.createdAt = createdAt
        self.sizeBytes = sizeBytes
        self.keepUntil = keepUntil
        self.pinned = pinned
        self.version = version
    }
}

/// `GET /databases/{id}/backups`: the backups plus what the plan gives.
struct DatabaseBackupsInfo: Hashable {
    /// Whether daily backups are switched on.
    var enabled: Bool
    var retentionDays: Int
    var manualPerDay: Int
    /// How many backups can be pinned; 0 on the free plan.
    var pins: Int
    var manualLeftToday: Int
    /// Daily backups that failed in a row.
    var failures: Int
    /// A "back up now" backup is being taken.
    var backingUp: Bool
    var lastManualError: String?
    var backups: [DatabaseBackupEntry]

    init(enabled: Bool = false, retentionDays: Int = 0, manualPerDay: Int = 0,
         pins: Int = 0, manualLeftToday: Int = 0, failures: Int = 0,
         backingUp: Bool = false, lastManualError: String? = nil,
         backups: [DatabaseBackupEntry] = []) {
        self.enabled = enabled
        self.retentionDays = retentionDays
        self.manualPerDay = manualPerDay
        self.pins = pins
        self.manualLeftToday = manualLeftToday
        self.failures = failures
        self.backingUp = backingUp
        self.lastManualError = lastManualError
        self.backups = backups
    }
}

// MARK: Helpers

func databaseEngineDisplayName(_ engine: String) -> String {
    switch engine.lowercased() {
    case "mariadb": return "MariaDB"
    case "postgres", "postgresql": return "PostgreSQL"
    case "valkey": return "Redis (Valkey)"
    default: return engine.isEmpty ? "Database" : engine.capitalized
    }
}

private func percentEncodeCredential(_ value: String) -> String {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
}
