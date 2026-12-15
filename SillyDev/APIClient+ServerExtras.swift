import Foundation

// MARK: - APIClient server extras (v2)
//
// Rename/reinstall/Docker image, subusers, allocation management,
// schedule + task creation, file compress/decompress/copy/chmod/pull,
// activity, resource history and alert settings. Every shape below was
// verified against https://sillydev.co.uk/docs/panel/openapi.json.
// All DTOs decode tolerantly via DecodingHelpers (Flex*) so a null or
// stringly-typed field degrades to a default instead of failing.

extension APIClient {

    // MARK: Settings

    /// `POST /servers/{server}/settings/rename`
    /// body `{"name": ..., "description": ...}` (204).
    /// `description: nil` leaves the current description alone; an empty
    /// string clears it (both per spec).
    func renameServer(serverId: String, name: String, description: String?) async throws {
        try await send(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/settings/rename",
            jsonBody: RenameServerRequest(name: name, description: description)
        )
    }

    /// `POST /servers/{server}/settings/reinstall`
    /// body `{"delete_files": <bool>}` (202). Stops the server and runs
    /// its install script again; `deleteFiles` wipes every file first
    /// (backups are not touched). Most endpoints answer 409 meanwhile.
    func reinstallServer(serverId: String, deleteFiles: Bool) async throws {
        try await send(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/settings/reinstall",
            jsonBody: ReinstallRequest(deleteFiles: deleteFiles)
        )
    }

