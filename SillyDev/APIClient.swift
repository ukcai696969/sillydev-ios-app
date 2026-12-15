import Foundation

// MARK: - APIClient
//
// Client for the Silly Development panel client API.
// Base: https://sillydev.co.uk/panel/api/client
// Spec: https://sillydev.co.uk/docs/panel/openapi.json (source of truth)
//
// Auth is `Authorization: Bearer <api key>` on every request. The key is
// only ever held in memory here (persistence is KeychainStore's job) and is
// never logged.
//
// Response shapes are Fractal: item `{object, attributes}`, list
// `{object: "list", data: [...], meta: {...}}`, errors
// `{errors: [{code, status, detail, meta}]}`. A few endpoints deviate and
// are noted where they are implemented (websocket credentials, console
// log, bulk resources, raw file contents/write).

final class APIClient: @unchecked Sendable {
    static let shared = APIClient()

    private let baseURLString = "https://sillydev.co.uk/panel/api/client"
    private let session: URLSession
    private let lock = NSLock()
    private var storedKey: String?

    /// Current API key, if one has been set. Setting it directly is the
    /// same as calling `setKey(_:)`.
    var apiKey: String? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storedKey
        }
        set { setKey(newValue) }
    }

    init(session: URLSession = .shared) {
        self.session = session
    }

    func setKey(_ key: String?) {
        let trimmed = key?.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        storedKey = (trimmed?.isEmpty == true) ? nil : trimmed
        lock.unlock()
    }

    // MARK: Account / validation

    /// Validates the currently set key by fetching the account it belongs
    /// to (`GET /account`). Throws `APIError.unauthorized` for a bad key.
    @discardableResult
    func validateKey() async throws -> Account {
        try await account()
    }

    /// Validates a candidate key without permanently adopting it: the
    /// previously set key (if any) is restored if validation fails, and
    /// the candidate is left set if it succeeds.
    @discardableResult
    func validateKey(_ candidate: String) async throws -> Account {
        let previous = apiKey
        setKey(candidate)
        do {
            return try await account()
        } catch {
            setKey(previous)
            throw error
        }
    }

    /// `GET /account`
    func account() async throws -> Account {
        let item: FractalItem<AccountDTO> = try await get("account")
        return item.attributes.model
    }

    // MARK: Servers

    /// `GET /?page=&per_page=100&include=egg` — the server list lives at
    /// the API root. `include=egg` adds egg name/uuid; allocations and
    /// variables are always included.
    func servers(page: Int = 1) async throws -> [Server] {
        let list: FractalList<ServerDTO> = try await get(
            "",
            query: [
                URLQueryItem(name: "page", value: String(page)),
                URLQueryItem(name: "per_page", value: "100"),
                URLQueryItem(name: "include", value: "egg"),
            ]
        )
        return list.data.map { $0.attributes.model }
    }

    /// `GET /servers/{server}?include=egg`
    /// `id` may be the 8-character identifier or the full UUID.
    func server(id: String) async throws -> Server {
        let item: FractalItem<ServerDTO> = try await get(
            "servers/\(escapeSegment(id))",
            query: [URLQueryItem(name: "include", value: "egg")]
        )
        return item.attributes.model
    }

    /// `GET /servers/{server}/resources` (cached up to ~20s by the panel).
    func resources(serverId: String) async throws -> ServerResources {
        let item: FractalItem<ResourcesDTO> = try await get(
            "servers/\(escapeSegment(serverId))/resources"
        )
        return item.attributes.model
    }

    /// Live resources for every server on the account, keyed by server
    /// **UUID** (not the 8-character identifier — that is how
    /// `GET /resources?servers=<uuid,...>` answers). Servers the panel
    /// cannot read right now (suspended, installing, node down...) are
    /// silently omitted by the API, so a missing key is normal.
    func allResources() async throws -> [String: ServerResources] {
        let uuids = try await servers().map { $0.uuid }
        return try await allResources(uuids: uuids)
    }

    /// `GET /resources?servers=<comma-separated full UUIDs>` (max 100).
    func allResources(uuids: [String]) async throws -> [String: ServerResources] {
        let wanted = Array(uuids.prefix(100))
        guard !wanted.isEmpty else { return [:] }
        let response: BulkResourcesResponse = try await get(
            "resources",
            query: [URLQueryItem(name: "servers", value: wanted.joined(separator: ","))]
        )
        return response.data.mapValues { $0.attributes.model }
    }

    // MARK: Power & console

    /// `POST /servers/{server}/power` body `{"signal": "start"|...}`.
    /// 204 means accepted, not finished.
    func power(serverId: String, action: PowerAction) async throws {
        try await send(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/power",
            jsonBody: ["signal": action.rawValue]
        )
    }

    /// `POST /servers/{server}/command` body `{"command": "..."}`.
    /// Fails with 502 (surfaced as `.server`) if the server is not running.
    func command(serverId: String, command: String) async throws {
        try await send(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/command",
            jsonBody: ["command": command]
        )
    }

    /// `GET /servers/{server}/logs?lines=100` →
    /// `{object: "console_log", attributes: {lines: [...]}}`, oldest first.
    func logs(serverId: String, lines: Int = 100) async throws -> [String] {
        let item: FractalItem<ConsoleLogDTO> = try await get(
            "servers/\(escapeSegment(serverId))/logs",
            query: [URLQueryItem(name: "lines", value: String(min(max(lines, 1), 100)))]
        )
        return item.attributes.lines
    }

    /// `GET /servers/{server}/websocket` →
    /// `{data: {token, socket, sessions}}` (not Fractal attributes).
    /// The token lasts ~10 minutes. When opening the socket, non-browser
    /// clients must send `Origin: https://sillydev.co.uk`, then an
    /// `{"event": "auth", "args": ["<token>"]}` frame. This endpoint is
    /// limited to 5 requests/minute per server.
    func websocketCredentials(serverId: String) async throws -> (url: String, token: String) {
        let response: WebsocketCredentialsResponse = try await get(
            "servers/\(escapeSegment(serverId))/websocket"
        )
        return (url: response.data.socket, token: response.data.token)
    }

    // MARK: Files

    /// `GET /servers/{server}/files/list?directory=<dir>` (not paginated).
    func files(serverId: String, directory: String) async throws -> [FileObject] {
        let list: FractalList<FileObjectDTO> = try await get(
            "servers/\(escapeSegment(serverId))/files/list",
            query: [URLQueryItem(name: "directory", value: directory)]
        )
        return list.data.map { $0.attributes.model }
    }

    /// `GET /servers/{server}/files/contents?file=<path>` — raw
    /// `text/plain` body, not JSON. Files over 4 MiB are refused (400).
    func fileContents(serverId: String, file: String) async throws -> String {
        let data = try await perform(
            method: "GET",
            path: "servers/\(escapeSegment(serverId))/files/contents",
            query: [URLQueryItem(name: "file", value: file)]
        )
        return String(decoding: data, as: UTF8.self)
    }

    /// `POST /servers/{server}/files/write?file=<path>` — the body is the
    /// file's raw contents sent as `text/plain`, not JSON. Creates the
    /// file (and missing parent folders) or replaces it.
    func writeFile(serverId: String, file: String, contents: String) async throws {
        _ = try await perform(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/files/write",
            query: [URLQueryItem(name: "file", value: file)],
            body: Data(contents.utf8),
            contentType: "text/plain; charset=utf-8"
        )
    }

    /// `PUT /servers/{server}/files/rename`
    /// body `{"root": <dir>, "files": [{"from": ..., "to": ...}]}`.
    /// `from`/`to` are relative to `root`.
    func renameFile(serverId: String, root: String, from: String, to: String) async throws {
        try await send(
            method: "PUT",
            path: "servers/\(escapeSegment(serverId))/files/rename",
            jsonBody: RenameRequest(root: root, files: [.init(from: from, to: to)])
        )
    }

    /// `POST /servers/{server}/files/delete`
    /// body `{"root": <dir>, "files": [<name>, ...]}`. Recursive and
    /// irreversible.
    func deleteFiles(serverId: String, root: String, files: [String]) async throws {
        try await send(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/files/delete",
            jsonBody: DeleteFilesRequest(root: root, files: files)
        )
    }

    /// `POST /servers/{server}/files/create-folder`
    /// body `{"root": <dir>, "name": <name>}`. Existing folder is not an
    /// error; `name` may contain slashes.
    func createFolder(serverId: String, root: String, name: String) async throws {
        try await send(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/files/create-folder",
            jsonBody: CreateFolderRequest(root: root, name: name)
        )
    }

    // MARK: Backups

    /// `GET /servers/{server}/backups?per_page=50` (50 is the max page).
    func backups(serverId: String) async throws -> [Backup] {
        let list: FractalList<BackupDTO> = try await get(
            "servers/\(escapeSegment(serverId))/backups",
            query: [URLQueryItem(name: "per_page", value: "50")]
        )
        return list.data.map { $0.attributes.model }
    }

    /// `POST /servers/{server}/backups` body `{"name": ...}` (name
    /// optional). Returns as soon as the backup has started.
    func createBackup(serverId: String, name: String?) async throws {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        try await send(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/backups",
            jsonBody: CreateBackupRequest(name: (trimmed?.isEmpty == true) ? nil : trimmed)
        )
    }

    /// `POST /servers/{server}/backups/{backup}/restore`.
    /// The spec requires a body: `{"truncate": <bool>}`. The contract for
    /// this method has no truncate parameter, so it sends `false` — files
    /// not in the backup are left in place, files in it are overwritten
    /// (the non-destructive option). Use the overload below to choose.
    func restoreBackup(serverId: String, backupUuid: String) async throws {
        try await restoreBackup(serverId: serverId, backupUuid: backupUuid, truncate: false)
    }

    /// Restore with an explicit truncate choice. `truncate: true` deletes
    /// all server files first so the result matches the backup exactly.
    /// The server is stopped and other endpoints answer 409 while the
    /// restore runs.
    func restoreBackup(serverId: String, backupUuid: String, truncate: Bool) async throws {
        try await send(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/backups/\(escapeSegment(backupUuid))/restore",
            jsonBody: RestoreBackupRequest(truncate: truncate)
        )
    }

    /// `DELETE /servers/{server}/backups/{backup}`. A locked, successful
    /// backup cannot be deleted until unlocked (400).
    func deleteBackup(serverId: String, backupUuid: String) async throws {
        try await send(
            method: "DELETE",
            path: "servers/\(escapeSegment(serverId))/backups/\(escapeSegment(backupUuid))"
        )
    }

    // MARK: Schedules

    /// `GET /servers/{server}/schedules?per_page=100`.
    func schedules(serverId: String) async throws -> [Schedule] {
        let list: FractalList<ScheduleDTO> = try await get(
            "servers/\(escapeSegment(serverId))/schedules",
            query: [URLQueryItem(name: "per_page", value: "100")]
        )
        return list.data.map { $0.attributes.model }
    }

    /// `POST /servers/{server}/schedules/{schedule}/execute` (202, no body).
    /// Runs now regardless of active/only-when-online.
    func executeSchedule(serverId: String, scheduleId: Int) async throws {
        try await send(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/schedules/\(scheduleId)/execute"
        )
    }

    /// Turns a schedule on/off. There is no partial update: the spec's
    /// update is `POST /servers/{server}/schedules/{schedule}` with the
    /// full ScheduleRequest body, and omitting `is_active` or
    /// `only_when_online` resets them to false. So this first fetches the
    /// schedule (`GET .../schedules/{schedule}`) and re-sends every field
    /// with only `is_active` changed.
    func setScheduleActive(serverId: String, scheduleId: Int, active: Bool) async throws {
        let item: FractalItem<ScheduleDTO> = try await get(
            "servers/\(escapeSegment(serverId))/schedules/\(scheduleId)"
        )
        let current = item.attributes.model
        let body = ScheduleRequest(
            name: current.name,
            minute: current.cronMinute,
            hour: current.cronHour,
            dayOfMonth: current.cronDayOfMonth,
            month: current.cronMonth,
            dayOfWeek: current.cronDayOfWeek,
            isActive: active,
            onlyWhenOnline: current.onlyWhenOnline,
            timezone: current.timezone,
            notifyOnFailure: current.notifyOnFailure
        )
        try await send(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/schedules/\(scheduleId)",
            jsonBody: body
        )
    }

    // MARK: Startup

    /// `GET /servers/{server}/startup` — a Fractal list of variables plus
    /// `meta.startup_command` (the command with values filled in).
    func startup(serverId: String) async throws -> (command: String, variables: [StartupVariable]) {
        let response: StartupResponse = try await get(
            "servers/\(escapeSegment(serverId))/startup"
        )
        return (
            command: response.meta?.startupCommand ?? "",
            variables: response.data.map { $0.attributes.model }
        )
    }

    /// `PUT /servers/{server}/startup/variable`
    /// body `{"key": <env_variable>, "value": <new value>}`.
    /// Takes effect on next server start.
    func updateStartupVariable(serverId: String, key: String, value: String) async throws {
        try await send(
            method: "PUT",
            path: "servers/\(escapeSegment(serverId))/startup/variable",
            jsonBody: UpdateVariableRequest(key: key, value: value)
        )
    }

    // MARK: Allocations

    /// `GET /servers/{server}/network/allocations?per_page=100`.
    func allocations(serverId: String) async throws -> [Allocation] {
        let list: FractalList<AllocationDTO> = try await get(
            "servers/\(escapeSegment(serverId))/network/allocations",
            query: [URLQueryItem(name: "per_page", value: "100")]
        )
        return list.data.map { $0.attributes.model }
    }

    // MARK: - Request plumbing

    /// Percent-escapes a single path segment (server id, backup uuid...).
    func escapeSegment(_ segment: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }

    private func makeRequest(method: String, path: String,
                             query: [URLQueryItem], body: Data?,
                             contentType: String?) throws -> URLRequest {
        // The server list lives at the API root, so an empty path still
        // needs the trailing slash (".../api/client/?page=1").
        let urlString = baseURLString + "/" + path
        guard var components = URLComponents(string: urlString) else {
            throw APIError.decoding
        }
        if !query.isEmpty {
            // Encode strictly by hand: URLComponents.queryItems leaves "+"
            // unescaped, which the server would read as a space in file
            // paths and directory names.
            components.percentEncodedQuery = query
                .map { "\(escapeSegment($0.name))=\(escapeSegment($0.value ?? ""))" }
                .joined(separator: "&")
        }
        guard let url = components.url else {
            throw APIError.decoding
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let key = apiKey {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = body
            if let contentType {
                request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            }
        }
        return request
    }

    /// Performs a request and returns the raw body on any 2xx.
    /// Maps 401 → `.unauthorized`, 429 → `.rateLimited` (Retry-After
    /// header), other failures → `.server` using the Fractal error body,
    /// transport failures → `.network`. Cancellation is rethrown as-is.
    @discardableResult
    func perform(method: String, path: String,
                         query: [URLQueryItem] = [], body: Data? = nil,
                         contentType: String? = nil) async throws -> Data {
        let request = try makeRequest(method: method, path: path, query: query,
                                      body: body, contentType: contentType)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw APIError.network(error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw APIError.decoding
        }
        if (200..<300).contains(http.statusCode) {
            return data
        }
        if http.statusCode == 401 {
            throw APIError.unauthorized
        }
        if http.statusCode == 429 {
            let header = http.value(forHTTPHeaderField: "Retry-After")
            throw APIError.rateLimited(retryAfter: header.flatMap { Int($0) })
        }
        if let errorBody = try? JSONDecoder().decode(ErrorResponse.self, from: data),
           let first = errorBody.errors.first {
            throw APIError.server(code: first.code, detail: first.detail)
        }
        throw APIError.server(
            code: "HTTP \(http.statusCode)",
            detail: "The panel returned an error (\(http.statusCode))."
        )
    }

    func get<T: Decodable>(_ path: String,
                                   query: [URLQueryItem] = []) async throws -> T {
        let data = try await perform(method: "GET", path: path, query: query)
        return try decode(data)
    }

    /// Sends a request whose response body (if any) is ignored.
    func send(method: String, path: String) async throws {
        _ = try await perform(method: method, path: path)
    }

    func send<Body: Encodable>(method: String, path: String,
                                       jsonBody: Body) async throws {
        let data: Data
        do {
            data = try JSONEncoder().encode(jsonBody)
        } catch {
            throw APIError.decoding
        }
        _ = try await perform(method: method, path: path, body: data,
                              contentType: "application/json")
    }

    func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try Self.decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decoding
        }
    }

    /// Dates arrive as ISO-8601 with offset, e.g. "2026-10-10T12:00:00+00:00"
    /// (fractional seconds tolerated too).
    static let decoder: JSONDecoder = {
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            if let date = fractional.date(from: string) ?? plain.date(from: string) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unrecognised date format: \(string)"
            )
        }
        return decoder
    }()
}

