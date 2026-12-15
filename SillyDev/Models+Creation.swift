import Foundation

// MARK: - Server creation models
//
// Wire shapes from the panel spec (GET/POST /server-creation):
//   GET  -> {object: "server_creation", attributes: {limit, servers_owned,
//           can_create, runtimes: [{key, label, versions?:
//           [{name, label, default}]}], second_account: {state} | null}}
//   POST -> 201 ServerItem (full server); we only read id/uuid/name/status.
// Creation here is free servers only: the spec has no plans, locations or
// checkout on this endpoint (paid servers go through /billing, and every
// free server is placed on whichever node has room). All decoding is
// tolerant (Flex* helpers) so a shape surprise degrades, not fails.

struct CreationRuntimeVersion: Identifiable, Hashable {
    /// Value sent as `version`, e.g. "Lua 5.4".
    var name: String
    /// Short picker label, e.g. "5.4".
    var label: String
    var isDefault: Bool

    var id: String { name }
}

struct CreationRuntime: Identifiable, Hashable {
    /// Value sent as `runtime`: nodejs, python, bun, ruby, lua.
    var key: String
    var label: String
    var versions: [CreationRuntimeVersion]

    var id: String { key }

    var defaultVersion: CreationRuntimeVersion? {
        versions.first(where: { $0.isDefault }) ?? versions.first
    }
}

struct ServerCreationOptions: Hashable {
    /// How many free servers the account may own.
    var limit: Int
    /// Owned servers without a live paid plan (checked against `limit`).
    var serversOwned: Int
    var canCreate: Bool
    var runtimes: [CreationRuntime]
    /// nil normally; "blocked" (second account, cannot create) or
    /// "warning" (must create in the panel) otherwise.
    var secondAccountState: String?

    var isSecondAccountBlocked: Bool { secondAccountState == "blocked" }
    var isSecondAccountWarning: Bool { secondAccountState == "warning" }
}

/// The bits of the created server the success screen needs.
struct CreatedServerInfo: Identifiable, Hashable {
    var identifier: String
    var uuid: String
    var name: String
    /// e.g. "installing" right after creation.
    var status: String?

    var id: String { identifier.isEmpty ? uuid : identifier }
}

// MARK: - DTOs

struct CreationOptionsDTO: Decodable {
    struct VersionDTO: Decodable {
        let name: String
        let label: String
        let isDefault: Bool

        enum CodingKeys: String, CodingKey {
            case name, label
            case isDefault = "default"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = c.flexString(.name)
            label = c.flexString(.label, default: name)
            isDefault = c.flexBool(.isDefault)
        }

        var model: CreationRuntimeVersion {
            CreationRuntimeVersion(name: name, label: label, isDefault: isDefault)
        }
    }

    struct RuntimeDTO: Decodable {
        let key: String
        let label: String
        let versions: [VersionDTO]

        enum CodingKeys: String, CodingKey {
            case key, label, versions
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            key = c.flexString(.key)
            label = c.flexString(.label, default: key)
            versions = ((try? c.decodeIfPresent([VersionDTO].self, forKey: .versions)) ?? nil) ?? []
        }

        var model: CreationRuntime {
            CreationRuntime(key: key, label: label, versions: versions.map { $0.model })
        }
    }

    struct SecondAccountDTO: Decodable {
        let state: String?

        enum CodingKeys: String, CodingKey { case state }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            state = c.flexStringOpt(.state)
        }
    }

    let limit: Int
    let serversOwned: Int
    let canCreate: Bool
    let runtimes: [RuntimeDTO]
    let secondAccount: SecondAccountDTO?

    enum CodingKeys: String, CodingKey {
        case limit, runtimes
        case serversOwned = "servers_owned"
        case canCreate = "can_create"
        case secondAccount = "second_account"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        limit = c.flexInt(.limit)
        serversOwned = c.flexInt(.serversOwned)
        canCreate = c.flexBool(.canCreate)
        runtimes = ((try? c.decodeIfPresent([RuntimeDTO].self, forKey: .runtimes)) ?? nil) ?? []
        secondAccount = (try? c.decodeIfPresent(SecondAccountDTO.self, forKey: .secondAccount)) ?? nil
    }

    var model: ServerCreationOptions {
        ServerCreationOptions(
            limit: limit,
            serversOwned: serversOwned,
            canCreate: canCreate,
            runtimes: runtimes.filter { !$0.key.isEmpty }.map { $0.model },
            secondAccountState: secondAccount?.state
        )
    }
}

struct CreatedServerDTO: Decodable {
    let identifier: String
    let uuid: String
    let name: String
    let status: String?

    enum CodingKeys: String, CodingKey {
        case identifier, uuid, name, status
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        identifier = c.flexString(.identifier)
        uuid = c.flexString(.uuid)
        name = c.flexString(.name)
        status = c.flexStringOpt(.status)
    }

    var model: CreatedServerInfo {
        CreatedServerInfo(identifier: identifier, uuid: uuid, name: name, status: status)
    }
}

/// POST /server-creation body. Only `runtime` is required; nil optionals
/// are omitted by the synthesized encoder, which is what the spec wants
/// (omitted name = generated name, omitted version = runtime default).
struct CreateServerRequest: Encodable {
    let name: String?
    let description: String?
    let runtime: String
    let version: String?
}
