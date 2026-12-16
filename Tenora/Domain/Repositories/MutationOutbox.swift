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
    /// Durably leases exact mutations before a network request. A local edit can then
    /// enqueue a successor without replacing content that may already reach the server.
    func claim(
        ids: [UUID],
        profileID: LocalProfileID,
        leaseID: UUID,
        claimedAt: Date
    ) throws -> [LocalMutation]
    /// Releases claims left by another app process, or stale claims left by a cancelled
    /// coordinator in this process. Resending is safe because mutation IDs are idempotent.
    func recoverInterruptedClaims(
        profileID: LocalProfileID,
        activeLeaseID: UUID,
        staleBefore: Date
    ) throws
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
    case claimUnavailable
    case recordBlocked
}

extension MutationOutbox {
    func ready(profileID: LocalProfileID, now: Date, limit: Int) throws -> [LocalMutation] {
        Array(try pending(profileID: profileID).filter {
            ($0.state == .pending || $0.state == .retryScheduled)
                && ($0.nextAttemptAt == nil || $0.nextAttemptAt! <= now)
        }.prefix(max(0, limit)))
    }
}
