import Foundation
import SwiftData

/// The production Phase 4 journal. `stage` participates in the caller's SwiftData save,
/// keeping content, metadata, and its mutation envelope crash-consistent.
@MainActor
final class SwiftDataMutationOutbox: MutationOutbox {
    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func stage(_ mutation: LocalMutation) throws {
        let id = mutation.id
        let duplicateDescriptor = FetchDescriptor<StoredLocalMutation>(predicate: #Predicate { $0.id == id })
        guard try modelContext.fetch(duplicateDescriptor).isEmpty else { return }

        let staged = try mutationWithCurrentBaseVersion(mutation)
        let profile = staged.profileID.rawValue
        let entity = staged.entity.rawValue
        let recordID = staged.recordID
        let existing = try modelContext.fetch(FetchDescriptor<StoredLocalMutation>(
            predicate: #Predicate {
                $0.profileIDValue == profile
                    && $0.entityValue == entity
                    && $0.recordID == recordID
            }
        ))

        if existing.contains(where: { $0.stateValue == LocalMutation.State.blocked.rawValue }) {
            throw MutationOutboxError.recordBlocked
        }

        if (staged.entity == .habitCompletion || staged.entity == .gameUnlock),
           existing.compactMap(\.domainModel).contains(where: {
               $0.operation == staged.operation
                   && $0.payload == staged.payload
                   && $0.baseServerVersion == staged.baseServerVersion
           }) {
            return
        }

        // Only acknowledged records have a server version. Before first sync, the
        // canonical snapshot stager owns compaction and must retain its base-zero ID.
        if staged.baseServerVersion != nil {
            let replaceable = existing.filter { item in
                item.stateValue == LocalMutation.State.pending.rawValue
                    && item.attemptCount == 0
                    && item.lastAttemptAt == nil
                    && item.baseServerVersion != 0
            }
            replaceable.forEach(modelContext.delete)
        }
        modelContext.insert(StoredLocalMutation(mutation: staged))
    }

    func enqueue(_ mutation: LocalMutation) throws {
        try stage(mutation)
        try modelContext.save()
    }

    func pending(profileID: LocalProfileID) throws -> [LocalMutation] {
        let profile = profileID.rawValue
        let descriptor = FetchDescriptor<StoredLocalMutation>(
            predicate: #Predicate { $0.profileIDValue == profile },
            sortBy: [SortDescriptor(\.createdAt)]
        )
        return try modelContext.fetch(descriptor).compactMap(\.domainModel).sorted(by: mutationSort)
    }

    func claim(
        ids: [UUID],
        profileID: LocalProfileID,
        leaseID: UUID,
        claimedAt: Date
    ) throws -> [LocalMutation] {
        guard Set(ids).count == ids.count else { throw MutationOutboxError.claimUnavailable }
        let profile = profileID.rawValue
        let records = try modelContext.fetch(FetchDescriptor<StoredLocalMutation>(
            predicate: #Predicate { $0.profileIDValue == profile }
        ))
        let byID = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
        let selected = try ids.map { id -> StoredLocalMutation in
            guard let item = byID[id],
                  item.stateValue == LocalMutation.State.pending.rawValue
                    || item.stateValue == LocalMutation.State.retryScheduled.rawValue,
                  item.nextAttemptAt == nil || item.nextAttemptAt! <= claimedAt else {
                throw MutationOutboxError.claimUnavailable
            }
            return item
        }
        guard selected.allSatisfy({ $0.domainModel != nil }) else {
            throw MutationOutboxError.claimUnavailable
        }
        for item in selected {
            item.stateValue = LocalMutation.State.uploading.rawValue
            item.lastAttemptAt = claimedAt
            item.nextAttemptAt = nil
            item.lastFailureCode = MutationUploadLease.marker(for: leaseID)
        }
        try modelContext.save()
        return selected.compactMap(\.domainModel)
    }

    func recoverInterruptedClaims(
        profileID: LocalProfileID,
        activeLeaseID: UUID,
        staleBefore: Date
    ) throws {
        let profile = profileID.rawValue
        let activeMarker = MutationUploadLease.marker(for: activeLeaseID)
        let records = try modelContext.fetch(FetchDescriptor<StoredLocalMutation>(
            predicate: #Predicate { $0.profileIDValue == profile }
        ))
        var changed = false
        for item in records where item.stateValue == LocalMutation.State.uploading.rawValue {
            let belongsToActiveProcess = item.lastFailureCode == activeMarker
            let isStale = item.lastAttemptAt.map { $0 <= staleBefore } ?? true
            guard !belongsToActiveProcess || isStale else { continue }
            item.stateValue = LocalMutation.State.pending.rawValue
            item.lastAttemptAt = nil
            item.nextAttemptAt = nil
            item.lastFailureCode = nil
            changed = true
        }
        if changed { try modelContext.save() }
    }

    func recordAttempt(
        ids: Set<UUID>,
        profileID: LocalProfileID,
        attemptedAt: Date,
        outcome: LocalMutationAttemptOutcome
    ) throws {
        let profile = profileID.rawValue
        let records = try modelContext.fetch(FetchDescriptor<StoredLocalMutation>(
            predicate: #Predicate { $0.profileIDValue == profile }
        ))
        for record in records where ids.contains(record.id) {
            record.attemptCount += 1
            record.lastAttemptAt = attemptedAt
            switch outcome {
            case .retryable(let code):
                record.stateValue = LocalMutation.State.retryScheduled.rawValue
                record.nextAttemptAt = MutationRetryPolicy.nextAttemptDate(
                    attemptCount: record.attemptCount,
                    attemptedAt: attemptedAt
                )
                record.lastFailureCode = code
            case .blocked(let code):
                record.stateValue = LocalMutation.State.blocked.rawValue
                record.nextAttemptAt = nil
                record.lastFailureCode = code
            }
        }
        try modelContext.save()
    }

    func remove(ids: Set<UUID>, profileID: LocalProfileID) throws {
        let profile = profileID.rawValue
        let records = try modelContext.fetch(FetchDescriptor<StoredLocalMutation>(
            predicate: #Predicate { $0.profileIDValue == profile }
        ))
        for record in records where ids.contains(record.id) { modelContext.delete(record) }
        try modelContext.save()
    }

    func removeAll(profileID: LocalProfileID) throws {
        let profile = profileID.rawValue
        let records = try modelContext.fetch(FetchDescriptor<StoredLocalMutation>(
            predicate: #Predicate { $0.profileIDValue == profile }
        ))
        records.forEach(modelContext.delete)
        try modelContext.save()
    }

    private func mutationWithCurrentBaseVersion(_ mutation: LocalMutation) throws -> LocalMutation {
        guard mutation.baseServerVersion == nil,
              let entity = SyncEntity(rawValue: mutation.entity.rawValue) else {
            return mutation
        }
        let key = StoredSyncMetadata.key(entity: entity, recordID: mutation.recordID)
        let metadata = try modelContext.fetch(FetchDescriptor<StoredSyncMetadata>(
            predicate: #Predicate { $0.key == key }
        ))
        guard metadata.count == 1, let serverVersion = metadata.first?.serverVersion else {
            return mutation
        }
        return mutation.rebased(to: serverVersion)
    }

    private func mutationSort(_ lhs: LocalMutation, _ rhs: LocalMutation) -> Bool {
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}
