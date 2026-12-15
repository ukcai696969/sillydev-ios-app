import Foundation

// MARK: - Account extras models
//
// Wire shapes from the panel spec:
//   GET /account/activity               Fractal list of activity_log
//   GET /account/sessions               Fractal list of session
//   GET /account/notification-preferences  {data: [{tier, label,
//                                       description, opted_in, locked}]}
//                                       (read-only; changes need a browser)
//   GET /account/folders                {data: [{id, name, colour,
//                                       position}], meta: {assignments,
//                                       items, max}} (not Fractal)
// All decoding is tolerant (Flex* helpers); dates are read as strings and
// parsed here so an odd format cannot fail a whole screen.

/// Parses the panel's ISO-8601 timestamps (with or without fractional
/// seconds). Returns nil rather than throwing on anything else.
func parsePanelISODate(_ string: String?) -> Date? {
    guard let string, !string.isEmpty else { return nil }
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = fractional.date(from: string) { return date }
    let plain = ISO8601DateFormatter()
    plain.formatOptions = [.withInternetDateTime]
    return plain.date(from: string)
}

// MARK: Activity

struct AccountActivityEntry: Identifiable, Hashable {
    var id: String
    /// Event name, e.g. "server:power.start" or "user:database.create".
    var event: String
    var isAPI: Bool
    var ip: String?
    var entryDescription: String?
    /// Scalar details of the event (nested/list values are dropped).
    var properties: [String: String]
    var timestamp: Date?

    /// "server:power.start" -> "Server power start"
    var humanEvent: String {
        let words = event
            .replacingOccurrences(of: ":", with: " ")
            .replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
        guard let first = words.first else { return event }
        return first.uppercased() + words.dropFirst()
    }

    /// One-line detail: the description if present, else scalar properties.
    var detailText: String? {
        if let entryDescription, !entryDescription.isEmpty { return entryDescription }
        let pairs = properties
            .filter { !$0.value.isEmpty }
            .sorted { $0.key < $1.key }
            .map { "\($0.key.replacingOccurrences(of: "_", with: " ")): \($0.value)" }
        return pairs.isEmpty ? nil : pairs.joined(separator: " · ")
    }
}

// MARK: Sessions

struct AccountSession: Identifiable, Hashable {
    var id: Int
    var browser: String?
    var platform: String?
    var ipAddress: String?
    /// Always false when read with an API key.
    var isCurrent: Bool
    var createdAt: Date?
    var lastActiveAt: Date?

    var title: String {
        let parts = [browser, platform].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? "Unknown browser" : parts.joined(separator: " on ")
    }
}

// MARK: Notification preferences

struct AccountNotificationPreference: Identifiable, Hashable {
    /// e.g. "service".
    var tier: String
    var label: String
    var preferenceDescription: String?
    var optedIn: Bool
    /// True for emails that can never be turned off (security notices...).
    var locked: Bool

    var id: String { tier.isEmpty ? label : tier }
}

// MARK: Folders

struct AccountFolder: Identifiable, Hashable {
    var id: Int
    var name: String
    /// slate, red, orange, amber, green, teal, blue, violet or pink.
    var colour: String
    var position: Int
}

struct AccountFolders: Hashable {
    var folders: [AccountFolder]
    /// Server UUID -> folder id.
    var serverAssignments: [String: Int]
    /// Folder id -> how many things (all types) are in it.
    var itemCounts: [Int: Int]
    /// How many folders the account may have.
    var max: Int

    static let empty = AccountFolders(folders: [], serverAssignments: [:],
                                      itemCounts: [:], max: 0)
}

// MARK: - DTOs

struct AccountActivityDTO: Decodable {
    let id: String
    let event: String
    let isAPI: Bool
    let ip: String?
    let entryDescription: String?
    let properties: [String: String]
    let timestamp: String?

    enum CodingKeys: String, CodingKey {
        case id, event, ip, description, properties, timestamp
        case isAPI = "is_api"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexString(.id)
        event = c.flexString(.event)
        isAPI = c.flexBool(.isAPI)
        ip = c.flexStringOpt(.ip)
        entryDescription = c.flexStringOpt(.description)
        // `properties` is an object of varying shape (and may arrive as []
        // when empty). Keep scalar values only; FlexString yields nil for
        // nested objects/arrays instead of throwing.
        let raw = ((try? c.decodeIfPresent([String: FlexString].self, forKey: .properties)) ?? nil) ?? [:]
        properties = raw.compactMapValues { $0.value }
        timestamp = c.flexStringOpt(.timestamp)
    }

    var model: AccountActivityEntry {
        AccountActivityEntry(
            id: id.isEmpty ? "\(event)-\(timestamp ?? "")" : id,
            event: event,
            isAPI: isAPI,
            ip: ip,
            entryDescription: entryDescription,
            properties: properties,
            timestamp: parsePanelISODate(timestamp)
        )
    }
}

struct AccountSessionDTO: Decodable {
    let id: Int
    let browser: String?
    let platform: String?
    let ipAddress: String?
    let current: Bool
    let createdAt: String?
    let lastActiveAt: String?