// MARK: - Wire DTOs (private)

struct FractalItem<Attributes: Decodable>: Decodable {
    let attributes: Attributes
}

struct FractalList<Attributes: Decodable>: Decodable {
    let data: [FractalItem<Attributes>]
    // `meta.pagination` is intentionally not decoded: the spec's examples
    // show `links` as both [] and an object, and nothing here needs it.
}

private struct ErrorResponse: Decodable {
    struct Entry: Decodable {
        let code: String
        let detail: String
    }
    let errors: [Entry]
}

private struct AccountDTO: Decodable {
    let id: Int
    let admin: Bool
    let username: String
    let email: String
    let firstName: String
    let lastName: String
    let language: String

    enum CodingKeys: String, CodingKey {
        case id, admin, username, email, language
        case firstName = "first_name"
        case lastName = "last_name"
    }

    // Tolerant decoding: the live panel may return nulls / omit fields /
    // send id as a string, none of which should block sign-in.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let intID = try? c.decode(Int.self, forKey: .id) {
            id = intID
        } else if let stringID = try? c.decode(String.self, forKey: .id) {
            id = Int(stringID) ?? 0
        } else {
            id = 0
        }
        if let boolAdmin = try? c.decode(Bool.self, forKey: .admin) {
            admin = boolAdmin
        } else if let intAdmin = try? c.decode(Int.self, forKey: .admin) {
            admin = intAdmin != 0
        } else {
            admin = false
        }
        username = (try? c.decodeIfPresent(String.self, forKey: .username)) ?? nil ?? ""
        email = (try? c.decodeIfPresent(String.self, forKey: .email)) ?? nil ?? ""
        firstName = (try? c.decodeIfPresent(String.self, forKey: .firstName)) ?? nil ?? ""
        lastName = (try? c.decodeIfPresent(String.self, forKey: .lastName)) ?? nil ?? ""
        language = (try? c.decodeIfPresent(String.self, forKey: .language)) ?? nil ?? "en"
    }

    var model: Account {
        Account(id: id, username: username, email: email,
                firstName: firstName, lastName: lastName,
                language: language, isAdmin: admin)
    }
}

