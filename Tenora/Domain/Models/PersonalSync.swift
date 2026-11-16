import Foundation

/// The privacy boundary for a record that may eventually participate in sync.
/// Phase 4 only creates `.personal` metadata; household scope remains unavailable.
enum SyncRecordScope: String, Codable, Sendable {
    case personal
    case household
}

enum SyncRecordState: String, Codable, Sendable {
    /// The record is inventoried locally but cannot upload until the user explicitly opts in.
    case localOnly
    case pendingUpload
    case synchronized
    case conflicted
}

enum SyncEntity: String, Codable, CaseIterable, Sendable {
    case task
    case habit
    case habitCompletion
    case playerProgress
    case gameUnlock
}

struct PersonalSyncMetadata: Codable, Equatable, Sendable {
    let entity: SyncEntity
    let recordID: String
    let scope: SyncRecordScope
    let localOwnerProfileID: LocalProfileID
    let ownerUserID: UUID?
    let householdID: UUID?
    let serverVersion: Int64?
    let updatedAt: Date
    let deletedAt: Date?
    let state: SyncRecordState
    let lastAcknowledgedAt: Date?
}

/// Content-free information that can be shown to a user or support without exposing
/// task titles, notes, habit names, or calendar data.
struct PersonalSyncInventoryReport: Equatable, Sendable {
    var taskCount = 0
    var habitCount = 0
    var habitCompletionCount = 0
    var playerProgressCount = 0
    var gameUnlockCount = 0
    var metadataCreatedCount = 0
    var metadataAlreadyPresentCount = 0

    var recordCount: Int {
        taskCount + habitCount + habitCompletionCount + playerProgressCount + gameUnlockCount
    }
}

enum PersonalSyncConflict: Equatable, Sendable {
    case incompatibleEdit(entity: SyncEntity, recordID: String)
    case editedAfterRemoteDeletion(entity: SyncEntity, recordID: String)
}

enum PersonalSyncConflictRule {
    /// Immutable completion events deduplicate by their stable UUID. Mutable records
    /// require matching server versions; deletions never silently discard an offline edit.
    static func resolution(
        entity: SyncEntity,
        recordID: String,
        baseServerVersion: Int64?,
        currentServerVersion: Int64?,
        remoteDeleted: Bool
    ) -> Result<Void, PersonalSyncConflict> {
        if entity == .habitCompletion {
            return .success(())
        }
        if remoteDeleted {
            return .failure(.editedAfterRemoteDeletion(entity: entity, recordID: recordID))
        }
        guard baseServerVersion == currentServerVersion else {
            return .failure(.incompatibleEdit(entity: entity, recordID: recordID))
        }
        return .success(())
    }
}

extension PersonalSyncConflict: Error {}

indirect enum PersonalSyncJSONValue: Codable, Equatable, Sendable {
    case object([String: PersonalSyncJSONValue])
    case array([PersonalSyncJSONValue])
    case string(String)
    case number(Double)
    case bool(Bool)
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([String: PersonalSyncJSONValue].self) { self = .object(value) }
        else if let value = try? container.decode([PersonalSyncJSONValue].self) { self = .array(value) }
        else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported personal sync JSON value")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

struct PersonalSyncServerEntityInventory: Codable, Equatable, Sendable {
    let recordCount: Int
    let tombstoneCount: Int
}

struct PersonalSyncServerInventory: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let recordCount: Int
    let tombstoneCount: Int
    let highWaterRevision: Int64
    let fingerprint: String
    let entities: [String: PersonalSyncServerEntityInventory]
}

struct PersonalSyncServerMutation: Codable, Equatable, Sendable {
    let clientMutationID: UUID
    let entity: SyncEntity
    let recordID: String
    let operation: LocalMutation.Operation
    let baseServerVersion: Int64?
    let payload: PersonalSyncJSONValue?
}

struct PersonalSyncBatch: Equatable, Sendable {
    let batchID: UUID
    let preparationID: UUID
    let schemaVersion: Int
    let mutations: [PersonalSyncServerMutation]

    init(
        batchID: UUID = UUID(),
        preparationID: UUID,
        schemaVersion: Int = 1,
        mutations: [PersonalSyncServerMutation]
    ) {
        self.batchID = batchID
        self.preparationID = preparationID
        self.schemaVersion = schemaVersion
        self.mutations = mutations
    }
}

enum PersonalSyncAcknowledgementStatus: String, Codable, Equatable, Sendable {
    case applied
    case conflict
    case rejected
}

struct PersonalSyncMutationAcknowledgement: Codable, Equatable, Sendable {
    let clientMutationID: UUID?
    let entity: SyncEntity?
    let recordID: String?
    let status: PersonalSyncAcknowledgementStatus
    let failureCode: String?
    let deduplicated: Bool?
    let serverVersion: Int64?
    let currentServerVersion: Int64?
    let serverRevision: Int64?
    let contentHash: String?
    let ordinal: Int
}

struct PersonalSyncBatchResult: Codable, Equatable, Sendable {
    let batchID: UUID
    let preparationID: UUID
    let schemaVersion: Int
    let acknowledgements: [PersonalSyncMutationAcknowledgement]
    let highWaterRevision: Int64
}

struct PersonalSyncServerChange: Codable, Equatable, Sendable {
    let revision: Int64
    let entity: SyncEntity
    let recordID: String
    let operation: LocalMutation.Operation
    let serverVersion: Int64
    let contentHash: String
    let payload: PersonalSyncJSONValue?
    let deletedAt: Date?
    let changedAt: Date
}

struct PersonalSyncChangePage: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let changes: [PersonalSyncServerChange]
    let nextRevision: Int64
    let highWaterRevision: Int64
    let hasMore: Bool
}

enum PersonalSyncDataChoice: String, Codable, CaseIterable, Sendable {
    case deviceOnly
    case uploadThisDevice
    case useExistingCloud
}

struct PersonalSyncBootstrapSelection: Codable, Equatable, Sendable {
    let choice: PersonalSyncDataChoice
    let profileID: LocalProfileID
    let accountUserID: UUID?
    let preparationID: UUID?
    let localBackupDigest: String?
    let serverFingerprint: String?
    let serverHighWaterRevision: Int64?
    let decidedAt: Date
}

enum PersonalSyncBootstrapError: LocalizedError, Equatable {
    case setupDisabled
    case signInRequired
    case safetyBackupRequired
    case serverInventoryRequired
    case cloudMustBeEmpty
    case cloudCopyRequired

    var errorDescription: String? {
        switch self {
        case .setupDisabled:
            "Personal sync setup is not available in this version of Tenora."
        case .signInRequired:
            "Sign in to a Tenora account before choosing cloud sync."
        case .safetyBackupRequired:
            "Create a successful local safety backup before choosing cloud sync."
        case .serverInventoryRequired:
            "Check the cloud copy again before saving this choice."
        case .cloudMustBeEmpty:
            "This account already has a cloud copy. Tenora will not overwrite or silently combine it."
        case .cloudCopyRequired:
            "This account does not have an existing cloud copy to use."
        }
    }
}