    /// Docker images the server's egg offers, from
    /// `GET /servers/{server}/startup` → `meta.docker_images`
    /// (display name → image value). Sorted by display name.
    func dockerImages(serverId: String) async throws -> [DockerImageOption] {
        let response: StartupDockerImagesResponse = try await get(
            "servers/\(escapeSegment(serverId))/startup"
        )
        return (response.meta?.dockerImages ?? [:])
            .map { DockerImageOption(name: $0.key, image: $0.value) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// `PUT /servers/{server}/settings/docker-image`
    /// body `{"docker_image": <image value, not display name>}` (204).
    /// Takes effect on next start.
    func setDockerImage(serverId: String, image: String) async throws {
        try await send(
            method: "PUT",
            path: "servers/\(escapeSegment(serverId))/settings/docker-image",
            jsonBody: DockerImageRequest(dockerImage: image)
        )
    }

    // MARK: Subusers

    /// `GET /permissions` — every server permission, grouped, for
    /// building a permission picker. Sorted by group, then permission.
    func permissionGroups() async throws -> [PermissionGroup] {
        let item: FractalItem<PermissionsDTO> = try await get("permissions")
        return item.attributes.permissions
            .map { name, group in
                PermissionGroup(
                    name: name,
                    description: group.description,
                    entries: group.keys
                        .map { PermissionGroup.Entry(permission: "\(name).\($0.key)",
                                                     description: $0.value) }
                        .sorted { $0.permission < $1.permission }
                )
            }
            .sorted { $0.name < $1.name }
    }

    /// `GET /servers/{server}/users?per_page=100` (owner not listed).
    func subusers(serverId: String) async throws -> [Subuser] {
        let list: FractalList<SubuserDTO> = try await get(
            "servers/\(escapeSegment(serverId))/users",
            query: [URLQueryItem(name: "per_page", value: "100")]
        )
        return list.data.map { $0.attributes.model }
    }

    /// `POST /servers/{server}/users`
    /// body `{"email": ..., "permissions": [...]}` (201). Creates the
    /// account (and emails a password link) if the email has none.
    /// `websocket.connect` is always added by the panel; unknown
    /// permissions are dropped.
    @discardableResult
    func addSubuser(serverId: String, email: String,
                    permissions: [String]) async throws -> Subuser {
        let item: FractalItem<SubuserDTO> = try await sendReturning(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/users",
            jsonBody: SubuserCreateRequest(email: email, permissions: permissions)
        )
        return item.attributes.model
    }

    /// `POST /servers/{server}/users/{user}` — replaces the subuser's
    /// permissions with the list sent (`websocket.connect` always kept).
    @discardableResult
    func updateSubuser(serverId: String, userUuid: String,
                       permissions: [String]) async throws -> Subuser {
        let item: FractalItem<SubuserDTO> = try await sendReturning(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/users/\(escapeSegment(userUuid))",
            jsonBody: SubuserUpdateRequest(permissions: permissions)
        )
        return item.attributes.model
    }

    /// `DELETE /servers/{server}/users/{user}` (204). The account itself
    /// is not deleted.
    func removeSubuser(serverId: String, userUuid: String) async throws {
        try await send(
            method: "DELETE",
            path: "servers/\(escapeSegment(serverId))/users/\(escapeSegment(userUuid))"
        )
    }

    // MARK: Allocations (list is `allocations(serverId:)` in APIClient)

    /// `POST /servers/{server}/network/allocations` (no body, 201) —
    /// assigns another port on the primary allocation's IP. Fails with
    /// 400 where automatic allocations / an allocation limit are not set.
    @discardableResult
    func createAllocation(serverId: String) async throws -> Allocation {
        let data = try await perform(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/network/allocations"
        )
        let item: FractalItem<AllocationExtrasDTO> = try decode(data)
        return item.attributes.model
    }

    /// `DELETE /servers/{server}/network/allocations/{allocation}` (204).
    /// The primary allocation cannot be removed.
    func deleteAllocation(serverId: String, allocationId: Int) async throws {
        try await send(
            method: "DELETE",
            path: "servers/\(escapeSegment(serverId))/network/allocations/\(allocationId)"
        )
    }

    /// `POST /servers/{server}/network/allocations/{allocation}/primary`
    /// (200). The server picks up the new primary port on next start.
    @discardableResult
    func setPrimaryAllocation(serverId: String, allocationId: Int) async throws -> Allocation {
        let data = try await perform(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/network/allocations/\(allocationId)/primary"
        )
        let item: FractalItem<AllocationExtrasDTO> = try decode(data)
        return item.attributes.model
    }

    /// `POST /servers/{server}/network/allocations/{allocation}`
    /// body `{"notes": <string|null>}` (200). Nil clears the notes;
    /// the key must be sent either way.
    @discardableResult
    func setAllocationNotes(serverId: String, allocationId: Int,
                            notes: String?) async throws -> Allocation {
        let item: FractalItem<AllocationExtrasDTO> = try await sendReturning(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/network/allocations/\(allocationId)",
            jsonBody: AllocationNotesRequest(notes: notes)
        )
        return item.attributes.model
    }

    // MARK: Schedules & tasks

    /// `POST /servers/{server}/schedules` (201) — creates a schedule
    /// with no tasks; add them with `createScheduleTask`. The five cron
    /// fields are flat in the request (unlike the nested `cron` object
    /// in responses) and read in `timezone` (UTC when nil).
    @discardableResult
    func createSchedule(serverId: String, name: String,
                        minute: String, hour: String, dayOfMonth: String,
                        month: String, dayOfWeek: String,
                        isActive: Bool, onlyWhenOnline: Bool,
                        timezone: String? = nil,
                        notifyOnFailure: Bool = false) async throws -> Schedule {
        let item: FractalItem<ScheduleExtrasDTO> = try await sendReturning(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/schedules",
            jsonBody: ScheduleCreateRequest(
                name: name, minute: minute, hour: hour,
                dayOfMonth: dayOfMonth, month: month, dayOfWeek: dayOfWeek,
                isActive: isActive, onlyWhenOnline: onlyWhenOnline,
                timezone: timezone, notifyOnFailure: notifyOnFailure
            )
        )
        return item.attributes.model
    }

    /// `DELETE /servers/{server}/schedules/{schedule}` (204) — deletes
    /// the schedule and all of its tasks.
    func deleteSchedule(serverId: String, scheduleId: Int) async throws {
        try await send(
            method: "DELETE",
            path: "servers/\(escapeSegment(serverId))/schedules/\(scheduleId)"
        )
    }

    /// Tasks of one schedule, from
    /// `GET /servers/{server}/schedules/{schedule}` →
    /// `attributes.relationships.tasks.data[]`, in sequence order.
    func scheduleTasks(serverId: String, scheduleId: Int) async throws -> [ScheduleTask] {
        let item: FractalItem<ScheduleExtrasDTO> = try await get(
            "servers/\(escapeSegment(serverId))/schedules/\(scheduleId)"
        )
        return item.attributes.tasks.sorted { $0.sequenceId < $1.sequenceId }
    }

    /// `POST /servers/{server}/schedules/{schedule}/tasks` (201).
    /// `action` is "command", "power" or "backup"; `payload` is the
    /// command, the power signal ("start"/"stop"/"restart"/"kill"), or
    /// files to leave out of the backup (may be empty for backup).
    /// `timeOffset` is seconds to wait after the previous task.
    @discardableResult
    func createScheduleTask(serverId: String, scheduleId: Int,
                            action: String, payload: String?,
                            timeOffset: Int,
                            continueOnFailure: Bool) async throws -> ScheduleTask {
        let trimmed = payload?.trimmingCharacters(in: .whitespacesAndNewlines)
        let item: FractalItem<ScheduleTaskDTO> = try await sendReturning(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/schedules/\(scheduleId)/tasks",
            jsonBody: ScheduleTaskRequest(
                action: action,
                payload: (trimmed?.isEmpty == true) ? nil : trimmed,
                timeOffset: max(timeOffset, 0),
                continueOnFailure: continueOnFailure
            )
        )
        return item.attributes.model
    }

    /// `DELETE /servers/{server}/schedules/{schedule}/tasks/{task}` (204).
    func deleteScheduleTask(serverId: String, scheduleId: Int, taskId: Int) async throws {
        try await send(
            method: "DELETE",
            path: "servers/\(escapeSegment(serverId))/schedules/\(scheduleId)/tasks/\(taskId)"
        )
    }

    // MARK: Files

    /// `POST /servers/{server}/files/compress`
    /// body `{"root": <dir>, "files": [<name>, ...]}` (200) — creates
    /// `archive-<date and time>.tar.gz` in `root` and returns it. The
    /// panel waits for the archive, so large folders can be slow (and
    /// may hit the client's 30s request timeout).
    @discardableResult
    func compressFiles(serverId: String, root: String,
                       files: [String]) async throws -> FileObject {
        let item: FractalItem<FileObjectExtrasDTO> = try await sendReturning(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/files/compress",
            jsonBody: CompressRequest(root: root, files: files)
        )
        return item.attributes.model
    }

    /// `POST /servers/{server}/files/decompress`
    /// body `{"root": <dir>, "file": <archive name>}` (204) — unpacks
    /// into `root`, overwriting files with the same names.
    func decompressFile(serverId: String, root: String, file: String) async throws {
        try await send(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/files/decompress",
            jsonBody: DecompressRequest(root: root, file: file)
        )
    }

    /// `POST /servers/{server}/files/copy`
    /// body `{"location": <full path>}` (204) — copies a file in the
    /// same directory ("main.py" → "main copy.py"). Files only.
    func copyFile(serverId: String, location: String) async throws {
        try await send(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/files/copy",
            jsonBody: CopyFileRequest(location: location)
        )
    }

    /// `POST /servers/{server}/files/chmod`
    /// body `{"root": <dir>, "files": [{"file": ..., "mode": "755"}]}`
    /// (204). `mode` must be an octal string.
    func chmodFile(serverId: String, root: String, file: String, mode: String) async throws {
        try await send(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/files/chmod",
            jsonBody: ChmodRequest(root: root,
                                   files: [.init(file: file, mode: mode)])
        )
    }

    /// `POST /servers/{server}/files/pull`
    /// body `{"url": ..., "directory": <dir>, "filename": ...?,
    /// "foreground": true}` — the node downloads a public http(s) URL
    /// into the server. Foreground waits (up to 4 minutes panel-side,
    /// but the client's 30s timeout may cut in first) so failures are
    /// reported instead of silently dropped.
    func pullFile(serverId: String, url: String, directory: String,
                  filename: String? = nil) async throws {
        let trimmed = filename?.trimmingCharacters(in: .whitespacesAndNewlines)
        try await send(
            method: "POST",
            path: "servers/\(escapeSegment(serverId))/files/pull",
            jsonBody: PullFileRequest(
                url: url, directory: directory,
                filename: (trimmed?.isEmpty == true) ? nil : trimmed,
                foreground: true
            )
        )
    }

    // MARK: Activity & history

    /// `GET /servers/{server}/activity?per_page=100&sort=-timestamp`
    /// — newest first. Administrator actions are left out by the panel.
    func serverActivity(serverId: String) async throws -> [ServerActivityEntry] {
        let list: FractalList<ActivityDTO> = try await get(
            "servers/\(escapeSegment(serverId))/activity",
            query: [
                URLQueryItem(name: "per_page", value: "100"),
                URLQueryItem(name: "sort", value: "-timestamp"),
            ]
        )
        return list.data.map { $0.attributes.model }
    }

    /// `GET /servers/{server}/history` — CPU/memory/network over time
    /// plus lifecycle events. Plain object, not Fractal. 404 until the
    /// node has recorded something / while monitoring is off.
    func serverHistory(serverId: String) async throws -> ServerHistory {
        let dto: HistoryDTO = try await get(
            "servers/\(escapeSegment(serverId))/history"
        )
        return dto.model
    }

    // MARK: Alerts

    /// `GET /servers/{server}/alerts` (404 while alerts are switched
    /// off on the panel).
    func alertSettings(serverId: String) async throws -> ServerAlertSettings {
        let item: FractalItem<AlertSettingsDTO> = try await get(
            "servers/\(escapeSegment(serverId))/alerts"
        )
        return item.attributes.model
    }

    /// `PUT /servers/{server}/alerts` — changes only the fields sent,
    /// so this always sends email/events (and disk_percent only when
    /// editable, as free servers are pinned at 90). `webhook` keeps,
    /// removes (null) or replaces the webhook per the spec.
    @discardableResult
    func updateAlertSettings(serverId: String, settings: ServerAlertSettings,
                             webhook: AlertWebhookChange = .keep) async throws -> ServerAlertSettings {
        let item: FractalItem<AlertSettingsDTO> = try await sendReturning(
            method: "PUT",
            path: "servers/\(escapeSegment(serverId))/alerts",
            jsonBody: AlertUpdateRequest(settings: settings, webhook: webhook)
        )
        return item.attributes.model
    }

    // MARK: Plumbing

    /// Like `send(method:path:jsonBody:)` but decodes the response.
    private func sendReturning<T: Decodable, Body: Encodable>(
        method: String, path: String, jsonBody: Body
    ) async throws -> T {
        let data: Data
        do {
            data = try JSONEncoder().encode(jsonBody)
        } catch {
            throw APIError.decoding
        }
        let response = try await perform(method: method, path: path, body: data,
                                         contentType: "application/json")
        return try decode(response)
    }
}

// MARK: - Date parsing

/// Parses panel timestamps tolerantly; nil instead of throwing.
private func parsePanelDate(_ string: String?) -> Date? {
    guard let string, !string.isEmpty else { return nil }
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = fractional.date(from: string) { return date }
    let plain = ISO8601DateFormatter()
    plain.formatOptions = [.withInternetDateTime]
    return plain.date(from: string)
}

// MARK: - Wire DTOs (private)

private struct SubuserDTO: Decodable {
    let model: Subuser

    private enum CodingKeys: String, CodingKey {
        case uuid, identifier, username, email, image, permissions
        case twoFactorEnabled = "2fa_enabled"
        case createdAt = "created_at"
        case expiresAt = "expires_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let permissions = (try? c.decodeIfPresent([FlexString].self, forKey: .permissions))
            ?? nil
        model = Subuser(
            uuid: c.flexString(.uuid),
            identifier: c.flexString(.identifier),
            username: c.flexString(.username),
            email: c.flexString(.email),
            image: c.flexStringOpt(.image),
            twoFactorEnabled: c.flexBool(.twoFactorEnabled),
            createdAt: parsePanelDate(c.flexStringOpt(.createdAt)),
            permissions: (permissions ?? []).compactMap { $0.value },
            expiresAt: parsePanelDate(c.flexStringOpt(.expiresAt))
        )
    }
}

private struct PermissionsDTO: Decodable {
    struct Group: Decodable {
        let description: String
        let keys: [String: String]

        private enum CodingKeys: String, CodingKey {
            case description, keys
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            description = c.flexString(.description)
            let raw = (try? c.decodeIfPresent([String: FlexString].self, forKey: .keys)) ?? nil
            keys = (raw ?? [:]).compactMapValues { $0.value }
        }
    }

    let permissions: [String: Group]

    private enum CodingKeys: String, CodingKey {
        case permissions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        permissions = ((try? c.decodeIfPresent([String: Group].self, forKey: .permissions)) ?? nil) ?? [:]
    }
}

private struct AllocationExtrasDTO: Decodable {
    let model: Allocation

    private enum CodingKeys: String, CodingKey {
        case id, ip, port, notes
        case ipAlias = "ip_alias"
        case isDefault = "is_default"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        model = Allocation(
            id: c.flexInt(.id),
            ip: c.flexString(.ip),
            ipAlias: c.flexStringOpt(.ipAlias),
            port: c.flexInt(.port),
            notes: c.flexStringOpt(.notes),
            isPrimary: c.flexBool(.isDefault)
        )
    }
}

private struct ScheduleTaskDTO: Decodable {
    let model: ScheduleTask

    private enum CodingKeys: String, CodingKey {
        case id, action, payload
        case sequenceId = "sequence_id"
        case timeOffset = "time_offset"
        case isQueued = "is_queued"
        case continueOnFailure = "continue_on_failure"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        model = ScheduleTask(
            id: c.flexInt(.id),
            sequenceId: c.flexInt(.sequenceId),
            action: c.flexString(.action),
            payload: c.flexString(.payload),
            timeOffset: c.flexInt(.timeOffset),
            isQueued: c.flexBool(.isQueued),
            continueOnFailure: c.flexBool(.continueOnFailure)
        )
    }
}

/// Schedule attributes including `relationships.tasks` (the existing
/// ScheduleDTO in APIClient.swift is private and drops tasks).
private struct ScheduleExtrasDTO: Decodable {
    let model: Schedule
    let tasks: [ScheduleTask]

    private struct CronDTO: Decodable {
        let minute: String
        let hour: String
        let dayOfMonth: String
        let month: String
        let dayOfWeek: String

        private enum CodingKeys: String, CodingKey {
            case minute, hour, month
            case dayOfMonth = "day_of_month"
            case dayOfWeek = "day_of_week"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            minute = c.flexString(.minute, default: "*")
            hour = c.flexString(.hour, default: "*")
            dayOfMonth = c.flexString(.dayOfMonth, default: "*")
            month = c.flexString(.month, default: "*")
            dayOfWeek = c.flexString(.dayOfWeek, default: "*")
        }
    }

    private struct RelationshipsDTO: Decodable {
        let tasks: [ScheduleTask]

        private struct TaskListDTO: Decodable {
            let data: [FractalItem<ScheduleTaskDTO>]

            private enum CodingKeys: String, CodingKey { case data }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                data = ((try? c.decodeIfPresent([FractalItem<ScheduleTaskDTO>].self,
                                                forKey: .data)) ?? nil) ?? []
            }
        }

        private enum CodingKeys: String, CodingKey { case tasks }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let list = (try? c.decodeIfPresent(TaskListDTO.self, forKey: .tasks)) ?? nil
            tasks = (list?.data ?? []).map { $0.attributes.model }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, cron, timezone, relationships
        case isActive = "is_active"
        case isProcessing = "is_processing"
        case onlyWhenOnline = "only_when_online"
        case notifyOnFailure = "notify_on_failure"
        case lastRunAt = "last_run_at"
        case nextRunAt = "next_run_at"
        case lastRunFailed = "last_run_failed"
        case lastFailure = "last_failure"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let cron = (try? c.decodeIfPresent(CronDTO.self, forKey: .cron)) ?? nil
        model = Schedule(
            id: c.flexInt(.id),
            name: c.flexString(.name),
            cronMinute: cron?.minute ?? "*",
            cronHour: cron?.hour ?? "*",
            cronDayOfMonth: cron?.dayOfMonth ?? "*",
            cronMonth: cron?.month ?? "*",
            cronDayOfWeek: cron?.dayOfWeek ?? "*",
            isActive: c.flexBool(.isActive),
            isProcessing: c.flexBool(.isProcessing),
            lastRunAt: parsePanelDate(c.flexStringOpt(.lastRunAt)),
            nextRunAt: parsePanelDate(c.flexStringOpt(.nextRunAt)),
            onlyWhenOnline: c.flexBool(.onlyWhenOnline),
            timezone: c.flexStringOpt(.timezone),
            notifyOnFailure: c.flexBool(.notifyOnFailure),
            lastRunFailed: c.flexBool(.lastRunFailed),
            lastFailure: c.flexStringOpt(.lastFailure)
        )
        let relationships = (try? c.decodeIfPresent(RelationshipsDTO.self,
                                                    forKey: .relationships)) ?? nil
        tasks = relationships?.tasks ?? []
    }
}

private struct FileObjectExtrasDTO: Decodable {
    let model: FileObject