private struct AllocationDTO: Decodable {
    let id: Int
    let ip: String
    let ipAlias: String?
    let port: Int
    let notes: String?
    let isDefault: Bool

    enum CodingKeys: String, CodingKey {
        case id, ip, port, notes
        case ipAlias = "ip_alias"
        case isDefault = "is_default"
    }

    var model: Allocation {
        Allocation(id: id, ip: ip, ipAlias: ipAlias, port: port,
                   notes: notes, isPrimary: isDefault)
    }
}

private struct StartupVariableDTO: Decodable {
    let name: String
    let description: String?
    let envVariable: String
    let defaultValue: String?
    let serverValue: String?
    let isEditable: Bool
    let rules: String

    enum CodingKeys: String, CodingKey {
        case name, description, rules
        case envVariable = "env_variable"
        case defaultValue = "default_value"
        case serverValue = "server_value"
        case isEditable = "is_editable"
    }

    var model: StartupVariable {
        StartupVariable(name: name, description: description,
                        envVariable: envVariable, defaultValue: defaultValue,
                        serverValue: serverValue, isEditable: isEditable,
                        rules: rules)
    }
}

private struct ServerDTO: Decodable {
    struct LimitsDTO: Decodable {
        let memory: Int
        let swap: Int
        let disk: Int
        let io: Int
        let cpu: Int
        let threads: String?
        let oomDisabled: Bool

