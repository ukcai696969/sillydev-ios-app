import Foundation

// MARK: - Account extras API
//
// GET  /account/activity                 activity log, newest first
// GET  /account/sessions                 signed-in browsers (read-only:
//                                        sign-out needs a browser session)
// GET  /account/notification-preferences email preferences (read-only:
//                                        changes need a browser session)
// GET  /account/folders                  dashboard folders + assignments
// POST /account/folders                  create a folder
// PUT  /account/folders/assign           file servers into a folder

extension APIClient {

    /// `GET /account/activity?sort=-timestamp&per_page=50`
    func accountActivity(page: Int = 1, perPage: Int = 50) async throws -> [AccountActivityEntry] {
        let list: FractalList<AccountActivityDTO> = try await get(
            "account/activity",
            query: [
                URLQueryItem(name: "page", value: String(max(page, 1))),
                URLQueryItem(name: "per_page", value: String(min(max(perPage, 1), 100))),
                URLQueryItem(name: "sort", value: "-timestamp"),
            ]
        )
        return list.data.map { $0.attributes.model }
    }

    /// `GET /account/sessions` — most recently active first. With an API
    /// key no session is marked current, and sessions cannot be revoked
    /// through the API.
    func accountSessions() async throws -> [AccountSession] {
        let list: FractalList<AccountSessionDTO> = try await get("account/sessions")
        return list.data.map { $0.attributes.model }
    }

    /// `GET /account/notification-preferences` — read-only via the API;
    /// the spec has no write endpoint (changes happen in the panel).
    func notificationPreferences() async throws -> [AccountNotificationPreference] {
        let response: NotificationPreferencesResponse = try await get(
            "account/notification-preferences"
        )
        return response.data.map { $0.model }
    }

    /// `GET /account/folders` — 409 (`.server`) while folders are off.
    func accountFolders() async throws -> AccountFolders {
        let response: AccountFoldersResponse = try await get("account/folders")
        return response.model
    }

    /// `POST /account/folders` body `{"name": ..., "colour": ...}`.
    /// Colour is one of slate/red/orange/amber/green/teal/blue/violet/pink.
    /// Returns the updated folder list.
    func createAccountFolder(name: String, colour: String) async throws -> AccountFolders {
        let body = CreateAccountFolderRequest(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            colour: colour
        )
        let data: Data
        do {
            data = try JSONEncoder().encode(body)
        } catch {
            throw APIError.decoding
        }
        let responseData = try await perform(
            method: "POST",
            path: "account/folders",
            body: data,
            contentType: "application/json"
        )
        let response: AccountFoldersResponse = try decode(responseData)
        return response.model
    }

    /// `PUT /account/folders/assign` — files servers (by UUID) into a
    /// folder, or out of every folder when `folderId` is nil. Returns the
    /// updated folder list. (The endpoint also accepts databases,
    /// websites and monitoring projects; only servers are wired up here.)
    func assignServersToFolder(folderId: Int?, serverUUIDs: [String]) async throws -> AccountFolders {
        let body = AssignFolderRequest(folder: folderId, servers: serverUUIDs)
        let data: Data
        do {
            data = try JSONEncoder().encode(body)
        } catch {
            throw APIError.decoding
        }
        let responseData = try await perform(
            method: "PUT",
            path: "account/folders/assign",
            body: data,
            contentType: "application/json"
        )
        let response: AccountFoldersResponse = try decode(responseData)
        return response.model
    }
}