    private enum CodingKeys: String, CodingKey {
        case name, mode, size, mimetype
        case modeBits = "mode_bits"
        case isFile = "is_file"
        case isSymlink = "is_symlink"
        case createdAt = "created_at"
        case modifiedAt = "modified_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        model = FileObject(
            name: c.flexString(.name),
            mode: c.flexString(.mode),
            modeBits: c.flexString(.modeBits),
            size: Int64(c.flexInt(.size)),
            isFile: c.flexBool(.isFile, default: true),
            isSymlink: c.flexBool(.isSymlink),
            mimetype: c.flexString(.mimetype),
            createdAt: parsePanelDate(c.flexStringOpt(.createdAt)),
            modifiedAt: parsePanelDate(c.flexStringOpt(.modifiedAt))
        )
    }
}

/// `GET /servers/{server}/startup` — only `meta.docker_images` is read
/// here; the variable list is APIClient.startup's job.
private struct StartupDockerImagesResponse: Decodable {
    struct Meta: Decodable {
        let dockerImages: [String: String]

        private enum CodingKeys: String, CodingKey {
            case dockerImages = "docker_images"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let raw = (try? c.decodeIfPresent([String: FlexString].self,
                                              forKey: .dockerImages)) ?? nil
            dockerImages = (raw ?? [:]).compactMapValues { $0.value }
        }
    }