        enum CodingKeys: String, CodingKey {
            case memory, swap, disk, io, cpu, threads
            case oomDisabled = "oom_disabled"
        }
    }

    struct FeatureLimitsDTO: Decodable {
        // `databases` is not in the current spec; optional in case it appears.
        let databases: Int?
        let allocations: Int
        let backups: Int
    }

    struct SftpDTO: Decodable {
        let ip: String
        let port: Int
    }

    struct EggDTO: Decodable {
        let uuid: String
        let name: String
    }

    /// A relationship that is either a Fractal list or a `null_resource`
    /// (`{object: "null_resource", attributes: null}`) when the key lacks
    /// permission to see it.
    struct Relationship<Attributes: Decodable>: Decodable {
        let items: [Attributes]

        private enum CodingKeys: String, CodingKey {
            case data
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let list = try? container.decode([FractalItem<Attributes>].self, forKey: .data) {
                items = list.map { $0.attributes }
            } else {
                items = []
            }
        }
    }

    struct RelationshipsDTO: Decodable {
        let allocations: Relationship<AllocationDTO>?
        let variables: Relationship<StartupVariableDTO>?
        let egg: FractalItem<EggDTO>?
    }

    let serverOwner: Bool
    let identifier: String
    let uuid: String
    let name: String
    let node: String
    let isNodeUnderMaintenance: Bool
    let sftpDetails: SftpDTO?
    let description: String?
    let limits: LimitsDTO
    let invocation: String?
    let dockerImage: String?
    let eggFeatures: [String]?
    let featureLimits: FeatureLimitsDTO
    let status: String?
    let isPaid: Bool
    let isSuspended: Bool
    let isInstalling: Bool
    let isTransferring: Bool
    let relationships: RelationshipsDTO?