    enum CodingKeys: String, CodingKey {
        case id, browser, platform, current
        case ipAddress = "ip_address"
        case createdAt = "created_at"
        case lastActiveAt = "last_active_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexInt(.id)
        browser = c.flexStringOpt(.browser)
        platform = c.flexStringOpt(.platform)
        ipAddress = c.flexStringOpt(.ipAddress)
        current = c.flexBool(.current)
        createdAt = c.flexStringOpt(.createdAt)
        lastActiveAt = c.flexStringOpt(.lastActiveAt)
    }

    var model: AccountSession {
        AccountSession(
            id: id,
            browser: browser,
            platform: platform,
            ipAddress: ipAddress,
            isCurrent: current,
            createdAt: parsePanelISODate(createdAt),
            lastActiveAt: parsePanelISODate(lastActiveAt)
        )
    }
}

/// GET /account/notification-preferences is `{data: [...]}` with plain
/// objects inside (no Fractal attributes envelope).
struct NotificationPreferencesResponse: Decodable {
    struct PreferenceDTO: Decodable {
        let tier: String
        let label: String
        let preferenceDescription: String?
        let optedIn: Bool
        let locked: Bool

        enum CodingKeys: String, CodingKey {
            case tier, label, description, locked
            case optedIn = "opted_in"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            tier = c.flexString(.tier)
            label = c.flexString(.label, default: tier)
            preferenceDescription = c.flexStringOpt(.description)
            optedIn = c.flexBool(.optedIn)
            locked = c.flexBool(.locked)
        }

        var model: AccountNotificationPreference {
            AccountNotificationPreference(
                tier: tier, label: label,
                preferenceDescription: preferenceDescription,
                optedIn: optedIn, locked: locked
            )
        }
    }

    let data: [PreferenceDTO]

    enum CodingKeys: String, CodingKey { case data }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        data = ((try? c.decodeIfPresent([PreferenceDTO].self, forKey: .data)) ?? nil) ?? []
    }
}

/// GET/POST /account/folders and PUT /account/folders/assign all answer
/// `{data: [...], meta: {assignments, items, max}}`. The `items` maps may
/// arrive as `[]` when a type has nothing filed (PHP empty-array quirk,
/// visible in the spec example), so each map is decoded try?-or-empty.
struct AccountFoldersResponse: Decodable {
    struct FolderDTO: Decodable {
        let id: Int
        let name: String
        let colour: String
        let position: Int

        enum CodingKeys: String, CodingKey {
            case id, name, colour, position
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = c.flexInt(.id)
            name = c.flexString(.name)
            colour = c.flexString(.colour, default: "slate")
            position = c.flexInt(.position)
        }

        var model: AccountFolder {
            AccountFolder(id: id, name: name, colour: colour, position: position)
        }
    }

    struct MetaDTO: Decodable {
        let assignments: [String: Int]
        let itemCounts: [Int: Int]
        let max: Int

        enum CodingKeys: String, CodingKey {
            case assignments, items, max
        }

        enum ItemsKeys: String, CodingKey {
            case servers, databases, websites, monitoring
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            assignments = Self.intMap(c, .assignments)
            max = c.flexInt(.max)
            var counts: [Int: Int] = [:]
            if let items = try? c.nestedContainer(keyedBy: ItemsKeys.self, forKey: .items) {
                for key in [ItemsKeys.servers, .databases, .websites, .monitoring] {
                    for folderId in Self.intMap(items, key).values {
                        counts[folderId, default: 0] += 1
                    }
                }
            }
            itemCounts = counts
        }

        /// Decodes a `{key: folderId}` map, tolerating `[]`, string ids
        /// and missing keys.
        private static func intMap<Key: CodingKey>(
            _ container: KeyedDecodingContainer<Key>, _ key: Key
        ) -> [String: Int] {
            let raw = ((try? container.decodeIfPresent([String: FlexInt].self, forKey: key)) ?? nil) ?? [:]
            return raw.compactMapValues { $0.value }
        }
    }

    let folders: [FolderDTO]
    let meta: MetaDTO?

    enum CodingKeys: String, CodingKey {
        case data, meta
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        folders = ((try? c.decodeIfPresent([FolderDTO].self, forKey: .data)) ?? nil) ?? []
        meta = (try? c.decodeIfPresent(MetaDTO.self, forKey: .meta)) ?? nil
    }

    var model: AccountFolders {
        AccountFolders(
            folders: folders.map { $0.model }.sorted { $0.position < $1.position },
            serverAssignments: meta?.assignments ?? [:],
            itemCounts: meta?.itemCounts ?? [:],
            max: meta?.max ?? 0
        )
    }
}

/// POST /account/folders body.
struct CreateAccountFolderRequest: Encodable {
    let name: String
    let colour: String
}

/// PUT /account/folders/assign body. `folder` is required and may be null
/// (take things out of every folder), so it is always encoded explicitly
/// instead of relying on the synthesized optional omission.
struct AssignFolderRequest: Encodable {
    let folder: Int?
    let servers: [String]

    enum CodingKeys: String, CodingKey {
        case folder, servers
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let folder {
            try container.encode(folder, forKey: .folder)
        } else {
            try container.encodeNil(forKey: .folder)
        }
        try container.encode(servers, forKey: .servers)
    }
}