    let meta: Meta?

    private enum CodingKeys: String, CodingKey { case meta }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        meta = (try? c.decodeIfPresent(Meta.self, forKey: .meta)) ?? nil
    }
}

private struct ActivityDTO: Decodable {
    let model: ServerActivityEntry

    private enum CodingKeys: String, CodingKey {
        case id, event, ip, description, timestamp
        case isApi = "is_api"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // `properties` (shape varies by event) is intentionally not read.
        model = ServerActivityEntry(
            id: c.flexString(.id),
            event: c.flexString(.event),
            isApi: c.flexBool(.isApi),
            ip: c.flexStringOpt(.ip),
            descriptionText: c.flexStringOpt(.description),
            timestamp: parsePanelDate(c.flexStringOpt(.timestamp))
        )
    }
}

private struct HistoryDTO: Decodable {
    let model: ServerHistory

    private struct PointDTO: Decodable {
        let point: ServerHistory.Point

        private enum CodingKeys: String, CodingKey {
            case ts
            case cpuAvg = "cpu_avg"
            case cpuMax = "cpu_max"
            case memoryAvg = "memory_avg"
            case memoryMax = "memory_max"
            case memoryLimit = "memory_limit"
            case networkRx = "network_rx"
            case networkTx = "network_tx"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            point = ServerHistory.Point(
                ts: c.flexInt(.ts),
                cpuAvg: c.flexDouble(.cpuAvg),
                cpuMax: c.flexDouble(.cpuMax),
                memoryAvg: c.flexDouble(.memoryAvg),
                memoryMax: c.flexDouble(.memoryMax),
                memoryLimit: c.flexDouble(.memoryLimit),
                networkRx: c.flexDouble(.networkRx),
                networkTx: c.flexDouble(.networkTx)
            )
        }
    }