    enum CodingKeys: String, CodingKey {
        case identifier, uuid, name, node, description, limits, invocation
        case status, relationships
        case serverOwner = "server_owner"
        case isNodeUnderMaintenance = "is_node_under_maintenance"
        case sftpDetails = "sftp_details"
        case dockerImage = "docker_image"
        case eggFeatures = "egg_features"
        case featureLimits = "feature_limits"
        case isPaid = "is_paid"
        case isSuspended = "is_suspended"
        case isInstalling = "is_installing"
        case isTransferring = "is_transferring"
    }

    var model: Server {
        Server(
            id: identifier,
            uuid: uuid,
            name: name,
            description: description,
            node: node,
            status: status,
            isSuspended: isSuspended,
            isInstalling: isInstalling,
            isTransferring: isTransferring,
            limits: Server.Limits(
                memory: limits.memory, disk: limits.disk, cpu: limits.cpu,
                swap: limits.swap, io: limits.io, threads: limits.threads,
                oomDisabled: limits.oomDisabled
            ),
            featureLimits: Server.FeatureLimits(
                databases: featureLimits.databases,
                allocations: featureLimits.allocations,
                backups: featureLimits.backups
            ),
            dockerImage: dockerImage,
            invocation: invocation,
            eggName: relationships?.egg?.attributes.name,
            eggUuid: relationships?.egg?.attributes.uuid,
            eggFeatures: eggFeatures,
            allocations: (relationships?.allocations?.items ?? []).map { $0.model },
            variables: (relationships?.variables?.items ?? []).map { $0.model },
            isOwner: serverOwner,
            isPaid: isPaid,
            isNodeUnderMaintenance: isNodeUnderMaintenance,
            sftpHost: sftpDetails?.ip,
            sftpPort: sftpDetails?.port
        )
    }
}

