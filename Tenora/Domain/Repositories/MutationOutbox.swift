import Foundation

@MainActor
protocol MutationOutbox: AnyObject {
    func enqueue(_ mutation: LocalMutation) throws
    /// Stages a mutation for the caller's surrounding local transaction.
    /// Implementations that cannot participate in that transaction must throw instead
    /// of silently persisting a separate queue.
    func stage(_ mutation: LocalMutation) throws
    func pending(profileID: LocalProfileID) throws -> [LocalMutation]
    func ready(profileID: LocalProfileID, now: Date, limit: Int) throws -> [LocalMutation]
    func recordAttempt(
        ids: Set<UUID>,
        profileID: LocalProfileID,
        attemptedAt: Date,
        outcome: LocalMutationAttemptOutcome
    ) throws
    func remove(ids: Set<UUID>, profileID: LocalProfileID) throws
    func removeAll(profileID: LocalProfileID) throws
}

enum MutationOutboxError: Error, Equatable {
    case transactionalStagingUnavailable
}

extension MutationOutbox {
    func ready(profileID: LocalProfileID, now: Date, limit: Int) throws -> [LocalMutation] {
        Array(try pending(profileID: profileID).filter {
            $0.state != .blocked && ($0.nextAttemptAt == nil || $0.nextAttemptAt! <= now)
        }.prefix(max(0, limit)))
    }
}