    private struct EventDTO: Decodable {
        let event: ServerHistory.Event

        private enum CodingKeys: String, CodingKey { case ts, name }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            event = ServerHistory.Event(ts: c.flexInt(.ts),
                                        name: c.flexString(.name))
        }
    }

    private enum CodingKeys: String, CodingKey {
        case resolution, step, points, events
        case eventsTruncated = "events_truncated"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let points = (try? c.decodeIfPresent([PointDTO].self, forKey: .points)) ?? nil
        let events = (try? c.decodeIfPresent([EventDTO].self, forKey: .events)) ?? nil
        model = ServerHistory(
            resolution: c.flexInt(.resolution),
            step: c.flexInt(.step),
            points: (points ?? []).map { $0.point },
            events: (events ?? []).map { $0.event },
            eventsTruncated: c.flexBool(.eventsTruncated)
        )
    }
}

private struct AlertSettingsDTO: Decodable {
    let model: ServerAlertSettings

    private struct EventsDTO: Decodable {
        let crash: Bool
        let crashLoop: Bool
        let oom: Bool
        let disk: Bool

        private enum CodingKeys: String, CodingKey {
            case crash, oom, disk
            case crashLoop = "crash_loop"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            crash = c.flexBool(.crash)
            crashLoop = c.flexBool(.crashLoop)
            oom = c.flexBool(.oom)
            disk = c.flexBool(.disk)
        }
    }