private struct ResourcesDTO: Decodable {
    struct UsageDTO: Decodable {
        let memoryBytes: Int64
        let cpuAbsolute: Double
        let diskBytes: Int64
        let networkRxBytes: Int64
        let networkTxBytes: Int64
        let uptime: Int64

        enum CodingKeys: String, CodingKey {
            case uptime
            case memoryBytes = "memory_bytes"
            case cpuAbsolute = "cpu_absolute"
            case diskBytes = "disk_bytes"
            case networkRxBytes = "network_rx_bytes"
            case networkTxBytes = "network_tx_bytes"
        }
    }

    let currentState: String
    let isSuspended: Bool
    let isBooting: Bool
    let resources: UsageDTO

    enum CodingKeys: String, CodingKey {
        case resources
        case currentState = "current_state"
        case isSuspended = "is_suspended"
        case isBooting = "is_booting"
    }

    var model: ServerResources {
        ServerResources(
            state: currentState,
            cpuAbsolute: resources.cpuAbsolute,
            memoryBytes: resources.memoryBytes,
            diskBytes: resources.diskBytes,
            networkRxBytes: resources.networkRxBytes,
            networkTxBytes: resources.networkTxBytes,
            uptimeMs: resources.uptime,
            isSuspended: isSuspended,
            isBooting: isBooting
        )
    }
}

