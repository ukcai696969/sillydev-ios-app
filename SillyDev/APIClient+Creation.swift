import Foundation

// MARK: - Server creation API
//
// GET  /server-creation  free-server allowance + runtimes on offer
// POST /server-creation  create a free server (201, still installing)
//
// There are no paid plans, locations or checkout URLs on this endpoint:
// free servers are one fixed size (256 MiB RAM, 1024 MiB disk, 25% of a
// CPU core, one port) placed on whichever node has room. Paid servers are
// ordered through /billing/checkout (separate scope).

extension APIClient {

    /// `GET /server-creation`
    func serverCreationOptions() async throws -> ServerCreationOptions {
        let item: FractalItem<CreationOptionsDTO> = try await get("server-creation")
        return item.attributes.model
    }

    /// `POST /server-creation`. Empty name/description are omitted (the
    /// panel generates a name); `version` is a version `name` from the
    /// chosen runtime, omitted for its default. The new server is still
    /// installing and is not started. Refusals surface as `APIError.server`
    /// with the panel's message (at limit / already creating / second
    /// account = 409 or 403, no capacity = 503, feature off = 409).
    func createServer(name: String?, description: String?,
                      runtime: String, version: String?) async throws -> CreatedServerInfo {
        func cleaned(_ value: String?) -> String? {
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (trimmed?.isEmpty == true) ? nil : trimmed
        }
        let body = CreateServerRequest(
            name: cleaned(name),
            description: cleaned(description),
            runtime: runtime,
            version: cleaned(version)
        )
        let data: Data
        do {
            data = try JSONEncoder().encode(body)
        } catch {
            throw APIError.decoding
        }
        let responseData = try await perform(
            method: "POST",
            path: "server-creation",
            body: data,
            contentType: "application/json"
        )
        let item: FractalItem<CreatedServerDTO> = try decode(responseData)
        return item.attributes.model
    }
}