    private struct WebhookDTO: Decodable {
        let isSet: Bool
        let type: String?
        let masked: String?

        private enum CodingKeys: String, CodingKey {
            case type, masked
            case isSet = "set"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            isSet = c.flexBool(.isSet)
            type = c.flexStringOpt(.type)
            masked = c.flexStringOpt(.masked)
            // `secret` is deliberately not read into the model.
        }
    }

    private enum CodingKeys: String, CodingKey {
        case email, events, webhook, paid
        case diskPercent = "disk_percent"
        case diskPercentEditable = "disk_percent_editable"
        case webhooksAvailable = "webhooks_available"
        case cooldownMinutes = "cooldown_minutes"
        case dailyLimit = "daily_limit"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let events = (try? c.decodeIfPresent(EventsDTO.self, forKey: .events)) ?? nil
        let webhook = (try? c.decodeIfPresent(WebhookDTO.self, forKey: .webhook)) ?? nil
        model = ServerAlertSettings(
            email: c.flexBool(.email),
            crash: events?.crash ?? false,
            crashLoop: events?.crashLoop ?? false,
            oom: events?.oom ?? false,
            disk: events?.disk ?? false,
            diskPercent: c.flexInt(.diskPercent, default: 90),
            diskPercentEditable: c.flexBool(.diskPercentEditable),
            webhookSet: webhook?.isSet ?? false,
            webhookType: webhook?.type,
            webhookMasked: webhook?.masked,
            webhooksAvailable: c.flexBool(.webhooksAvailable),
            paid: c.flexBool(.paid),
            cooldownMinutes: c.flexInt(.cooldownMinutes),
            dailyLimit: c.flexInt(.dailyLimit)
        )
    }
}