/// `GET /resources` → `{object: "server_stats_list", data: {<uuid>: item}}`.
/// `data` is an empty object when nothing could be read.
private struct BulkResourcesResponse: Decodable {
    let data: [String: FractalItem<ResourcesDTO>]
}

private struct ConsoleLogDTO: Decodable {
    let lines: [String]
}

/// `GET /servers/{server}/websocket` → `{data: {token, socket, sessions}}`.
private struct WebsocketCredentialsResponse: Decodable {
    struct Payload: Decodable {
        let token: String
        let socket: String
        let sessions: String?
    }
    let data: Payload
}

private struct FileObjectDTO: Decodable {
    let name: String
    let mode: String
    let modeBits: String
    let size: Int64
    let isFile: Bool
    let isSymlink: Bool
    let mimetype: String
    let createdAt: Date?
    let modifiedAt: Date?

    enum CodingKeys: String, CodingKey {
        case name, mode, size, mimetype
        case modeBits = "mode_bits"
        case isFile = "is_file"
        case isSymlink = "is_symlink"
        case createdAt = "created_at"
        case modifiedAt = "modified_at"
    }

    var model: FileObject {
        FileObject(name: name, mode: mode, modeBits: modeBits, size: size,
                   isFile: isFile, isSymlink: isSymlink, mimetype: mimetype,
                   createdAt: createdAt, modifiedAt: modifiedAt)
    }
}

private struct BackupDTO: Decodable {
    let uuid: String
    let isSuccessful: Bool
    let isLocked: Bool
    let name: String
    let ignoredFiles: [String]
    let checksum: String?
    let bytes: Int64
    let remoteState: String?
    let isDaily: Bool?
    let isOnlyRemote: Bool?
    let createdAt: Date?
    let completedAt: Date?

    enum CodingKeys: String, CodingKey {
        case uuid, name, checksum, bytes
        case isSuccessful = "is_successful"
        case isLocked = "is_locked"
        case ignoredFiles = "ignored_files"
        case remoteState = "remote_state"
        case isDaily = "is_daily"
        case isOnlyRemote = "is_only_remote"
        case createdAt = "created_at"
        case completedAt = "completed_at"
    }

    var model: Backup {
        // Wire checksum is "<algorithm>:<hex>", e.g. "sha1:3f78...".
        var sha1: String? = nil
        if let checksum, checksum.hasPrefix("sha1:") {
            sha1 = String(checksum.dropFirst("sha1:".count))
        }
        return Backup(
            uuid: uuid, name: name, ignoredFiles: ignoredFiles,
            sha1Hash: sha1, checksum: checksum, bytes: bytes,
            createdAt: createdAt, completedAt: completedAt,
            isSuccessful: isSuccessful, isLocked: isLocked,
            remoteState: remoteState, isDaily: isDaily ?? false,
            isOnlyRemote: isOnlyRemote ?? false
        )
    }
}

private struct ScheduleDTO: Decodable {
    struct CronDTO: Decodable {
        let dayOfWeek: String
        let dayOfMonth: String
        let month: String
        let hour: String
        let minute: String

        enum CodingKeys: String, CodingKey {
            case month, hour, minute
            case dayOfWeek = "day_of_week"
            case dayOfMonth = "day_of_month"
        }
    }

    let id: Int
    let name: String
    let cron: CronDTO
    let isActive: Bool
    let isProcessing: Bool
    let onlyWhenOnline: Bool
    let timezone: String?
    let notifyOnFailure: Bool?
    let lastRunAt: Date?
    let nextRunAt: Date?
    let lastRunFailed: Bool?
    let lastFailure: String?

    enum CodingKeys: String, CodingKey {
        case id, name, cron, timezone
        case isActive = "is_active"
        case isProcessing = "is_processing"
        case onlyWhenOnline = "only_when_online"
        case notifyOnFailure = "notify_on_failure"
        case lastRunAt = "last_run_at"
        case nextRunAt = "next_run_at"
        case lastRunFailed = "last_run_failed"
        case lastFailure = "last_failure"
    }

    var model: Schedule {
        Schedule(
            id: id, name: name,
            cronMinute: cron.minute, cronHour: cron.hour,
            cronDayOfMonth: cron.dayOfMonth, cronMonth: cron.month,
            cronDayOfWeek: cron.dayOfWeek,
            isActive: isActive, isProcessing: isProcessing,
            lastRunAt: lastRunAt, nextRunAt: nextRunAt,
            onlyWhenOnline: onlyWhenOnline, timezone: timezone,
            notifyOnFailure: notifyOnFailure ?? false,
            lastRunFailed: lastRunFailed ?? false,
            lastFailure: lastFailure
        )
    }
}

/// `GET /servers/{server}/startup` → Fractal list + `meta.startup_command`.
private struct StartupResponse: Decodable {
    struct Meta: Decodable {
        let startupCommand: String?

        enum CodingKeys: String, CodingKey {
            case startupCommand = "startup_command"
        }
    }

    let data: [FractalItem<StartupVariableDTO>]
    let meta: Meta?
}

// MARK: Request bodies (private)

private struct RenameRequest: Encodable {
    struct Entry: Encodable {
        let from: String
        let to: String
    }
    let root: String
    let files: [Entry]
}

private struct DeleteFilesRequest: Encodable {
    let root: String
    let files: [String]
}

private struct CreateFolderRequest: Encodable {
    let root: String
    let name: String
}

private struct CreateBackupRequest: Encodable {
    let name: String?
    // Synthesized Encodable omits nil optionals, which is what we want:
    // no name → panel default "Backup at <date and time>".
}

private struct RestoreBackupRequest: Encodable {
    let truncate: Bool
}

/// Full schedule update body (ScheduleRequest in the spec). Note the cron
/// fields are flat here, unlike the nested `cron` object in responses.
private struct ScheduleRequest: Encodable {
    let name: String
    let minute: String
    let hour: String
    let dayOfMonth: String
    let month: String
    let dayOfWeek: String
    let isActive: Bool
    let onlyWhenOnline: Bool
    let timezone: String?
    let notifyOnFailure: Bool

    enum CodingKeys: String, CodingKey {
        case name, minute, hour, month, timezone
        case dayOfMonth = "day_of_month"
        case dayOfWeek = "day_of_week"
        case isActive = "is_active"
        case onlyWhenOnline = "only_when_online"
        case notifyOnFailure = "notify_on_failure"
    }
}

private struct UpdateVariableRequest: Encodable {
    let key: String
    let value: String
}