// MARK: - Request bodies (private)

private struct RenameServerRequest: Encodable {
    let name: String
    /// Nil is omitted by synthesized Encodable = keep current;
    /// "" clears it. Both match the spec.
    let description: String?
}

private struct ReinstallRequest: Encodable {
    let deleteFiles: Bool

    enum CodingKeys: String, CodingKey {
        case deleteFiles = "delete_files"
    }
}

private struct DockerImageRequest: Encodable {
    let dockerImage: String

    enum CodingKeys: String, CodingKey {
        case dockerImage = "docker_image"
    }
}

private struct SubuserCreateRequest: Encodable {
    let email: String
    let permissions: [String]
}

private struct SubuserUpdateRequest: Encodable {
    let permissions: [String]
}

/// `notes` must always be sent; nil encodes as JSON null (clear).
private struct AllocationNotesRequest: Encodable {
    let notes: String?

    private enum CodingKeys: String, CodingKey { case notes }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let notes {
            try c.encode(notes, forKey: .notes)
        } else {
            try c.encodeNil(forKey: .notes)
        }
    }
}

private struct ScheduleCreateRequest: Encodable {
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

private struct ScheduleTaskRequest: Encodable {
    let action: String
    /// Omitted when nil (allowed for backup tasks).
    let payload: String?
    let timeOffset: Int
    let continueOnFailure: Bool

    enum CodingKeys: String, CodingKey {
        case action, payload
        case timeOffset = "time_offset"
        case continueOnFailure = "continue_on_failure"
    }
}

private struct CompressRequest: Encodable {
    let root: String
    let files: [String]
}

private struct DecompressRequest: Encodable {
    let root: String
    let file: String
}

private struct CopyFileRequest: Encodable {
    let location: String
}

private struct ChmodRequest: Encodable {
    struct Entry: Encodable {
        let file: String
        let mode: String
    }
    let root: String
    let files: [Entry]
}

private struct PullFileRequest: Encodable {
    let url: String
    let directory: String
    let filename: String?
    let foreground: Bool
}

/// Partial alert update: only sent fields change. `webhook_url` is
/// omitted to keep, null to remove, a string to replace.
private struct AlertUpdateRequest: Encodable {
    let settings: ServerAlertSettings
    let webhook: AlertWebhookChange

    private enum CodingKeys: String, CodingKey {
        case email, events
        case diskPercent = "disk_percent"
        case webhookUrl = "webhook_url"
    }

    private enum EventKeys: String, CodingKey {
        case crash, oom, disk
        case crashLoop = "crash_loop"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(settings.email, forKey: .email)
        var events = c.nestedContainer(keyedBy: EventKeys.self, forKey: .events)
        try events.encode(settings.crash, forKey: .crash)
        try events.encode(settings.crashLoop, forKey: .crashLoop)
        try events.encode(settings.oom, forKey: .oom)
        try events.encode(settings.disk, forKey: .disk)
        if settings.diskPercentEditable {
            try c.encode(settings.diskPercent, forKey: .diskPercent)
        }
        switch webhook {
        case .keep:
            break
        case .remove:
            try c.encodeNil(forKey: .webhookUrl)
        case .set(let url):
            try c.encode(url, forKey: .webhookUrl)
        }
    }
}
