import CryptoKit
import Foundation
import SwiftData

struct PersonalSyncEntityReconciliation: Codable, Equatable, Sendable, Identifiable {
    let entity: SyncEntity
    let contentCount: Int
    let metadataCount: Int
    let tombstoneCount: Int
    let missingMetadataCount: Int
    let orphanedLiveMetadataCount: Int
    let profileMismatchCount: Int
    let scopeMismatchCount: Int
    let identifierDigest: String
    let contentDigest: String
    let metadataDigest: String

    var id: SyncEntity { entity }
}

struct PersonalSyncJournalReconciliation: Codable, Equatable, Sendable {
    let mutationCount: Int
    let pendingCount: Int
    let retryScheduledCount: Int
    let blockedCount: Int
    let invalidEntryCount: Int
    let identifierDigest: String
    let mutationDigest: String
}

enum PersonalSyncReconciliationIssue: String, Codable, Equatable, Sendable {
    case duplicateContentIdentifiers
    case missingMetadata
    case orphanedLiveMetadata
    case profileMismatch
    case scopeMismatch
    case invalidMetadata
    case invalidJournalEntry
}

/// A support-safe report: it contains counts and one-way digests, never record content
/// or raw record identifiers.
struct PersonalSyncReconciliationReport: Codable, Equatable, Sendable {
    static let format = "com.tenora.personal-sync-reconciliation"
    static let currentVersion = 1

    let format: String
    let version: Int
    let preparationID: UUID
    let preparedAt: Date
    let profileFingerprint: String
    let backupFilename: String
    let backupByteCount: Int
    let backupDigest: String
    let entities: [PersonalSyncEntityReconciliation]
    let transitionPlanCount: Int
    let transitionPlanIdentifierDigest: String
    let transitionPlanContentDigest: String
    let journal: PersonalSyncJournalReconciliation
    let issues: [PersonalSyncReconciliationIssue]

    var isReady: Bool { issues.isEmpty && backupByteCount > 0 }
    var contentRecordCount: Int { entities.reduce(0) { $0 + $1.contentCount } }
    var metadataRecordCount: Int { entities.reduce(0) { $0 + $1.metadataCount } }
}

struct PersonalSyncPreparationArtifacts: Equatable, Sendable {
    let backupURL: URL
    let reportURL: URL
    let report: PersonalSyncReconciliationReport
}

enum PersonalSyncAutomaticSetupDecision: Equatable, Sendable {
    case uploadDevice
    case adoptCloudAutomatically
    case resolveCompetingCopies
}

enum PersonalSyncBootstrapPlanner {
    static func automaticDecision(
        localRecordCount: Int,
        serverInventory: PersonalSyncServerInventory
    ) -> PersonalSyncAutomaticSetupDecision {
        if serverInventory.recordCount == 0 {
            return .uploadDevice
        }
        if localRecordCount == 0 {
            return .adoptCloudAutomatically
        }
        return .resolveCompetingCopies
    }

    static func selection(
        choice: PersonalSyncDataChoice,
        profileID: LocalProfileID,
        accountUserID: UUID?,
        localReport: PersonalSyncReconciliationReport?,
        serverInventory: PersonalSyncServerInventory?,
        now: Date = Date()
    ) throws -> PersonalSyncBootstrapSelection {
        if choice == .deviceOnly {
            return PersonalSyncBootstrapSelection(
                choice: choice,
                profileID: profileID,
                accountUserID: nil,
                preparationID: nil,
                localBackupDigest: nil,
                serverFingerprint: nil,
                serverHighWaterRevision: nil,
                decidedAt: now
            )
        }

        guard let accountUserID else { throw PersonalSyncBootstrapError.signInRequired }
        guard let localReport, localReport.isReady else {
            throw PersonalSyncBootstrapError.safetyBackupRequired
        }
        guard let serverInventory else {
            throw PersonalSyncBootstrapError.serverInventoryRequired
        }

        switch choice {
        case .deviceOnly:
            preconditionFailure("Device-only selections return before cloud validation")
        case .uploadThisDevice:
            guard serverInventory.recordCount == 0 else {
                throw PersonalSyncBootstrapError.cloudMustBeEmpty
            }
        case .useExistingCloud:
            guard serverInventory.recordCount > 0 else {
                throw PersonalSyncBootstrapError.cloudCopyRequired
            }
        }

        return PersonalSyncBootstrapSelection(
            choice: choice,
            profileID: profileID,
            accountUserID: accountUserID,
            preparationID: localReport.preparationID,
            localBackupDigest: localReport.backupDigest,
            serverFingerprint: serverInventory.fingerprint,
            serverHighWaterRevision: serverInventory.highWaterRevision,
            decidedAt: now
        )
    }

    static func isCurrent(
        _ selection: PersonalSyncBootstrapSelection,
        profileID: LocalProfileID,
        accountUserID: UUID?,
        localReport: PersonalSyncReconciliationReport?,
        serverInventory: PersonalSyncServerInventory?
    ) -> Bool {
        guard selection.profileID == profileID else { return false }
        if selection.choice == .deviceOnly { return true }
        guard let localReport, localReport.isReady, let serverInventory else { return false }
        return selection.accountUserID == accountUserID
            && selection.preparationID == localReport.preparationID
            && selection.localBackupDigest == localReport.backupDigest
            && selection.serverFingerprint == serverInventory.fingerprint
            && selection.serverHighWaterRevision == serverInventory.highWaterRevision
    }
}

@MainActor
final class UserDefaultsPersonalSyncBootstrapRepository {
    private let profileID: LocalProfileID
    private let defaults: UserDefaults

    init(profileID: LocalProfileID, defaults: UserDefaults = .standard) {
        self.profileID = profileID
        self.defaults = defaults
    }

    func selection() -> PersonalSyncBootstrapSelection? {
        guard let data = defaults.data(forKey: storageKey) else { return nil }
        return try? decoder.decode(PersonalSyncBootstrapSelection.self, from: data)
    }

    func save(_ selection: PersonalSyncBootstrapSelection) throws {
        guard selection.profileID == profileID else {
            throw PersonalSyncBootstrapRepositoryError.profileMismatch
        }
        defaults.set(try encoder.encode(selection), forKey: storageKey)
    }

    func clear() {
        defaults.removeObject(forKey: storageKey)
    }

    private var storageKey: String {
        "profile.\(profileID.storageComponent).personal-sync-bootstrap.v1"
    }

    private var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }

    private var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }
}

enum PersonalSyncBootstrapRepositoryError: LocalizedError, Equatable {
    case profileMismatch

    var errorDescription: String? {
        "Tenora would not save a sync choice for a different local profile."
    }
}

enum PersonalSyncBootstrapSessionPhase: String, Codable, Equatable, Sendable {
    case uploading
    case awaitingDownload
    case downloading
    case blocked
    case complete
}

/// Content-free durable progress for one evidence-bound source-of-truth transition.
/// Mutation IDs are opaque idempotency keys, not record IDs or user content.
struct PersonalSyncBootstrapSession: Codable, Equatable, Sendable {
    static let schemaVersion = 1

    let schemaVersion: Int
    let sessionID: UUID
    let profileID: LocalProfileID
    let accountUserID: UUID
    let choice: PersonalSyncDataChoice
    let preparationID: UUID
    let backupDigest: String
    let initialServerFingerprint: String
    let initialServerHighWaterRevision: Int64
    let mutationIdentifierDigest: String
    let mutationIDs: [UUID]
    let confirmedMutationCount: Int
    let blockedMutationCount: Int
    let lastServerHighWaterRevision: Int64
    let phase: PersonalSyncBootstrapSessionPhase
    let startedAt: Date
    let updatedAt: Date

    var mutationCount: Int { mutationIDs.count }

    func isBound(to selection: PersonalSyncBootstrapSelection) -> Bool {
        selection.choice == choice
            && selection.profileID == profileID
            && selection.accountUserID == accountUserID
            && selection.preparationID == preparationID
            && selection.localBackupDigest == backupDigest
            && selection.serverFingerprint == initialServerFingerprint
            && selection.serverHighWaterRevision == initialServerHighWaterRevision
    }

    func updating(
        confirmedMutationCount: Int? = nil,
        blockedMutationCount: Int? = nil,
        lastServerHighWaterRevision: Int64? = nil,
        phase: PersonalSyncBootstrapSessionPhase? = nil,
        at date: Date
    ) -> PersonalSyncBootstrapSession {
        PersonalSyncBootstrapSession(
            schemaVersion: schemaVersion,
            sessionID: sessionID,
            profileID: profileID,
            accountUserID: accountUserID,
            choice: choice,
            preparationID: preparationID,
            backupDigest: backupDigest,
            initialServerFingerprint: initialServerFingerprint,
            initialServerHighWaterRevision: initialServerHighWaterRevision,
            mutationIdentifierDigest: mutationIdentifierDigest,
            mutationIDs: mutationIDs,
            confirmedMutationCount: confirmedMutationCount ?? self.confirmedMutationCount,
            blockedMutationCount: blockedMutationCount ?? self.blockedMutationCount,
            lastServerHighWaterRevision: lastServerHighWaterRevision ?? self.lastServerHighWaterRevision,
            phase: phase ?? self.phase,
            startedAt: startedAt,
            updatedAt: date
        )
    }
}

@MainActor
protocol PersonalSyncBootstrapSessionRepository: AnyObject {
    func load(accountUserID: UUID) throws -> PersonalSyncBootstrapSession?
    func save(_ session: PersonalSyncBootstrapSession) throws
    func clear()
}

enum PersonalSyncBootstrapSessionRepositoryError: Error, Equatable {
    case corruptState
    case unsupportedSchema
    case profileMismatch
    case accountMismatch
    case invalidSession
    case sessionIdentityChanged
    case progressRegressed
    case invalidPhaseTransition
}

@MainActor
final class UserDefaultsPersonalSyncBootstrapSessionRepository: PersonalSyncBootstrapSessionRepository {
    private let profileID: LocalProfileID
    private let defaults: UserDefaults

    init(profileID: LocalProfileID, defaults: UserDefaults = .standard) {
        self.profileID = profileID
        self.defaults = defaults
    }

    func load(accountUserID: UUID) throws -> PersonalSyncBootstrapSession? {
        guard let data = defaults.data(forKey: storageKey) else { return nil }
        guard let session = try? decoder.decode(PersonalSyncBootstrapSession.self, from: data) else {
            throw PersonalSyncBootstrapSessionRepositoryError.corruptState
        }
        try validate(session)
        guard session.accountUserID == accountUserID else {
            throw PersonalSyncBootstrapSessionRepositoryError.accountMismatch
        }
        return session
    }

    func save(_ incoming: PersonalSyncBootstrapSession) throws {
        try validate(incoming)
        // Compare the same persisted representation on both sides. Encoding dates
        // in milliseconds can shift an in-memory Date by a floating-point ULP.
        let data = try encoder.encode(incoming)
        let session = try decoder.decode(PersonalSyncBootstrapSession.self, from: data)
        try validate(session)
        if let current = try load(accountUserID: session.accountUserID) {
            guard current.sessionID == session.sessionID,
                  current.accountUserID == session.accountUserID,
                  current.choice == session.choice,
                  current.preparationID == session.preparationID,
                  current.backupDigest == session.backupDigest,
                  current.initialServerFingerprint == session.initialServerFingerprint,
                  current.initialServerHighWaterRevision == session.initialServerHighWaterRevision,
                  current.mutationIdentifierDigest == session.mutationIdentifierDigest,
                  current.mutationIDs == session.mutationIDs,
                  current.startedAt == session.startedAt else {
                throw PersonalSyncBootstrapSessionRepositoryError.sessionIdentityChanged
            }
            guard session.confirmedMutationCount >= current.confirmedMutationCount,
                  session.lastServerHighWaterRevision >= current.lastServerHighWaterRevision,
                  session.updatedAt.addingTimeInterval(0.001) >= current.updatedAt else {
                throw PersonalSyncBootstrapSessionRepositoryError.progressRegressed
            }
            guard Self.allows(from: current.phase, to: session.phase) else {
                throw PersonalSyncBootstrapSessionRepositoryError.invalidPhaseTransition
            }
        }
        defaults.set(data, forKey: storageKey)
    }

    func clear() {
        defaults.removeObject(forKey: storageKey)
    }

    private func validate(_ session: PersonalSyncBootstrapSession) throws {
        guard session.schemaVersion == PersonalSyncBootstrapSession.schemaVersion else {
            throw PersonalSyncBootstrapSessionRepositoryError.unsupportedSchema
        }
        guard session.profileID == profileID else {
            throw PersonalSyncBootstrapSessionRepositoryError.profileMismatch
        }
        guard session.choice == .uploadThisDevice,
              !session.backupDigest.isEmpty,
              !session.initialServerFingerprint.isEmpty,
              !session.mutationIdentifierDigest.isEmpty,
              session.initialServerHighWaterRevision >= 0,
              session.lastServerHighWaterRevision >= session.initialServerHighWaterRevision,
              Set(session.mutationIDs).count == session.mutationIDs.count,
              session.confirmedMutationCount >= 0,
              session.confirmedMutationCount <= session.mutationCount,
              session.blockedMutationCount >= 0,
              session.blockedMutationCount <= session.mutationCount - session.confirmedMutationCount,
              session.updatedAt >= session.startedAt else {
            throw PersonalSyncBootstrapSessionRepositoryError.invalidSession
        }
        if session.phase == .complete,
           (session.confirmedMutationCount != session.mutationCount || session.blockedMutationCount != 0) {
            throw PersonalSyncBootstrapSessionRepositoryError.invalidSession
        }
    }

    private static func allows(
        from current: PersonalSyncBootstrapSessionPhase,
        to next: PersonalSyncBootstrapSessionPhase
    ) -> Bool {
        switch current {
        case .uploading:
            [.uploading, .awaitingDownload, .blocked].contains(next)
        case .awaitingDownload:
            [.awaitingDownload, .downloading, .complete, .blocked].contains(next)
        case .downloading:
            [.downloading, .complete, .blocked].contains(next)
        case .blocked:
            next == .blocked
        case .complete:
            next == .complete
        }
    }

    private var storageKey: String {
        "profile.\(profileID.storageComponent).personal-sync-bootstrap-session.v1"
    }

    private var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }

    private var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }
}

enum PersonalSyncBootstrapSessionError: Error, Equatable {
    case unsupportedChoice
    case invalidSelection
    case existingSessionMismatch
}

@MainActor
final class PersonalSyncBootstrapSessionService {
    private let stager: PersonalSyncFirstCopyStager
    private let repository: PersonalSyncBootstrapSessionRepository
    private let makeSessionID: () -> UUID

    init(
        stager: PersonalSyncFirstCopyStager,
        repository: PersonalSyncBootstrapSessionRepository,
        makeSessionID: @escaping () -> UUID = UUID.init
    ) {
        self.stager = stager
        self.repository = repository
        self.makeSessionID = makeSessionID
    }

    func beginUpload(
        selection: PersonalSyncBootstrapSelection,
        report: PersonalSyncReconciliationReport,
        serverInventory: PersonalSyncServerInventory,
        profileID: LocalProfileID,
        accountUserID: UUID,
        now: Date = Date()
    ) throws -> PersonalSyncBootstrapSession {
        guard selection.choice == .uploadThisDevice else {
            throw PersonalSyncBootstrapSessionError.unsupportedChoice
        }
        if let existing = try repository.load(accountUserID: accountUserID) {
            guard existing.isBound(to: selection) else {
                throw PersonalSyncBootstrapSessionError.existingSessionMismatch
            }
            return existing
        }
        guard PersonalSyncBootstrapPlanner.isCurrent(
            selection,
            profileID: profileID,
            accountUserID: accountUserID,
            localReport: report,
            serverInventory: serverInventory
        ) else {
            throw PersonalSyncBootstrapSessionError.invalidSelection
        }
        let staging = try stager.stage(report: report, profileID: profileID)
        guard let preparationID = selection.preparationID,
              let backupDigest = selection.localBackupDigest,
              let fingerprint = selection.serverFingerprint,
              let highWaterRevision = selection.serverHighWaterRevision else {
            throw PersonalSyncBootstrapSessionError.invalidSelection
        }
        let session = PersonalSyncBootstrapSession(
            schemaVersion: PersonalSyncBootstrapSession.schemaVersion,
            sessionID: makeSessionID(),
            profileID: profileID,
            accountUserID: accountUserID,
            choice: .uploadThisDevice,
            preparationID: preparationID,
            backupDigest: backupDigest,
            initialServerFingerprint: fingerprint,
            initialServerHighWaterRevision: highWaterRevision,
            mutationIdentifierDigest: staging.mutationIdentifierDigest,
            mutationIDs: staging.mutationIDs,
            confirmedMutationCount: 0,
            blockedMutationCount: 0,
            lastServerHighWaterRevision: highWaterRevision,
            phase: staging.mutationCount == 0 ? .awaitingDownload : .uploading,
            startedAt: now,
            updatedAt: now
        )
        try repository.save(session)
        return session
    }
}

enum PersonalSyncPreparationError: LocalizedError, Equatable {
    case backupVerificationFailed
    case unsupportedReport

    var errorDescription: String? {
        switch self {
        case .backupVerificationFailed:
            "Tenora could not verify the local safety backup. Nothing was uploaded."
        case .unsupportedReport:
            "That sync safety report was created by an unsupported version of Tenora."
        }
    }
}

/// Produces the mandatory local safety artifacts immediately before the first sync setup.
/// This type has no network dependency and cannot enable personal sync by itself.
@MainActor
enum PersonalSyncPreparationService {
    private static let backupFilename = "Pre-Upload Backup.json"
    private static let reportFilename = "Reconciliation Report.json"

    static func prepare(
        context: ModelContext,
        transitionPlans: [TransitionPlan],
        profileID: LocalProfileID,
        defaults: UserDefaults = .standard,
        bundle: Bundle = .main,
        now: Date = Date(),
        directory: URL? = nil
    ) throws -> PersonalSyncPreparationArtifacts {
        let artifactDirectory = try resolvedDirectory(profileID: profileID, override: directory)
        try FileManager.default.createDirectory(at: artifactDirectory, withIntermediateDirectories: true)

        let backup = try TenoraDataArchive.make(
            context: context,
            transitionPlans: transitionPlans,
            defaults: defaults,
            bundle: bundle,
            now: now,
            savedArchive: try SavedCaptureRepository(profileID: profileID).archive()
        )
        _ = try TenoraDataArchive.decode(backup)

        let backupURL = artifactDirectory.appending(path: backupFilename)
        try backup.write(to: backupURL, options: [.atomic])
        let persistedBackup = try Data(contentsOf: backupURL)
        guard persistedBackup == backup else { throw PersonalSyncPreparationError.backupVerificationFailed }
        let payload = try TenoraDataArchive.decode(persistedBackup)

        let report = try makeReport(
            payload: payload,
            backup: persistedBackup,
            backupFilename: backupFilename,
            context: context,
            profileID: profileID,
            now: now
        )
        let reportURL = artifactDirectory.appending(path: reportFilename)
        try reportEncoder().encode(report).write(to: reportURL, options: [.atomic])

        return PersonalSyncPreparationArtifacts(
            backupURL: backupURL,
            reportURL: reportURL,
            report: report
        )
    }

    static func latestReport(
        profileID: LocalProfileID,
        directory: URL? = nil
    ) throws -> PersonalSyncReconciliationReport? {
        let url = try resolvedDirectory(profileID: profileID, override: directory)
            .appending(path: reportFilename)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let report = try reportDecoder().decode(
            PersonalSyncReconciliationReport.self,
            from: Data(contentsOf: url)
        )
        guard report.format == PersonalSyncReconciliationReport.format,
              report.version == PersonalSyncReconciliationReport.currentVersion else {
            throw PersonalSyncPreparationError.unsupportedReport
        }
        return report
    }

    static func removeArtifacts(
        profileID: LocalProfileID,
        directory: URL? = nil
    ) throws {
        let artifactDirectory = try resolvedDirectory(profileID: profileID, override: directory)
        for filename in [backupFilename, reportFilename] {
            let url = artifactDirectory.appending(path: filename)
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
    }

    /// Reopens and verifies the exact safety backup named by a reconciliation report.
    /// A cloud replacement must pass this check before it may mutate local content.
    static func verifySafetyBackup(
        _ report: PersonalSyncReconciliationReport,
        profileID: LocalProfileID,
        directory: URL? = nil
    ) throws {
        guard report.format == PersonalSyncReconciliationReport.format,
              report.version == PersonalSyncReconciliationReport.currentVersion,
              report.isReady,
              report.backupFilename == backupFilename else {
            throw PersonalSyncPreparationError.unsupportedReport
        }
        let url = try resolvedDirectory(profileID: profileID, override: directory)
            .appending(path: backupFilename)
        guard let backup = try? Data(contentsOf: url) else {
            throw PersonalSyncPreparationError.backupVerificationFailed
        }
        guard backup.count == report.backupByteCount,
              digest(data: backup) == report.backupDigest else {
            throw PersonalSyncPreparationError.backupVerificationFailed
        }
        do {
            _ = try TenoraDataArchive.decode(backup)
        } catch {
            throw PersonalSyncPreparationError.backupVerificationFailed
        }
    }

    /// Confirms that the record content still matches the safety backup used to create
    /// the report. Journal state may legitimately change when a canonical first copy is
    /// staged, but changed user content requires a fresh backup and decision.
    static func contentEvidenceMatches(
        _ report: PersonalSyncReconciliationReport,
        context: ModelContext
    ) throws -> Bool {
        let evidence = Dictionary(grouping: report.entities, by: \.entity)
        guard evidence.count == SyncEntity.allCases.count,
              evidence.values.allSatisfy({ $0.count == 1 }) else { return false }

        let content: [SyncEntity: [ContentRecord]] = [
            .task: try context.fetch(FetchDescriptor<StoredTask>()).map {
                ContentRecord(id: $0.id.uuidString, contentDigest: try digest(encodable: $0.domainModel))
            },
            .habit: try context.fetch(FetchDescriptor<StoredHabit>()).map {
                ContentRecord(id: $0.id.uuidString, contentDigest: try digest(encodable: $0.domainModel))
            },
            .habitCompletion: try context.fetch(FetchDescriptor<StoredHabitCompletion>()).map {
                ContentRecord(id: $0.id.uuidString, contentDigest: try digest(encodable: $0.domainModel))
            },
            .playerProgress: try context.fetch(FetchDescriptor<StoredPlayerProgress>()).map {
                ContentRecord(id: $0.recordID, contentDigest: try digest(encodable: PlayerProgressBackup($0)))
            },
            .gameUnlock: try context.fetch(FetchDescriptor<StoredGameUnlock>()).map {
                ContentRecord(id: $0.id, contentDigest: try digest(encodable: GameUnlockBackup($0)))
            }
        ]

        return SyncEntity.allCases.allSatisfy { entity in
            guard let expected = evidence[entity]?.first else { return false }
            let records = content[entity] ?? []
            return expected.contentCount == records.count
                && expected.identifierDigest == digest(strings: records.map(\.id))
                && expected.contentDigest == digest(strings: records.map { "\($0.id)|\($0.contentDigest)" })
        }
    }

    private static func makeReport(
        payload: TenoraBackupPayload,
        backup: Data,
        backupFilename: String,
        context: ModelContext,
        profileID: LocalProfileID,
        now: Date
    ) throws -> PersonalSyncReconciliationReport {
        let storedMetadata = try context.fetch(FetchDescriptor<StoredSyncMetadata>())
        let metadata = storedMetadata.compactMap(\.domainModel)
        let invalidMetadataCount = storedMetadata.count - metadata.count
        let content = try contentRecords(payload: payload)
        var issues = Set<PersonalSyncReconciliationIssue>()

        let entityReports = try SyncEntity.allCases.map { entity in
            let records = content[entity] ?? []
            let ids = records.map(\.id)
            if Set(ids).count != ids.count { issues.insert(.duplicateContentIdentifiers) }

            let entityMetadata = metadata.filter { $0.entity == entity }
            let liveIDs = Set(ids)
            let metadataByID = Dictionary(grouping: entityMetadata, by: \.recordID)
            let missing = liveIDs.filter { metadataByID[$0]?.isEmpty != false }.count
            let orphaned = entityMetadata.filter {
                $0.deletedAt == nil && !liveIDs.contains($0.recordID)
            }.count
            let profileMismatches = entityMetadata.filter {
                $0.localOwnerProfileID != profileID
            }.count
            let scopeMismatches = entityMetadata.filter {
                $0.scope != .personal || $0.householdID != nil
            }.count

            if missing > 0 { issues.insert(.missingMetadata) }
            if orphaned > 0 { issues.insert(.orphanedLiveMetadata) }
            if profileMismatches > 0 { issues.insert(.profileMismatch) }
            if scopeMismatches > 0 { issues.insert(.scopeMismatch) }

            return PersonalSyncEntityReconciliation(
                entity: entity,
                contentCount: records.count,
                metadataCount: entityMetadata.count,
                tombstoneCount: entityMetadata.filter { $0.deletedAt != nil }.count,
                missingMetadataCount: missing,
                orphanedLiveMetadataCount: orphaned,
                profileMismatchCount: profileMismatches,
                scopeMismatchCount: scopeMismatches,
                identifierDigest: digest(strings: ids),
                contentDigest: digest(strings: records.map { "\($0.id)|\($0.contentDigest)" }),
                metadataDigest: try digest(encodable: entityMetadata.sorted(by: metadataSort))
            )
        }

        if invalidMetadataCount > 0 { issues.insert(.invalidMetadata) }

        let storedMutations = try context.fetch(FetchDescriptor<StoredLocalMutation>())
            .filter { $0.profileIDValue == profileID.rawValue }
        let mutations = storedMutations.compactMap(\.domainModel)
        let invalidMutationCount = storedMutations.count - mutations.count
        if invalidMutationCount > 0 { issues.insert(.invalidJournalEntry) }
        let sortedMutations = mutations.sorted { $0.id.uuidString < $1.id.uuidString }
        let journal = PersonalSyncJournalReconciliation(
            mutationCount: sortedMutations.count,
            pendingCount: sortedMutations.filter { $0.state == .pending }.count,
            retryScheduledCount: sortedMutations.filter { $0.state == .retryScheduled }.count,
            blockedCount: sortedMutations.filter { $0.state == .blocked }.count,
            invalidEntryCount: invalidMutationCount,
            identifierDigest: digest(strings: sortedMutations.map { $0.id.uuidString.lowercased() }),
            mutationDigest: try digest(encodable: sortedMutations)
        )

        let transitions = payload.transitionPlans.sorted { $0.id < $1.id }
        return PersonalSyncReconciliationReport(
            format: PersonalSyncReconciliationReport.format,
            version: PersonalSyncReconciliationReport.currentVersion,
            preparationID: UUID(),
            preparedAt: now,
            profileFingerprint: digest(strings: [profileID.rawValue]),
            backupFilename: backupFilename,
            backupByteCount: backup.count,
            backupDigest: digest(data: backup),
            entities: entityReports,
            transitionPlanCount: transitions.count,
            transitionPlanIdentifierDigest: digest(strings: transitions.map(\.id)),
            transitionPlanContentDigest: try digest(encodable: transitions),
            journal: journal,
            issues: issues.sorted { $0.rawValue < $1.rawValue }
        )
    }

    private struct ContentRecord {
        let id: String
        let contentDigest: String
    }

    private static func contentRecords(payload: TenoraBackupPayload) throws -> [SyncEntity: [ContentRecord]] {
        [
            .task: try payload.tasks.map {
                ContentRecord(id: $0.id.uuidString, contentDigest: try digest(encodable: $0))
            },
            .habit: try payload.habits.map {
                ContentRecord(id: $0.id.uuidString, contentDigest: try digest(encodable: $0))
            },
            .habitCompletion: try payload.habitCompletions.map {
                ContentRecord(id: $0.id.uuidString, contentDigest: try digest(encodable: $0))
            },
            .playerProgress: try payload.playerProgress.map {
                ContentRecord(id: $0.recordID, contentDigest: try digest(encodable: $0))
            },
            .gameUnlock: try payload.gameUnlocks.map {
                ContentRecord(id: $0.id, contentDigest: try digest(encodable: $0))
            }
        ]
    }

    private static func metadataSort(_ lhs: PersonalSyncMetadata, _ rhs: PersonalSyncMetadata) -> Bool {
        lhs.recordID < rhs.recordID
    }

    private static func digest<T: Encodable>(encodable value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        let encoded = try encoder.encode(value)
        let json = try JSONSerialization.jsonObject(with: encoded, options: [.fragmentsAllowed])
        let canonical = try canonicalJSON(json)
        return digest(data: try JSONSerialization.data(
            withJSONObject: canonical,
            options: [.sortedKeys, .fragmentsAllowed]
        ))
    }

    /// Set-backed model fields can encode in any array order. Sorting canonicalized JSON
    /// arrays makes the reconciliation fingerprint stable across launches and devices.
    private static func canonicalJSON(_ value: Any) throws -> Any {
        if let dictionary = value as? [String: Any] {
            return try dictionary.mapValues(canonicalJSON)
        }
        if let array = value as? [Any] {
            return try array.map(canonicalJSON).sorted {
                let lhs = try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys, .fragmentsAllowed])
                let rhs = try JSONSerialization.data(withJSONObject: $1, options: [.sortedKeys, .fragmentsAllowed])
                return lhs.lexicographicallyPrecedes(rhs)
            }
        }
        return value
    }

    private static func digest(strings: [String]) -> String {
        digest(data: Data(strings.sorted().joined(separator: "\u{1f}").utf8))
    }

    private static func digest(data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func resolvedDirectory(profileID: LocalProfileID, override: URL?) throws -> URL {
        if let override { return override }
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return support
            .appending(path: "Tenora Sync Safety", directoryHint: .isDirectory)
            .appending(path: profileID.storageComponent, directoryHint: .isDirectory)
    }

    private static func reportEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }

    private static func reportDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }
}

// MARK: - Backup-gated cloud replacement foundation

enum PersonalSyncCloudReplacementPhase: String, Codable, Equatable, Sendable {
    case confirmed
    case applying
    case localApplied
    case complete
}

/// A content-free recovery checkpoint for the destructive "use cloud copy" path.
/// The safety backup and the selected server inventory are immutable session identity.
struct PersonalSyncCloudReplacementSession: Codable, Equatable, Sendable {
    static let schemaVersion = 1

    let schemaVersion: Int
    let sessionID: UUID
    let confirmationID: UUID
    let profileID: LocalProfileID
    let accountUserID: UUID
    let preparationID: UUID
    let backupDigest: String
    let serverInventory: PersonalSyncServerInventory
    let phase: PersonalSyncCloudReplacementPhase
    let confirmedAt: Date
    let expiresAt: Date
    let updatedAt: Date

    func isBound(to selection: PersonalSyncBootstrapSelection) -> Bool {
        selection.choice == .useExistingCloud
            && selection.profileID == profileID
            && selection.accountUserID == accountUserID
            && selection.preparationID == preparationID
            && selection.localBackupDigest == backupDigest
            && selection.serverFingerprint == serverInventory.fingerprint
            && selection.serverHighWaterRevision == serverInventory.highWaterRevision
    }

    func updating(
        phase: PersonalSyncCloudReplacementPhase,
        at date: Date
    ) -> PersonalSyncCloudReplacementSession {
        PersonalSyncCloudReplacementSession(
            schemaVersion: schemaVersion,
            sessionID: sessionID,
            confirmationID: confirmationID,
            profileID: profileID,
            accountUserID: accountUserID,
            preparationID: preparationID,
            backupDigest: backupDigest,
            serverInventory: serverInventory,
            phase: phase,
            confirmedAt: confirmedAt,
            expiresAt: expiresAt,
            updatedAt: date
        )
    }
}

@MainActor
protocol PersonalSyncCloudReplacementSessionRepository: AnyObject {
    func load(accountUserID: UUID) throws -> PersonalSyncCloudReplacementSession?
    func save(_ session: PersonalSyncCloudReplacementSession) throws
    func clear()
}

enum PersonalSyncCloudReplacementSessionRepositoryError: Error, Equatable {
    case corruptState
    case unsupportedSchema
    case profileMismatch
    case accountMismatch
    case invalidSession
    case sessionIdentityChanged
    case progressRegressed
    case invalidPhaseTransition
}

@MainActor
final class UserDefaultsPersonalSyncCloudReplacementSessionRepository:
    PersonalSyncCloudReplacementSessionRepository {
    private let profileID: LocalProfileID
    private let defaults: UserDefaults

    init(profileID: LocalProfileID, defaults: UserDefaults = .standard) {
        self.profileID = profileID
        self.defaults = defaults
    }

    func load(accountUserID: UUID) throws -> PersonalSyncCloudReplacementSession? {
        guard let data = defaults.data(forKey: storageKey) else { return nil }
        guard let session = try? decoder.decode(PersonalSyncCloudReplacementSession.self, from: data) else {
            throw PersonalSyncCloudReplacementSessionRepositoryError.corruptState
        }
        try validate(session)
        guard session.accountUserID == accountUserID else {
            throw PersonalSyncCloudReplacementSessionRepositoryError.accountMismatch
        }
        return session
    }

    func save(_ incoming: PersonalSyncCloudReplacementSession) throws {
        try validate(incoming)
        // Compare the same persisted representation on both sides. Encoding dates
        // in milliseconds can shift an in-memory Date by a floating-point ULP.
        let data = try encoder.encode(incoming)
        let session = try decoder.decode(PersonalSyncCloudReplacementSession.self, from: data)
        try validate(session)
        if let current = try load(accountUserID: session.accountUserID) {
            guard current.sessionID == session.sessionID,
                  current.confirmationID == session.confirmationID,
                  current.accountUserID == session.accountUserID,
                  current.preparationID == session.preparationID,
                  current.backupDigest == session.backupDigest,
                  current.serverInventory == session.serverInventory,
                  current.confirmedAt == session.confirmedAt,
                  current.expiresAt == session.expiresAt else {
                throw PersonalSyncCloudReplacementSessionRepositoryError.sessionIdentityChanged
            }
            guard session.updatedAt.addingTimeInterval(0.001) >= current.updatedAt else {
                throw PersonalSyncCloudReplacementSessionRepositoryError.progressRegressed
            }
            guard Self.allows(from: current.phase, to: session.phase) else {
                throw PersonalSyncCloudReplacementSessionRepositoryError.invalidPhaseTransition
            }
        }
        defaults.set(data, forKey: storageKey)
    }

    func clear() {
        defaults.removeObject(forKey: storageKey)
    }

    private func validate(_ session: PersonalSyncCloudReplacementSession) throws {
        guard session.schemaVersion == PersonalSyncCloudReplacementSession.schemaVersion else {
            throw PersonalSyncCloudReplacementSessionRepositoryError.unsupportedSchema
        }
        guard session.profileID == profileID else {
            throw PersonalSyncCloudReplacementSessionRepositoryError.profileMismatch
        }
        let inventory = session.serverInventory
        guard !session.backupDigest.isEmpty,
              inventory.schemaVersion == 1,
              inventory.recordCount > 0,
              inventory.tombstoneCount >= 0,
              inventory.tombstoneCount <= inventory.recordCount,
              inventory.highWaterRevision > 0,
              !inventory.fingerprint.isEmpty,
              session.expiresAt > session.confirmedAt,
              session.updatedAt >= session.confirmedAt else {
            throw PersonalSyncCloudReplacementSessionRepositoryError.invalidSession
        }
    }

    private static func allows(
        from current: PersonalSyncCloudReplacementPhase,
        to next: PersonalSyncCloudReplacementPhase
    ) -> Bool {
        switch current {
        case .confirmed: [.confirmed, .applying].contains(next)
        case .applying: [.applying, .localApplied].contains(next)
        case .localApplied: [.localApplied, .complete].contains(next)
        case .complete: next == .complete
        }
    }

    private var storageKey: String {
        "profile.\(profileID.storageComponent).personal-sync-cloud-replacement.v1"
    }

    private var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }

    private var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }
}

enum PersonalSyncCloudReplacementError: Error, Equatable {
    case executionDisabled
    case invalidSelection
    case confirmationMissing
    case confirmationExpired
    case cloudChanged
    case localEvidenceChanged
    case invalidCloudSnapshot
    case excessivePages
}

struct PersonalSyncCloudReplacementResult: Equatable, Sendable {
    let recordCount: Int
    let tombstoneCount: Int
    let cursorRevision: Int64
    let wasAlreadyApplied: Bool
}

// MARK: - Disabled reconciliation foundation

/// A content-free checkpoint. It is intentionally stored outside SwiftData so an
/// interrupted inbound transaction can never advance the cursor in the same save.
struct PersonalSyncCursor: Codable, Equatable, Sendable {
    static let schemaVersion = 1

    let profileID: LocalProfileID
    let accountUserID: UUID
    let revision: Int64
    let highWaterRevision: Int64
    let updatedAt: Date
}

@MainActor
protocol PersonalSyncCursorRepository: AnyObject {
    func load(accountUserID: UUID) throws -> PersonalSyncCursor?
    func save(_ cursor: PersonalSyncCursor) throws
    func clear()
}

enum PersonalSyncCursorRepositoryError: Error, Equatable {
    case corruptState
    case profileMismatch
    case accountMismatch
    case invalidRevision
    case revisionRegressed
}

@MainActor
final class UserDefaultsPersonalSyncCursorRepository: PersonalSyncCursorRepository {
    private let profileID: LocalProfileID
    private let defaults: UserDefaults

    init(profileID: LocalProfileID, defaults: UserDefaults = .standard) {
        self.profileID = profileID
        self.defaults = defaults
    }

    func load(accountUserID: UUID) throws -> PersonalSyncCursor? {
        guard let data = defaults.data(forKey: storageKey) else { return nil }
        guard let cursor = try? decoder.decode(PersonalSyncCursor.self, from: data) else {
            throw PersonalSyncCursorRepositoryError.corruptState
        }
        guard cursor.profileID == profileID else {
            throw PersonalSyncCursorRepositoryError.profileMismatch
        }
        guard cursor.accountUserID == accountUserID else {
            throw PersonalSyncCursorRepositoryError.accountMismatch
        }
        try validate(cursor)
        return cursor
    }

    func save(_ cursor: PersonalSyncCursor) throws {
        guard cursor.profileID == profileID else {
            throw PersonalSyncCursorRepositoryError.profileMismatch
        }
        try validate(cursor)
        if let current = try load(accountUserID: cursor.accountUserID),
           cursor.revision < current.revision {
            throw PersonalSyncCursorRepositoryError.revisionRegressed
        }
        defaults.set(try encoder.encode(cursor), forKey: storageKey)
    }

    func clear() {
        defaults.removeObject(forKey: storageKey)
    }

    private func validate(_ cursor: PersonalSyncCursor) throws {
        guard cursor.revision >= 0,
              cursor.highWaterRevision >= cursor.revision else {
            throw PersonalSyncCursorRepositoryError.invalidRevision
        }
    }

    private var storageKey: String {
        "profile.\(profileID.storageComponent).personal-sync-cursor.v1"
    }

    private var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }

    private var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }
}

/// Clears content-free sync decisions and checkpoints after a local data replacement.
/// A restored or reset store is a new local copy and must never continue from a cursor
/// or bootstrap session that described the records it replaced.
@MainActor
enum PersonalSyncLocalCheckpointInvalidator {
    static func invalidate(
        profileID: LocalProfileID,
        defaults: UserDefaults = .standard
    ) {
        UserDefaultsPersonalSyncBootstrapRepository(
            profileID: profileID,
            defaults: defaults
        ).clear()
        UserDefaultsPersonalSyncBootstrapSessionRepository(
            profileID: profileID,
            defaults: defaults
        ).clear()
        UserDefaultsPersonalSyncCloudReplacementSessionRepository(
            profileID: profileID,
            defaults: defaults
        ).clear()
        UserDefaultsPersonalSyncCursorRepository(
            profileID: profileID,
            defaults: defaults
        ).clear()
    }
}

// MARK: - Development signed-device validation

enum PersonalSyncValidationDeviceRole: String, Codable, CaseIterable, Sendable {
    case firstDevice
    case secondDevice

    var displayName: String {
        switch self {
        case .firstDevice: "First device"
        case .secondDevice: "Second device"
        }
    }
}

enum PersonalSyncValidationStage: String, Equatable, Sendable {
    case waitingForStartingCopy
    case waitingForLaterChange
    case waitingForRecoveryCheck
    case waitingForDeviceComparison
    case complete
}

/// Local, content-free evidence for the manual two-device gate. It intentionally
/// excludes account IDs, record IDs, titles, notes, payloads, and content hashes.
struct PersonalSyncValidationRun: Codable, Equatable, Sendable {
    static let schemaVersion = 1

    let schemaVersion: Int
    let runID: UUID
    let deviceRole: PersonalSyncValidationDeviceRole
    let startedAt: Date
    let baselineCursorRevision: Int64?
    let latestCursorRevision: Int64?
    let startingCopyEstablishedAt: Date?
    let laterChangeObservedAt: Date?
    let interruptionRecoveryConfirmedAt: Date?
    let convergenceConfirmedAt: Date?
    let updatedAt: Date

    var stage: PersonalSyncValidationStage {
        if startingCopyEstablishedAt == nil { return .waitingForStartingCopy }
        if laterChangeObservedAt == nil { return .waitingForLaterChange }
        if interruptionRecoveryConfirmedAt == nil { return .waitingForRecoveryCheck }
        if convergenceConfirmedAt == nil { return .waitingForDeviceComparison }
        return .complete
    }

    var isComplete: Bool { stage == .complete }

    static func start(
        role: PersonalSyncValidationDeviceRole,
        cursorRevision: Int64?,
        at date: Date
    ) -> PersonalSyncValidationRun {
        PersonalSyncValidationRun(
            schemaVersion: schemaVersion,
            runID: UUID(),
            deviceRole: role,
            startedAt: date,
            baselineCursorRevision: cursorRevision,
            latestCursorRevision: cursorRevision,
            startingCopyEstablishedAt: cursorRevision == nil ? nil : date,
            laterChangeObservedAt: nil,
            interruptionRecoveryConfirmedAt: nil,
            convergenceConfirmedAt: nil,
            updatedAt: date
        )
    }

    func observing(cursorRevision: Int64, at date: Date) -> PersonalSyncValidationRun {
        if startingCopyEstablishedAt != nil,
           cursorRevision <= (latestCursorRevision ?? cursorRevision) {
            return self
        }
        let baseline = baselineCursorRevision ?? cursorRevision
        let latest = max(latestCursorRevision ?? cursorRevision, cursorRevision)
        return PersonalSyncValidationRun(
            schemaVersion: schemaVersion,
            runID: runID,
            deviceRole: deviceRole,
            startedAt: startedAt,
            baselineCursorRevision: baseline,
            latestCursorRevision: latest,
            startingCopyEstablishedAt: startingCopyEstablishedAt ?? date,
            laterChangeObservedAt: laterChangeObservedAt ?? (latest > baseline ? date : nil),
            interruptionRecoveryConfirmedAt: interruptionRecoveryConfirmedAt,
            convergenceConfirmedAt: convergenceConfirmedAt,
            updatedAt: date
        )
    }

    func confirmingInterruptionRecovery(at date: Date) -> PersonalSyncValidationRun {
        PersonalSyncValidationRun(
            schemaVersion: schemaVersion,
            runID: runID,
            deviceRole: deviceRole,
            startedAt: startedAt,
            baselineCursorRevision: baselineCursorRevision,
            latestCursorRevision: latestCursorRevision,
            startingCopyEstablishedAt: startingCopyEstablishedAt,
            laterChangeObservedAt: laterChangeObservedAt,
            interruptionRecoveryConfirmedAt: interruptionRecoveryConfirmedAt ?? date,
            convergenceConfirmedAt: convergenceConfirmedAt,
            updatedAt: date
        )
    }

    func confirmingConvergence(at date: Date) -> PersonalSyncValidationRun {
        PersonalSyncValidationRun(
            schemaVersion: schemaVersion,
            runID: runID,
            deviceRole: deviceRole,
            startedAt: startedAt,
            baselineCursorRevision: baselineCursorRevision,
            latestCursorRevision: latestCursorRevision,
            startingCopyEstablishedAt: startingCopyEstablishedAt,
            laterChangeObservedAt: laterChangeObservedAt,
            interruptionRecoveryConfirmedAt: interruptionRecoveryConfirmedAt,
            convergenceConfirmedAt: convergenceConfirmedAt ?? date,
            updatedAt: date
        )
    }
}

/// A portable support artifact for the signed-device gate. This is deliberately a
/// narrower contract than the locally persisted run and remains free of user content
/// and stable account or record identifiers.
struct PersonalSyncValidationReport: Codable, Equatable, Sendable {
    static let format = "tenora-personal-sync-validation"
    static let currentVersion = 1

    let format: String
    let version: Int
    let deviceRole: PersonalSyncValidationDeviceRole
    let startedAt: Date
    let generatedAt: Date
    let baselineCursorRevision: Int64?
    let latestCursorRevision: Int64?
    let startingCopyEstablished: Bool
    let laterChangeObserved: Bool
    let interruptionRecoveryConfirmed: Bool
    let convergenceConfirmed: Bool

    init(run: PersonalSyncValidationRun, generatedAt: Date = Date()) {
        self.format = Self.format
        self.version = Self.currentVersion
        self.deviceRole = run.deviceRole
        self.startedAt = run.startedAt
        self.generatedAt = generatedAt
        self.baselineCursorRevision = run.baselineCursorRevision
        self.latestCursorRevision = run.latestCursorRevision
        self.startingCopyEstablished = run.startingCopyEstablishedAt != nil
        self.laterChangeObserved = run.laterChangeObservedAt != nil
        self.interruptionRecoveryConfirmed = run.interruptionRecoveryConfirmedAt != nil
        self.convergenceConfirmed = run.convergenceConfirmedAt != nil
    }

    var isComplete: Bool {
        startingCopyEstablished
            && laterChangeObserved
            && interruptionRecoveryConfirmed
            && convergenceConfirmed
    }

    func encodedData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) throws -> PersonalSyncValidationReport {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(PersonalSyncValidationReport.self, from: data)
    }
}

struct PersonalSyncValidationPairSummary: Equatable, Sendable {
    let sharedCheckpointRevision: Int64
    let firstDeviceGeneratedAt: Date
    let secondDeviceGeneratedAt: Date
}

enum PersonalSyncValidationPairError: LocalizedError, Equatable {
    case invalidFormat
    case unsupportedVersion
    case duplicateDeviceRole
    case incompleteDevice(PersonalSyncValidationDeviceRole)
    case invalidCheckpoint(PersonalSyncValidationDeviceRole)
    case checkpointMismatch

    var errorDescription: String? {
        switch self {
        case .invalidFormat:
            "That file is not a Tenora sync validation report."
        case .unsupportedVersion:
            "That sync validation report was created by an unsupported Tenora version."
        case .duplicateDeviceRole:
            "Choose the report from the other validation device."
        case .incompleteDevice(let role):
            "The \(role.displayName.lowercased()) report has not completed every validation check."
        case .invalidCheckpoint(let role):
            "The \(role.displayName.lowercased()) report does not contain a valid later cloud checkpoint."
        case .checkpointMismatch:
            "The two devices have not reached the same cloud checkpoint yet. Sync both devices again and export fresh reports."
        }
    }
}

enum PersonalSyncValidationPairValidator {
    static func compare(
        _ local: PersonalSyncValidationReport,
        with other: PersonalSyncValidationReport
    ) throws -> PersonalSyncValidationPairSummary {
        try validate(local)
        try validate(other)
        guard local.deviceRole != other.deviceRole else {
            throw PersonalSyncValidationPairError.duplicateDeviceRole
        }

        let first = local.deviceRole == .firstDevice ? local : other
        let second = local.deviceRole == .secondDevice ? local : other
        guard first.latestCursorRevision == second.latestCursorRevision,
              let sharedCheckpointRevision = first.latestCursorRevision else {
            throw PersonalSyncValidationPairError.checkpointMismatch
        }

        return PersonalSyncValidationPairSummary(
            sharedCheckpointRevision: sharedCheckpointRevision,
            firstDeviceGeneratedAt: first.generatedAt,
            secondDeviceGeneratedAt: second.generatedAt
        )
    }

    private static func validate(_ report: PersonalSyncValidationReport) throws {
        guard report.format == PersonalSyncValidationReport.format else {
            throw PersonalSyncValidationPairError.invalidFormat
        }
        guard report.version == PersonalSyncValidationReport.currentVersion else {
            throw PersonalSyncValidationPairError.unsupportedVersion
        }
        guard report.isComplete else {
            throw PersonalSyncValidationPairError.incompleteDevice(report.deviceRole)
        }
        guard report.generatedAt.timeIntervalSince(report.startedAt) >= -0.001,
              let baseline = report.baselineCursorRevision,
              let latest = report.latestCursorRevision,
              baseline >= 0,
              latest > baseline else {
            throw PersonalSyncValidationPairError.invalidCheckpoint(report.deviceRole)
        }
    }
}

enum PersonalSyncValidationRepositoryError: Error, Equatable {
    case corruptState
    case unsupportedSchema
    case invalidRun
    case runIdentityChanged
    case progressRegressed
}

@MainActor
final class UserDefaultsPersonalSyncValidationRepository {
    private let profileID: LocalProfileID
    private let defaults: UserDefaults

    init(profileID: LocalProfileID, defaults: UserDefaults = .standard) {
        self.profileID = profileID
        self.defaults = defaults
    }

    func load() throws -> PersonalSyncValidationRun? {
        guard let data = defaults.data(forKey: storageKey) else { return nil }
        guard let run = try? decoder.decode(PersonalSyncValidationRun.self, from: data) else {
            throw PersonalSyncValidationRepositoryError.corruptState
        }
        try validate(run)
        return run
    }

    func save(_ run: PersonalSyncValidationRun) throws {
        try validate(run)
        if let current = try load() {
            guard current.runID == run.runID,
                  current.deviceRole == run.deviceRole,
                  abs(current.startedAt.timeIntervalSince(run.startedAt)) < 0.001 else {
                throw PersonalSyncValidationRepositoryError.runIdentityChanged
            }
            guard run.updatedAt.timeIntervalSince(current.updatedAt) >= -0.001,
                  (current.baselineCursorRevision == nil
                    || run.baselineCursorRevision == current.baselineCursorRevision),
                  didNotClear(current.startingCopyEstablishedAt, in: run.startingCopyEstablishedAt),
                  didNotClear(current.laterChangeObservedAt, in: run.laterChangeObservedAt),
                  didNotClear(current.interruptionRecoveryConfirmedAt, in: run.interruptionRecoveryConfirmedAt),
                  didNotClear(current.convergenceConfirmedAt, in: run.convergenceConfirmedAt),
                  didNotChange(current.startingCopyEstablishedAt, in: run.startingCopyEstablishedAt),
                  didNotChange(current.laterChangeObservedAt, in: run.laterChangeObservedAt),
                  didNotChange(current.interruptionRecoveryConfirmedAt, in: run.interruptionRecoveryConfirmedAt),
                  didNotChange(current.convergenceConfirmedAt, in: run.convergenceConfirmedAt),
                  (run.latestCursorRevision ?? -1) >= (current.latestCursorRevision ?? -1) else {
                throw PersonalSyncValidationRepositoryError.progressRegressed
            }
        }
        defaults.set(try encoder.encode(run), forKey: storageKey)
    }

    func replace(with run: PersonalSyncValidationRun) throws {
        clear()
        try save(run)
    }

    func clear() {
        defaults.removeObject(forKey: storageKey)
    }

    private func validate(_ run: PersonalSyncValidationRun) throws {
        guard run.schemaVersion == PersonalSyncValidationRun.schemaVersion else {
            throw PersonalSyncValidationRepositoryError.unsupportedSchema
        }
        guard run.updatedAt.timeIntervalSince(run.startedAt) >= -0.001,
              (run.baselineCursorRevision ?? 0) >= 0,
              (run.latestCursorRevision ?? 0) >= 0 else {
            throw PersonalSyncValidationRepositoryError.invalidRun
        }
        guard (run.baselineCursorRevision == nil) == (run.startingCopyEstablishedAt == nil),
              (run.latestCursorRevision == nil) == (run.startingCopyEstablishedAt == nil) else {
            throw PersonalSyncValidationRepositoryError.invalidRun
        }
        if run.laterChangeObservedAt != nil {
            guard let baseline = run.baselineCursorRevision,
                  let latest = run.latestCursorRevision,
                  latest > baseline else {
                throw PersonalSyncValidationRepositoryError.invalidRun
            }
        }
        if run.interruptionRecoveryConfirmedAt != nil || run.convergenceConfirmedAt != nil {
            guard run.laterChangeObservedAt != nil else {
                throw PersonalSyncValidationRepositoryError.invalidRun
            }
        }
        let evidenceDates = [
            run.startingCopyEstablishedAt,
            run.laterChangeObservedAt,
            run.interruptionRecoveryConfirmedAt,
            run.convergenceConfirmedAt
        ].compactMap { $0 }
        guard evidenceDates.allSatisfy({ date in
            date.timeIntervalSince(run.startedAt) >= -0.001
                && run.updatedAt.timeIntervalSince(date) >= -0.001
        }) else {
            throw PersonalSyncValidationRepositoryError.invalidRun
        }
    }

    private func didNotClear(_ old: Date?, in new: Date?) -> Bool {
        old == nil || new != nil
    }

    private func didNotChange(_ old: Date?, in new: Date?) -> Bool {
        guard let old, let new else { return true }
        return abs(old.timeIntervalSince(new)) < 0.001
    }

    private var storageKey: String {
        "profile.\(profileID.storageComponent).personal-sync-validation.v1"
    }

    private var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }

    private var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }
}

enum PersonalSyncMutationEncodingError: Error, Equatable {
    case unsupportedEntity
    case invalidRecordID
    case invalidBaseServerVersion
    case missingPayload
    case invalidPayload
    case unexpectedDeletePayload
    case payloadTooLarge
}

enum PersonalSyncMutationEncoder {
    static func serverMutation(from mutation: LocalMutation) throws -> PersonalSyncServerMutation {
        guard !mutation.recordID.isEmpty, mutation.recordID.count <= 512 else {
            throw PersonalSyncMutationEncodingError.invalidRecordID
        }
        if let version = mutation.baseServerVersion, version < 0 {
            throw PersonalSyncMutationEncodingError.invalidBaseServerVersion
        }

        let entity: SyncEntity
        switch mutation.entity {
        case .task: entity = .task
        case .habit: entity = .habit
        case .habitCompletion: entity = .habitCompletion
        case .playerProgress: entity = .playerProgress
        case .gameUnlock: entity = .gameUnlock
        case .transitionPlan: throw PersonalSyncMutationEncodingError.unsupportedEntity
        }

        let payload: PersonalSyncJSONValue?
        switch mutation.operation {
        case .upsert:
            guard let data = mutation.payload else {
                throw PersonalSyncMutationEncodingError.missingPayload
            }
            guard data.count <= 524_288 else {
                throw PersonalSyncMutationEncodingError.payloadTooLarge
            }
            guard let decoded = try? JSONDecoder().decode(PersonalSyncJSONValue.self, from: data),
                  case .object = decoded else {
                throw PersonalSyncMutationEncodingError.invalidPayload
            }
            payload = decoded
        case .delete:
            guard mutation.payload == nil else {
                throw PersonalSyncMutationEncodingError.unexpectedDeletePayload
            }
            payload = nil
        }

        return PersonalSyncServerMutation(
            clientMutationID: mutation.id,
            entity: entity,
            recordID: mutation.recordID,
            operation: mutation.operation,
            baseServerVersion: mutation.baseServerVersion,
            payload: payload
        )
    }
}

struct PersonalSyncFirstCopyStagingResult: Equatable, Sendable {
    let mutationCount: Int
    let replacedMutationCount: Int
    let mutationIdentifierDigest: String
    let mutationIDs: [UUID]
}

enum PersonalSyncFirstCopyStagingError: Error, Equatable {
    case preparationNotReady
    case stalePreparation
    case profileMismatch
    case duplicateMetadata
    case invalidMetadata
    case untrackedContent
    case missingContent
    case staleJournalEntry
    case payloadEncodingFailed
}

/// Converts the complete, verified local copy into one durable canonical journal.
/// The generated identifiers are stable for the preparation, so sending the same
/// staged copy again after an interruption reuses the server idempotency receipts.
@MainActor
final class PersonalSyncFirstCopyStager {
    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func stage(
        report: PersonalSyncReconciliationReport,
        profileID: LocalProfileID
    ) throws -> PersonalSyncFirstCopyStagingResult {
        guard report.isReady else {
            throw PersonalSyncFirstCopyStagingError.preparationNotReady
        }
        guard report.profileFingerprint == Self.profileFingerprint(profileID) else {
            throw PersonalSyncFirstCopyStagingError.profileMismatch
        }
        guard try PersonalSyncPreparationService.contentEvidenceMatches(report, context: modelContext) else {
            throw PersonalSyncFirstCopyStagingError.stalePreparation
        }

        let content = try contentPayloads()
        let storedMetadata = try modelContext.fetch(FetchDescriptor<StoredSyncMetadata>())
        let groups = Dictionary(grouping: storedMetadata, by: \.key)
        guard groups.values.allSatisfy({ $0.count == 1 }) else {
            throw PersonalSyncFirstCopyStagingError.duplicateMetadata
        }
        let metadata = groups.values.compactMap(\.first)
        let metadataKeys = Set(metadata.map(\.key))
        let contentKeys = Set(content.flatMap { entity, payloads in
            payloads.keys.map { StoredSyncMetadata.key(entity: entity, recordID: $0) }
        })

        for item in metadata {
            guard let entity = SyncEntity(rawValue: item.entityValue),
                  item.key == StoredSyncMetadata.key(entity: entity, recordID: item.recordID),
                  item.localOwnerProfileID == profileID.rawValue,
                  item.scopeValue == SyncRecordScope.personal.rawValue,
                  item.householdID == nil,
                  item.ownerUserID == nil,
                  item.serverVersion == nil,
                  item.stateValue == SyncRecordState.localOnly.rawValue
                    || item.stateValue == SyncRecordState.pendingUpload.rawValue else {
                throw PersonalSyncFirstCopyStagingError.invalidMetadata
            }
            if item.deletedAt == nil, content[entity]?[item.recordID] == nil {
                throw PersonalSyncFirstCopyStagingError.missingContent
            }
            if item.deletedAt != nil, content[entity]?[item.recordID] != nil {
                throw PersonalSyncFirstCopyStagingError.invalidMetadata
            }
        }
        guard contentKeys.isSubset(of: metadataKeys) else {
            throw PersonalSyncFirstCopyStagingError.untrackedContent
        }

        let profile = profileID.rawValue
        let storedJournal = try modelContext.fetch(FetchDescriptor<StoredLocalMutation>(
            predicate: #Predicate { $0.profileIDValue == profile }
        ))
        let supportedJournal = storedJournal.filter { SyncEntity(rawValue: $0.entityValue) != nil }
        guard supportedJournal.allSatisfy({ item in
            guard let entity = SyncEntity(rawValue: item.entityValue) else { return false }
            return metadataKeys.contains(StoredSyncMetadata.key(entity: entity, recordID: item.recordID))
        }) else {
            throw PersonalSyncFirstCopyStagingError.staleJournalEntry
        }

        let sortedMetadata = metadata.sorted {
            if $0.entityValue != $1.entityValue { return $0.entityValue < $1.entityValue }
            return $0.recordID < $1.recordID
        }
        var mutations: [LocalMutation] = []
        mutations.reserveCapacity(sortedMetadata.count)
        for item in sortedMetadata {
            guard let entity = SyncEntity(rawValue: item.entityValue),
                  let localEntity = LocalMutation.Entity(rawValue: entity.rawValue) else {
                throw PersonalSyncFirstCopyStagingError.invalidMetadata
            }
            let operation: LocalMutation.Operation = item.deletedAt == nil ? .upsert : .delete
            let payload = operation == .upsert ? content[entity]?[item.recordID] : nil
            if operation == .upsert, payload == nil {
                throw PersonalSyncFirstCopyStagingError.missingContent
            }
            mutations.append(LocalMutation(
                id: stableMutationID(
                    preparationID: report.preparationID,
                    entity: entity,
                    recordID: item.recordID,
                    operation: operation
                ),
                profileID: profileID,
                entity: localEntity,
                recordID: item.recordID,
                operation: operation,
                createdAt: item.updatedAt,
                payload: payload,
                baseServerVersion: 0
            ))
        }

        do {
            try modelContext.transaction {
                supportedJournal.forEach(modelContext.delete)
                for mutation in mutations {
                    modelContext.insert(StoredLocalMutation(mutation: mutation))
                }
                for item in metadata {
                    item.stateValue = SyncRecordState.pendingUpload.rawValue
                }
                try modelContext.save()
            }
        } catch {
            modelContext.rollback()
            throw error
        }

        return PersonalSyncFirstCopyStagingResult(
            mutationCount: mutations.count,
            replacedMutationCount: supportedJournal.count,
            mutationIdentifierDigest: Self.digest(
                Data(mutations.map { $0.idempotencyKey }.sorted().joined(separator: "\u{1f}").utf8)
            ),
            mutationIDs: mutations.map(\.id).sorted { $0.uuidString < $1.uuidString }
        )
    }

    private func contentPayloads() throws -> [SyncEntity: [String: Data]] {
        do {
            return [
                .task: Dictionary(uniqueKeysWithValues: try modelContext.fetch(FetchDescriptor<StoredTask>()).map {
                    ($0.id.uuidString, try JSONEncoder().encode($0.domainModel))
                }),
                .habit: Dictionary(uniqueKeysWithValues: try modelContext.fetch(FetchDescriptor<StoredHabit>()).map {
                    ($0.id.uuidString, try JSONEncoder().encode($0.domainModel))
                }),
                .habitCompletion: Dictionary(uniqueKeysWithValues: try modelContext.fetch(FetchDescriptor<StoredHabitCompletion>()).map {
                    ($0.id.uuidString, try JSONEncoder().encode($0.domainModel))
                }),
                .playerProgress: Dictionary(uniqueKeysWithValues: try modelContext.fetch(FetchDescriptor<StoredPlayerProgress>()).map {
                    ($0.recordID, try JSONEncoder().encode($0.domainModel))
                }),
                .gameUnlock: Dictionary(uniqueKeysWithValues: try modelContext.fetch(FetchDescriptor<StoredGameUnlock>()).map {
                    ($0.id, try JSONEncoder().encode(GameUnlockBackup($0)))
                })
            ]
        } catch {
            throw PersonalSyncFirstCopyStagingError.payloadEncodingFailed
        }
    }

    private func stableMutationID(
        preparationID: UUID,
        entity: SyncEntity,
        recordID: String,
        operation: LocalMutation.Operation
    ) -> UUID {
        var bytes = Array(SHA256.hash(data: Data(
            "com.tenora.personal-sync.first-copy.v1\u{1f}\(preparationID.uuidString.lowercased())\u{1f}\(entity.rawValue)\u{1f}\(recordID)\u{1f}\(operation.rawValue)".utf8
        )).prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x50
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        return UUID(uuidString: "\(hex.prefix(8))-\(hex.dropFirst(8).prefix(4))-\(hex.dropFirst(12).prefix(4))-\(hex.dropFirst(16).prefix(4))-\(hex.dropFirst(20))")!
    }

    private static func profileFingerprint(_ profileID: LocalProfileID) -> String {
        digest(Data(profileID.rawValue.utf8))
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

enum PersonalSyncInboundApplicationError: Error, Equatable {
    case invalidPayload
    case recordIdentityMismatch
    case invalidMetadata
    case accountMismatch
    case localMutationConflict
    case localOnlyRecordConflict
    case immutableRecordConflict
    case replayMismatch
}

/// Applies a complete server page in one SwiftData transaction. It deliberately
/// refuses to merge with local-only content or a pending local mutation; those cases
/// need an explicit recovery choice before the cursor may advance.
@MainActor
final class SwiftDataPersonalSyncInboundChangeApplier: PersonalSyncInboundChangeApplier {
    private enum Payload {
        case task(TenoraTask)
        case habit(Habit)
        case habitCompletion(HabitCompletion)
        case playerProgress(PlayerProgress)
        case gameUnlock(GameUnlockBackup)
    }

    private struct DecodedChange {
        let change: PersonalSyncServerChange
        let payload: Payload?
    }

    private struct Records {
        var tasks: [String: StoredTask]
        var habits: [String: StoredHabit]
        var completions: [String: StoredHabitCompletion]
        var progress: [String: StoredPlayerProgress]
        var unlocks: [String: StoredGameUnlock]
        var metadata: [String: StoredSyncMetadata]
    }

    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func apply(
        _ changes: [PersonalSyncServerChange],
        profileID: LocalProfileID,
        accountUserID: UUID
    ) throws {
        let decoded = try changes.map(decode)
        let profile = profileID.rawValue
        let journal = try modelContext.fetch(FetchDescriptor<StoredLocalMutation>(
            predicate: #Predicate { $0.profileIDValue == profile }
        ))
        guard journal.allSatisfy({ $0.domainModel != nil }) else {
            throw PersonalSyncInboundApplicationError.localMutationConflict
        }
        let pendingByKey = Dictionary(grouping: journal.compactMap { item -> (String, LocalMutation)? in
            guard let entity = SyncEntity(rawValue: item.entityValue) else { return nil }
            guard let mutation = item.domainModel else { return nil }
            return (StoredSyncMetadata.key(entity: entity, recordID: item.recordID), mutation)
        }, by: \.0).mapValues { $0.map(\.1) }

        var records = try fetchRecords()
        try validateMetadata(records.metadata.values, profileID: profileID, accountUserID: accountUserID)

        do {
            try modelContext.transaction {
                for item in decoded {
                    let key = StoredSyncMetadata.key(
                        entity: item.change.entity,
                        recordID: item.change.recordID
                    )
                    try apply(
                        item,
                        pendingMutations: pendingByKey[key] ?? [],
                        to: &records,
                        profileID: profileID,
                        accountUserID: accountUserID
                    )
                }
                try modelContext.save()
            }
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    private func decode(_ change: PersonalSyncServerChange) throws -> DecodedChange {
        guard !change.recordID.isEmpty, change.serverVersion > 0 else {
            throw PersonalSyncInboundApplicationError.invalidPayload
        }
        guard change.operation == .upsert else {
            guard change.payload == nil, change.deletedAt != nil else {
                throw PersonalSyncInboundApplicationError.invalidPayload
            }
            return DecodedChange(change: change, payload: nil)
        }
        guard let value = change.payload, change.deletedAt == nil else {
            throw PersonalSyncInboundApplicationError.invalidPayload
        }
        let data: Data
        do {
            data = try JSONEncoder().encode(value)
        } catch {
            throw PersonalSyncInboundApplicationError.invalidPayload
        }
        let decoder = JSONDecoder()
        do {
            let payload: Payload
            switch change.entity {
            case .task:
                let model = try decoder.decode(TenoraTask.self, from: data)
                guard model.id.uuidString == change.recordID else { throw PersonalSyncInboundApplicationError.recordIdentityMismatch }
                payload = .task(model)
            case .habit:
                let model = try decoder.decode(Habit.self, from: data)
                guard model.id.uuidString == change.recordID else { throw PersonalSyncInboundApplicationError.recordIdentityMismatch }
                payload = .habit(model)
            case .habitCompletion:
                let model = try decoder.decode(HabitCompletion.self, from: data)
                guard model.id.uuidString == change.recordID else { throw PersonalSyncInboundApplicationError.recordIdentityMismatch }
                payload = .habitCompletion(model)
            case .playerProgress:
                payload = .playerProgress(try decoder.decode(PlayerProgress.self, from: data))
            case .gameUnlock:
                let model = try decoder.decode(GameUnlockBackup.self, from: data)
                guard model.id == change.recordID else { throw PersonalSyncInboundApplicationError.recordIdentityMismatch }
                payload = .gameUnlock(model)
            }
            return DecodedChange(change: change, payload: payload)
        } catch let error as PersonalSyncInboundApplicationError {
            throw error
        } catch {
            throw PersonalSyncInboundApplicationError.invalidPayload
        }
    }

    private func fetchRecords() throws -> Records {
        let metadata = try modelContext.fetch(FetchDescriptor<StoredSyncMetadata>())
        let groups = Dictionary(grouping: metadata, by: \.key)
        guard groups.values.allSatisfy({ $0.count == 1 }) else {
            throw PersonalSyncInboundApplicationError.invalidMetadata
        }
        return Records(
            tasks: Dictionary(uniqueKeysWithValues: try modelContext.fetch(FetchDescriptor<StoredTask>()).map { ($0.id.uuidString, $0) }),
            habits: Dictionary(uniqueKeysWithValues: try modelContext.fetch(FetchDescriptor<StoredHabit>()).map { ($0.id.uuidString, $0) }),
            completions: Dictionary(uniqueKeysWithValues: try modelContext.fetch(FetchDescriptor<StoredHabitCompletion>()).map { ($0.id.uuidString, $0) }),
            progress: Dictionary(uniqueKeysWithValues: try modelContext.fetch(FetchDescriptor<StoredPlayerProgress>()).map { ($0.recordID, $0) }),
            unlocks: Dictionary(uniqueKeysWithValues: try modelContext.fetch(FetchDescriptor<StoredGameUnlock>()).map { ($0.id, $0) }),
            metadata: groups.mapValues { $0[0] }
        )
    }

    private func validateMetadata(
        _ metadata: Dictionary<String, StoredSyncMetadata>.Values,
        profileID: LocalProfileID,
        accountUserID: UUID
    ) throws {
        for item in metadata {
            guard let entity = SyncEntity(rawValue: item.entityValue),
                  let state = SyncRecordState(rawValue: item.stateValue),
                  item.key == StoredSyncMetadata.key(entity: entity, recordID: item.recordID),
                  item.localOwnerProfileID == profileID.rawValue,
                  item.scopeValue == SyncRecordScope.personal.rawValue,
                  item.householdID == nil,
                  item.serverVersion.map({ $0 > 0 }) ?? true else {
                throw PersonalSyncInboundApplicationError.invalidMetadata
            }
            if let owner = item.ownerUserID, owner != accountUserID {
                throw PersonalSyncInboundApplicationError.accountMismatch
            }
            if state == .synchronized,
               (item.ownerUserID != accountUserID || item.serverVersion == nil) {
                throw PersonalSyncInboundApplicationError.invalidMetadata
            }
        }
    }

    private func apply(
        _ item: DecodedChange,
        pendingMutations: [LocalMutation],
        to records: inout Records,
        profileID: LocalProfileID,
        accountUserID: UUID
    ) throws {
        let change = item.change
        let key = StoredSyncMetadata.key(entity: change.entity, recordID: change.recordID)
        var metadata = records.metadata[key]

        if let metadata {
            if !pendingMutations.isEmpty {
                guard let currentVersion = metadata.serverVersion,
                      metadata.stateValue == SyncRecordState.pendingUpload.rawValue
                        || metadata.stateValue == SyncRecordState.conflicted.rawValue else {
                    throw PersonalSyncInboundApplicationError.localMutationConflict
                }
                // The page may echo the predecessor just acknowledged locally. Local
                // content already contains a later successor, so advancing the cursor is
                // safe only while the server has not moved beyond our known base.
                guard change.serverVersion <= currentVersion else {
                    throw PersonalSyncInboundApplicationError.localMutationConflict
                }
                return
            }
            guard metadata.stateValue == SyncRecordState.synchronized.rawValue,
                  let currentVersion = metadata.serverVersion else {
                throw PersonalSyncInboundApplicationError.localOnlyRecordConflict
            }
            if currentVersion > change.serverVersion { return }
            if currentVersion == change.serverVersion {
                guard try replayMatches(item, records: records, metadata: metadata) else {
                    throw PersonalSyncInboundApplicationError.replayMismatch
                }
                return
            }
        } else if !pendingMutations.isEmpty {
            throw PersonalSyncInboundApplicationError.localMutationConflict
        } else if containsContent(entity: change.entity, recordID: change.recordID, records: records) {
            throw PersonalSyncInboundApplicationError.localOnlyRecordConflict
        }

        switch change.operation {
        case .upsert:
            guard let payload = item.payload else {
                throw PersonalSyncInboundApplicationError.invalidPayload
            }
            try upsert(payload, recordID: change.recordID, records: &records)
        case .delete:
            deleteContent(entity: change.entity, recordID: change.recordID, records: &records)
        }

        if metadata == nil {
            let created = StoredSyncMetadata(
                entity: change.entity,
                recordID: change.recordID,
                localOwnerProfileID: profileID,
                updatedAt: change.changedAt
            )
            modelContext.insert(created)
            records.metadata[key] = created
            metadata = created
        }
        guard let metadata else { preconditionFailure("Metadata was inserted above") }
        metadata.ownerUserID = accountUserID
        metadata.householdID = nil
        metadata.scopeValue = SyncRecordScope.personal.rawValue
        metadata.serverVersion = change.serverVersion
        metadata.updatedAt = change.changedAt
        metadata.deletedAt = change.deletedAt
        metadata.stateValue = SyncRecordState.synchronized.rawValue
        metadata.lastAcknowledgedAt = change.changedAt
    }

    private func replayMatches(
        _ item: DecodedChange,
        records: Records,
        metadata: StoredSyncMetadata
    ) throws -> Bool {
        switch item.change.operation {
        case .delete:
            return metadata.deletedAt != nil
                && !containsContent(entity: item.change.entity, recordID: item.change.recordID, records: records)
        case .upsert:
            guard metadata.deletedAt == nil, let payload = item.payload else { return false }
            switch payload {
            case .task(let value): return records.tasks[item.change.recordID]?.domainModel == value
            case .habit(let value): return records.habits[item.change.recordID]?.domainModel == value
            case .habitCompletion(let value): return records.completions[item.change.recordID]?.domainModel == value
            case .playerProgress(let value): return records.progress[item.change.recordID]?.domainModel == value
            case .gameUnlock(let value):
                return records.unlocks[item.change.recordID].map(GameUnlockBackup.init) == value
            }
        }
    }

    private func upsert(_ payload: Payload, recordID: String, records: inout Records) throws {
        switch payload {
        case .task(let value):
            if let stored = records.tasks[recordID] {
                stored.createdAt = value.createdAt
                stored.update(from: value)
            } else {
                let stored = StoredTask(task: value)
                modelContext.insert(stored)
                records.tasks[recordID] = stored
            }
        case .habit(let value):
            if let stored = records.habits[recordID] {
                stored.createdAt = value.createdAt
                stored.update(from: value)
            } else {
                let stored = StoredHabit(habit: value)
                modelContext.insert(stored)
                records.habits[recordID] = stored
            }
        case .habitCompletion(let value):
            if let stored = records.completions[recordID] {
                guard stored.domainModel == value else {
                    throw PersonalSyncInboundApplicationError.immutableRecordConflict
                }
            } else {
                let stored = StoredHabitCompletion(completion: value)
                modelContext.insert(stored)
                records.completions[recordID] = stored
            }
        case .playerProgress(let value):
            if let stored = records.progress[recordID] {
                stored.update(from: value)
            } else {
                let stored = StoredPlayerProgress(recordID: recordID, progress: value)
                modelContext.insert(stored)
                records.progress[recordID] = stored
            }
        case .gameUnlock(let value):
            if let stored = records.unlocks[recordID] {
                guard GameUnlockBackup(stored) == value else {
                    throw PersonalSyncInboundApplicationError.immutableRecordConflict
                }
            } else {
                let stored = value.model
                modelContext.insert(stored)
                records.unlocks[recordID] = stored
            }
        }
    }

    private func deleteContent(entity: SyncEntity, recordID: String, records: inout Records) {
        switch entity {
        case .task:
            records.tasks.removeValue(forKey: recordID).map(modelContext.delete)
        case .habit:
            records.habits.removeValue(forKey: recordID).map(modelContext.delete)
        case .habitCompletion:
            records.completions.removeValue(forKey: recordID).map(modelContext.delete)
        case .playerProgress:
            records.progress.removeValue(forKey: recordID).map(modelContext.delete)
        case .gameUnlock:
            records.unlocks.removeValue(forKey: recordID).map(modelContext.delete)
        }
    }

    private func containsContent(entity: SyncEntity, recordID: String, records: Records) -> Bool {
        switch entity {
        case .task: records.tasks[recordID] != nil
        case .habit: records.habits[recordID] != nil
        case .habitCompletion: records.completions[recordID] != nil
        case .playerProgress: records.progress[recordID] != nil
        case .gameUnlock: records.unlocks[recordID] != nil
        }
    }
}

struct PersonalSyncCloudSnapshot: Equatable, Sendable {
    let tasks: [TenoraTask]
    let habits: [Habit]
    let completions: [HabitCompletion]
    let progress: [PlayerProgressBackup]
    let unlocks: [GameUnlockBackup]
    let metadata: [PersonalSyncMetadata]
}

enum PersonalSyncCloudSnapshotValidator {
    static func validate(
        _ changes: [PersonalSyncServerChange],
        against inventory: PersonalSyncServerInventory
    ) throws -> [PersonalSyncServerChange] {
        guard inventory.schemaVersion == 1,
              inventory.recordCount > 0,
              inventory.tombstoneCount >= 0,
              inventory.tombstoneCount <= inventory.recordCount,
              inventory.highWaterRevision > 0,
              !inventory.fingerprint.isEmpty else {
            throw PersonalSyncCloudReplacementError.invalidCloudSnapshot
        }

        var current: [String: PersonalSyncServerChange] = [:]
        for change in changes {
            guard change.revision > 0,
                  change.revision <= inventory.highWaterRevision,
                  change.serverVersion > 0,
                  !change.recordID.isEmpty,
                  !change.contentHash.isEmpty else {
                throw PersonalSyncCloudReplacementError.invalidCloudSnapshot
            }
            let key = StoredSyncMetadata.key(entity: change.entity, recordID: change.recordID)
            if let prior = current[key], !sameCurrentRecord(prior, change) {
                throw PersonalSyncCloudReplacementError.invalidCloudSnapshot
            }
            current[key] = change
        }

        let records = current.values.sorted(by: recordSort)
        guard records.count == inventory.recordCount,
              records.filter({ $0.deletedAt != nil }).count == inventory.tombstoneCount,
              records.map(\.revision).max() == inventory.highWaterRevision,
              fingerprint(records) == inventory.fingerprint else {
            throw PersonalSyncCloudReplacementError.invalidCloudSnapshot
        }

        for entity in SyncEntity.allCases {
            let values = records.filter { $0.entity == entity }
            guard inventory.entities[entity.rawValue] == PersonalSyncServerEntityInventory(
                recordCount: values.count,
                tombstoneCount: values.filter { $0.deletedAt != nil }.count
            ) else {
                throw PersonalSyncCloudReplacementError.invalidCloudSnapshot
            }
        }
        return records
    }

    static func inventory(
        for changes: [PersonalSyncServerChange],
        highWaterRevision: Int64
    ) throws -> PersonalSyncServerInventory {
        var current: [String: PersonalSyncServerChange] = [:]
        for change in changes {
            let key = StoredSyncMetadata.key(entity: change.entity, recordID: change.recordID)
            if let prior = current[key], !sameCurrentRecord(prior, change) {
                throw PersonalSyncCloudReplacementError.invalidCloudSnapshot
            }
            current[key] = change
        }
        let records = current.values.sorted(by: recordSort)
        let entities = Dictionary(uniqueKeysWithValues: SyncEntity.allCases.map { entity in
            let values = records.filter { $0.entity == entity }
            return (entity.rawValue, PersonalSyncServerEntityInventory(
                recordCount: values.count,
                tombstoneCount: values.filter { $0.deletedAt != nil }.count
            ))
        })
        return PersonalSyncServerInventory(
            schemaVersion: 1,
            recordCount: records.count,
            tombstoneCount: records.filter { $0.deletedAt != nil }.count,
            highWaterRevision: highWaterRevision,
            fingerprint: fingerprint(records),
            entities: entities
        )
    }

    private static func sameCurrentRecord(
        _ lhs: PersonalSyncServerChange,
        _ rhs: PersonalSyncServerChange
    ) -> Bool {
        lhs.entity == rhs.entity
            && lhs.recordID == rhs.recordID
            && lhs.operation == rhs.operation
            && lhs.serverVersion == rhs.serverVersion
            && lhs.contentHash == rhs.contentHash
            && lhs.payload == rhs.payload
            && lhs.deletedAt == rhs.deletedAt
            && lhs.changedAt == rhs.changedAt
    }

    private static func recordSort(
        _ lhs: PersonalSyncServerChange,
        _ rhs: PersonalSyncServerChange
    ) -> Bool {
        if lhs.entity.rawValue != rhs.entity.rawValue {
            return lhs.entity.rawValue < rhs.entity.rawValue
        }
        return lhs.recordID < rhs.recordID
    }

    private static func fingerprint(_ records: [PersonalSyncServerChange]) -> String {
        let value = records.map {
            [
                $0.entity.rawValue,
                $0.recordID,
                String($0.serverVersion),
                $0.contentHash,
                $0.deletedAt == nil ? "false" : "true"
            ].joined(separator: "\u{1f}")
        }.joined(separator: "\u{1e}")
        return SHA256.hash(data: Data(value.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}

/// Validates the complete cloud copy in an isolated in-memory store before the live
/// profile is touched, then replaces only the five personal sync entity families.
@MainActor
final class PersonalSyncCloudReplacementApplier {
    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func stage(
        _ changes: [PersonalSyncServerChange],
        profileID: LocalProfileID,
        accountUserID: UUID
    ) throws -> PersonalSyncCloudSnapshot {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let context = ModelContext(container)
        try SwiftDataPersonalSyncInboundChangeApplier(modelContext: context).apply(
            changes,
            profileID: profileID,
            accountUserID: accountUserID
        )
        return try snapshot(context: context)
    }

    func currentMatches(
        _ expected: PersonalSyncCloudSnapshot,
        profileID: LocalProfileID
    ) throws -> Bool {
        guard try supportedMutations(profileID: profileID).isEmpty else { return false }
        return try snapshot(context: modelContext) == expected
    }

    func looksApplied(
        recordCount: Int,
        tombstoneCount: Int,
        profileID: LocalProfileID,
        accountUserID: UUID
    ) throws -> Bool {
        guard try supportedMutations(profileID: profileID).isEmpty else { return false }
        let stored = try modelContext.fetch(FetchDescriptor<StoredSyncMetadata>())
        let metadata = stored.compactMap(\.domainModel)
        guard metadata.count == stored.count,
              metadata.count == recordCount,
              metadata.filter({ $0.deletedAt != nil }).count == tombstoneCount,
              metadata.allSatisfy({
                  $0.localOwnerProfileID == profileID
                      && $0.ownerUserID == accountUserID
                      && $0.scope == .personal
                      && $0.householdID == nil
                      && ($0.serverVersion ?? 0) > 0
                      && $0.state == .synchronized
              }) else { return false }
        return try contentKeys(context: modelContext) == Set(metadata.filter { $0.deletedAt == nil }.map {
            StoredSyncMetadata.key(entity: $0.entity, recordID: $0.recordID)
        })
    }

    func replace(
        with snapshot: PersonalSyncCloudSnapshot,
        profileID: LocalProfileID
    ) throws {
        let existingMetadata = try modelContext.fetch(FetchDescriptor<StoredSyncMetadata>())
        guard existingMetadata.allSatisfy({ $0.localOwnerProfileID == profileID.rawValue }) else {
            throw PersonalSyncCloudReplacementError.localEvidenceChanged
        }
        let mutations = try supportedMutations(profileID: profileID)

        do {
            try modelContext.transaction {
                try modelContext.fetch(FetchDescriptor<StoredTask>()).forEach(modelContext.delete)
                try modelContext.fetch(FetchDescriptor<StoredHabit>()).forEach(modelContext.delete)
                try modelContext.fetch(FetchDescriptor<StoredHabitCompletion>()).forEach(modelContext.delete)
                try modelContext.fetch(FetchDescriptor<StoredPlayerProgress>()).forEach(modelContext.delete)
                try modelContext.fetch(FetchDescriptor<StoredGameUnlock>()).forEach(modelContext.delete)
                existingMetadata.forEach(modelContext.delete)
                mutations.forEach(modelContext.delete)

                snapshot.tasks.forEach { modelContext.insert(StoredTask(task: $0)) }
                snapshot.habits.forEach { modelContext.insert(StoredHabit(habit: $0)) }
                snapshot.completions.forEach { modelContext.insert(StoredHabitCompletion(completion: $0)) }
                snapshot.progress.forEach { modelContext.insert($0.model) }
                snapshot.unlocks.forEach { modelContext.insert($0.model) }
                for value in snapshot.metadata {
                    let stored = StoredSyncMetadata(
                        entity: value.entity,
                        recordID: value.recordID,
                        localOwnerProfileID: value.localOwnerProfileID,
                        updatedAt: value.updatedAt
                    )
                    stored.scopeValue = value.scope.rawValue
                    stored.ownerUserID = value.ownerUserID
                    stored.householdID = value.householdID
                    stored.serverVersion = value.serverVersion
                    stored.deletedAt = value.deletedAt
                    stored.stateValue = value.state.rawValue
                    stored.lastAcknowledgedAt = value.lastAcknowledgedAt
                    modelContext.insert(stored)
                }
                try modelContext.save()
            }
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    private func snapshot(context: ModelContext) throws -> PersonalSyncCloudSnapshot {
        let storedMetadata = try context.fetch(FetchDescriptor<StoredSyncMetadata>())
        let metadata = storedMetadata.compactMap(\.domainModel)
        guard metadata.count == storedMetadata.count else {
            throw PersonalSyncCloudReplacementError.invalidCloudSnapshot
        }
        return PersonalSyncCloudSnapshot(
            tasks: try context.fetch(FetchDescriptor<StoredTask>()).map(\.domainModel).sorted { $0.id.uuidString < $1.id.uuidString },
            habits: try context.fetch(FetchDescriptor<StoredHabit>()).map(\.domainModel).sorted { $0.id.uuidString < $1.id.uuidString },
            completions: try context.fetch(FetchDescriptor<StoredHabitCompletion>()).map(\.domainModel).sorted { $0.id.uuidString < $1.id.uuidString },
            progress: try context.fetch(FetchDescriptor<StoredPlayerProgress>()).map(PlayerProgressBackup.init).sorted { $0.recordID < $1.recordID },
            unlocks: try context.fetch(FetchDescriptor<StoredGameUnlock>()).map(GameUnlockBackup.init).sorted { $0.id < $1.id },
            metadata: metadata.sorted {
                if $0.entity.rawValue != $1.entity.rawValue { return $0.entity.rawValue < $1.entity.rawValue }
                return $0.recordID < $1.recordID
            }
        )
    }

    private func supportedMutations(profileID: LocalProfileID) throws -> [StoredLocalMutation] {
        let profile = profileID.rawValue
        return try modelContext.fetch(FetchDescriptor<StoredLocalMutation>(
            predicate: #Predicate { $0.profileIDValue == profile }
        )).filter { SyncEntity(rawValue: $0.entityValue) != nil }
    }

    private func contentKeys(context: ModelContext) throws -> Set<String> {
        var keys = Set(try context.fetch(FetchDescriptor<StoredTask>()).map {
            StoredSyncMetadata.key(entity: .task, recordID: $0.id.uuidString)
        })
        keys.formUnion(try context.fetch(FetchDescriptor<StoredHabit>()).map {
            StoredSyncMetadata.key(entity: .habit, recordID: $0.id.uuidString)
        })
        keys.formUnion(try context.fetch(FetchDescriptor<StoredHabitCompletion>()).map {
            StoredSyncMetadata.key(entity: .habitCompletion, recordID: $0.id.uuidString)
        })
        keys.formUnion(try context.fetch(FetchDescriptor<StoredPlayerProgress>()).map {
            StoredSyncMetadata.key(entity: .playerProgress, recordID: $0.recordID)
        })
        keys.formUnion(try context.fetch(FetchDescriptor<StoredGameUnlock>()).map {
            StoredSyncMetadata.key(entity: .gameUnlock, recordID: $0.id)
        })
        return keys
    }
}

enum PersonalSyncAcknowledgementError: Error, Equatable {
    case batchMismatch
    case preparationMismatch
    case unsupportedSchema
    case profileMismatch
    case duplicateMutation
    case acknowledgementCountMismatch
    case missingMutationID
    case unknownMutationID
    case duplicateAcknowledgement
    case identityMismatch
    case malformedAcknowledgement
    case localMutationMissing
    case metadataMissing
}

/// Applies a fully validated acknowledgement set in one SwiftData save. Nothing is
/// changed until the complete response has been checked against the sent batch.
@MainActor
final class PersonalSyncLocalStateStore {
    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func apply(
        _ result: PersonalSyncBatchResult,
        for batch: PersonalSyncBatch,
        localMutations: [LocalMutation],
        profileID: LocalProfileID,
        accountUserID: UUID,
        acknowledgedAt: Date
    ) throws {
        guard result.batchID == batch.batchID else {
            throw PersonalSyncAcknowledgementError.batchMismatch
        }
        guard result.preparationID == batch.preparationID else {
            throw PersonalSyncAcknowledgementError.preparationMismatch
        }
        guard result.schemaVersion == batch.schemaVersion, result.schemaVersion == 1 else {
            throw PersonalSyncAcknowledgementError.unsupportedSchema
        }
        guard localMutations.allSatisfy({ $0.profileID == profileID }) else {
            throw PersonalSyncAcknowledgementError.profileMismatch
        }

        let sentGroups = Dictionary(grouping: batch.mutations, by: \.clientMutationID)
        guard sentGroups.values.allSatisfy({ $0.count == 1 }),
              Set(localMutations.map(\.id)).count == localMutations.count else {
            throw PersonalSyncAcknowledgementError.duplicateMutation
        }
        let sentRecordKeys = batch.mutations.map {
            StoredSyncMetadata.key(entity: $0.entity, recordID: $0.recordID)
        }
        guard Set(sentRecordKeys).count == sentRecordKeys.count else {
            throw PersonalSyncAcknowledgementError.duplicateMutation
        }
        let sentByID = sentGroups.mapValues { $0[0] }
        guard Set(localMutations.map(\.id)) == Set(sentByID.keys),
              result.acknowledgements.count == batch.mutations.count else {
            throw PersonalSyncAcknowledgementError.acknowledgementCountMismatch
        }

        var acknowledgementByID: [UUID: PersonalSyncMutationAcknowledgement] = [:]
        for acknowledgement in result.acknowledgements {
            guard let mutationID = acknowledgement.clientMutationID else {
                throw PersonalSyncAcknowledgementError.missingMutationID
            }
            guard let sent = sentByID[mutationID] else {
                throw PersonalSyncAcknowledgementError.unknownMutationID
            }
            guard acknowledgementByID[mutationID] == nil else {
                throw PersonalSyncAcknowledgementError.duplicateAcknowledgement
            }
            guard acknowledgement.entity == sent.entity,
                  acknowledgement.recordID == sent.recordID else {
                throw PersonalSyncAcknowledgementError.identityMismatch
            }
            try validate(acknowledgement, highWaterRevision: result.highWaterRevision)
            acknowledgementByID[mutationID] = acknowledgement
        }
        guard acknowledgementByID.count == batch.mutations.count else {
            throw PersonalSyncAcknowledgementError.acknowledgementCountMismatch
        }

        let profile = profileID.rawValue
        let storedMutations = try modelContext.fetch(FetchDescriptor<StoredLocalMutation>(
            predicate: #Predicate { $0.profileIDValue == profile }
        ))
        let storedGroups = Dictionary(grouping: storedMutations, by: \.id)
        guard storedGroups.values.allSatisfy({ $0.count == 1 }) else {
            throw PersonalSyncAcknowledgementError.duplicateMutation
        }
        let storedByID = storedGroups.mapValues { $0[0] }
        guard localMutations.allSatisfy({ storedByID[$0.id] != nil }) else {
            throw PersonalSyncAcknowledgementError.localMutationMissing
        }

        let metadata = try modelContext.fetch(FetchDescriptor<StoredSyncMetadata>())
        let metadataGroups = Dictionary(grouping: metadata, by: \.key)
        guard metadataGroups.values.allSatisfy({ $0.count == 1 }) else {
            throw PersonalSyncAcknowledgementError.metadataMissing
        }
        let metadataByKey = metadataGroups.mapValues { $0[0] }
        for mutation in batch.mutations {
            let key = StoredSyncMetadata.key(entity: mutation.entity, recordID: mutation.recordID)
            guard let item = metadataByKey[key], item.localOwnerProfileID == profile else {
                throw PersonalSyncAcknowledgementError.metadataMissing
            }
        }

        for acknowledgement in result.acknowledgements {
            guard let mutationID = acknowledgement.clientMutationID,
                  let sent = sentByID[mutationID],
                  let stored = storedByID[mutationID],
                  let syncMetadata = metadataByKey[StoredSyncMetadata.key(
                    entity: sent.entity,
                    recordID: sent.recordID
                  )] else {
                preconditionFailure("The acknowledgement set was validated before mutation")
            }
            let successors = storedMutations.filter {
                $0.id != mutationID
                    && $0.entityValue == sent.entity.rawValue
                    && $0.recordID == sent.recordID
            }

            switch acknowledgement.status {
            case .applied:
                guard let serverVersion = acknowledgement.serverVersion else {
                    preconditionFailure("Applied acknowledgements require a server version")
                }
                syncMetadata.ownerUserID = accountUserID
                syncMetadata.serverVersion = serverVersion
                syncMetadata.lastAcknowledgedAt = acknowledgedAt
                modelContext.delete(stored)
                if successors.isEmpty {
                    syncMetadata.stateValue = SyncRecordState.synchronized.rawValue
                } else if sent.operation == .delete {
                    syncMetadata.stateValue = SyncRecordState.conflicted.rawValue
                    successors.forEach {
                        blockSuccessor($0, failureCode: "edited_after_remote_deletion")
                    }
                } else if successors.contains(where: {
                    $0.stateValue == LocalMutation.State.blocked.rawValue
                }) {
                    syncMetadata.stateValue = SyncRecordState.conflicted.rawValue
                } else {
                    successors.forEach { $0.baseServerVersion = serverVersion }
                    syncMetadata.stateValue = SyncRecordState.pendingUpload.rawValue
                }
            case .conflict:
                syncMetadata.stateValue = SyncRecordState.conflicted.rawValue
                markBlocked(stored, acknowledgement: acknowledgement, attemptedAt: acknowledgedAt)
                successors.forEach {
                    blockSuccessor($0, failureCode: "predecessor_conflict")
                }
            case .rejected:
                syncMetadata.stateValue = SyncRecordState.conflicted.rawValue
                markBlocked(stored, acknowledgement: acknowledgement, attemptedAt: acknowledgedAt)
                successors.forEach {
                    blockSuccessor($0, failureCode: "predecessor_rejected")
                }
            }
        }

        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    private func validate(
        _ acknowledgement: PersonalSyncMutationAcknowledgement,
        highWaterRevision: Int64
    ) throws {
        guard acknowledgement.ordinal > 0, highWaterRevision >= 0 else {
            throw PersonalSyncAcknowledgementError.malformedAcknowledgement
        }
        switch acknowledgement.status {
        case .applied:
            guard acknowledgement.failureCode == nil,
                  acknowledgement.deduplicated != nil,
                  let serverVersion = acknowledgement.serverVersion, serverVersion > 0,
                  let serverRevision = acknowledgement.serverRevision, serverRevision > 0,
                  serverRevision <= highWaterRevision,
                  acknowledgement.contentHash?.isEmpty == false else {
                throw PersonalSyncAcknowledgementError.malformedAcknowledgement
            }
        case .conflict:
            guard acknowledgement.failureCode?.isEmpty == false,
                  acknowledgement.serverVersion == nil,
                  acknowledgement.deduplicated == nil else {
                throw PersonalSyncAcknowledgementError.malformedAcknowledgement
            }
            if let revision = acknowledgement.serverRevision, revision > highWaterRevision {
                throw PersonalSyncAcknowledgementError.malformedAcknowledgement
            }
        case .rejected:
            guard acknowledgement.failureCode?.isEmpty == false,
                  acknowledgement.serverVersion == nil,
                  acknowledgement.serverRevision == nil,
                  acknowledgement.deduplicated == nil else {
                throw PersonalSyncAcknowledgementError.malformedAcknowledgement
            }
        }
    }

    private func markBlocked(
        _ mutation: StoredLocalMutation,
        acknowledgement: PersonalSyncMutationAcknowledgement,
        attemptedAt: Date
    ) {
        mutation.attemptCount += 1
        mutation.lastAttemptAt = attemptedAt
        mutation.nextAttemptAt = nil
        mutation.stateValue = LocalMutation.State.blocked.rawValue
        mutation.lastFailureCode = acknowledgement.failureCode ?? "invalid_acknowledgement"
    }

    private func blockSuccessor(_ mutation: StoredLocalMutation, failureCode: String) {
        mutation.nextAttemptAt = nil
        mutation.stateValue = LocalMutation.State.blocked.rawValue
        mutation.lastFailureCode = failureCode
    }
}

struct PersonalSyncExecutionPolicy: Equatable, Sendable {
    let allowRead: Bool
    let allowWrite: Bool

    static let disabled = PersonalSyncExecutionPolicy(allowRead: false, allowWrite: false)
    static let readWrite = PersonalSyncExecutionPolicy(allowRead: true, allowWrite: true)

    static var production: PersonalSyncExecutionPolicy {
        PersonalSyncExecutionPolicy(
            allowRead: TenoraFeatures.personalSyncReadEnabled,
            allowWrite: TenoraFeatures.personalSyncWriteEnabled
        )
    }
}

@MainActor
protocol PersonalSyncInboundChangeApplier: AnyObject {
    /// Must be idempotent. A cursor save can fail after this returns, causing replay.
    func apply(
        _ changes: [PersonalSyncServerChange],
        profileID: LocalProfileID,
        accountUserID: UUID
    ) throws
}

enum PersonalSyncReconciliationError: Error, Equatable {
    case invalidBootstrapSelection
    case bootstrapSessionBlocked
    case unsupportedChangeSchema
    case invalidChangePage
}

struct PersonalSyncReconciliationResult: Equatable, Sendable {
    let uploadedCount: Int
    let blockedBeforeUploadCount: Int
    let downloadedCount: Int
    let cursorRevision: Int64?

    static let noWork = PersonalSyncReconciliationResult(
        uploadedCount: 0,
        blockedBeforeUploadCount: 0,
        downloadedCount: 0,
        cursorRevision: nil
    )
}

enum PersonalSyncChangePageValidator {
    static func validate(_ page: PersonalSyncChangePage, afterRevision: Int64) throws {
        guard page.schemaVersion == PersonalSyncCursor.schemaVersion else {
            throw PersonalSyncReconciliationError.unsupportedChangeSchema
        }
        guard afterRevision >= 0,
              page.nextRevision >= afterRevision,
              page.highWaterRevision >= page.nextRevision,
              page.hasMore == (page.nextRevision < page.highWaterRevision) else {
            throw PersonalSyncReconciliationError.invalidChangePage
        }

        var previous = afterRevision
        for change in page.changes {
            guard change.revision > previous,
                  change.revision <= page.nextRevision,
                  change.serverVersion > 0,
                  !change.recordID.isEmpty,
                  !change.contentHash.isEmpty else {
                throw PersonalSyncReconciliationError.invalidChangePage
            }
            switch change.operation {
            case .upsert:
                guard change.deletedAt == nil,
                      change.payload != nil,
                      case .object = change.payload! else {
                    throw PersonalSyncReconciliationError.invalidChangePage
                }
            case .delete:
                guard change.deletedAt != nil, change.payload == nil else {
                    throw PersonalSyncReconciliationError.invalidChangePage
                }
            }
            previous = change.revision
        }
        if let lastRevision = page.changes.last?.revision {
            guard lastRevision == page.nextRevision else {
                throw PersonalSyncReconciliationError.invalidChangePage
            }
        } else if page.nextRevision != afterRevision {
            throw PersonalSyncReconciliationError.invalidChangePage
        }
    }
}

/// This coordinator is intentionally not connected to app startup or settings while
/// personal sync remains disabled. Its separate confirmation call is the mandatory UI
/// boundary for a future destructive replacement screen.
@MainActor
final class PersonalSyncCloudReplacementService {
    private let remote: any PersonalSyncRemoteService
    private let modelContext: ModelContext
    private let applier: PersonalSyncCloudReplacementApplier
    private let cursorRepository: PersonalSyncCursorRepository
    private let sessionRepository: PersonalSyncCloudReplacementSessionRepository
    private let profileID: LocalProfileID
    private let accountUserID: UUID
    private let selection: PersonalSyncBootstrapSelection
    private let report: PersonalSyncReconciliationReport
    private let selectedInventory: PersonalSyncServerInventory
    private let safetyArtifactDirectory: URL?
    private let policy: PersonalSyncExecutionPolicy
    private let makeSessionID: () -> UUID
    private let makeConfirmationID: () -> UUID

    init(
        remote: any PersonalSyncRemoteService,
        modelContext: ModelContext,
        applier: PersonalSyncCloudReplacementApplier,
        cursorRepository: PersonalSyncCursorRepository,
        sessionRepository: PersonalSyncCloudReplacementSessionRepository,
        profileID: LocalProfileID,
        accountUserID: UUID,
        selection: PersonalSyncBootstrapSelection,
        report: PersonalSyncReconciliationReport,
        selectedInventory: PersonalSyncServerInventory,
        safetyArtifactDirectory: URL? = nil,
        policy: PersonalSyncExecutionPolicy = .production,
        makeSessionID: @escaping () -> UUID = UUID.init,
        makeConfirmationID: @escaping () -> UUID = UUID.init
    ) {
        self.remote = remote
        self.modelContext = modelContext
        self.applier = applier
        self.cursorRepository = cursorRepository
        self.sessionRepository = sessionRepository
        self.profileID = profileID
        self.accountUserID = accountUserID
        self.selection = selection
        self.report = report
        self.selectedInventory = selectedInventory
        self.safetyArtifactDirectory = safetyArtifactDirectory
        self.policy = policy
        self.makeSessionID = makeSessionID
        self.makeConfirmationID = makeConfirmationID
    }

    @discardableResult
    func confirmReplacement(now: Date = Date()) throws -> PersonalSyncCloudReplacementSession {
        if let existing = try sessionRepository.load(accountUserID: accountUserID) {
            if existing.phase == .confirmed,
               (!existing.isBound(to: selection) || now > existing.expiresAt) {
                sessionRepository.clear()
            } else if existing.isBound(to: selection) {
                return existing
            } else {
                throw PersonalSyncCloudReplacementError.invalidSelection
            }
        }
        guard selection.choice == .useExistingCloud,
              PersonalSyncBootstrapPlanner.isCurrent(
                selection,
                profileID: profileID,
                accountUserID: accountUserID,
                localReport: report,
                serverInventory: selectedInventory
              ),
              try PersonalSyncPreparationService.contentEvidenceMatches(report, context: modelContext) else {
            throw PersonalSyncCloudReplacementError.invalidSelection
        }
        try PersonalSyncPreparationService.verifySafetyBackup(
            report,
            profileID: profileID,
            directory: safetyArtifactDirectory
        )
        guard let preparationID = selection.preparationID,
              let backupDigest = selection.localBackupDigest else {
            throw PersonalSyncCloudReplacementError.invalidSelection
        }
        let session = PersonalSyncCloudReplacementSession(
            schemaVersion: PersonalSyncCloudReplacementSession.schemaVersion,
            sessionID: makeSessionID(),
            confirmationID: makeConfirmationID(),
            profileID: profileID,
            accountUserID: accountUserID,
            preparationID: preparationID,
            backupDigest: backupDigest,
            serverInventory: selectedInventory,
            phase: .confirmed,
            confirmedAt: now,
            expiresAt: now.addingTimeInterval(15 * 60),
            updatedAt: now
        )
        try sessionRepository.save(session)
        return session
    }

    func replace(now: Date = Date()) async throws -> PersonalSyncCloudReplacementResult {
        guard policy.allowRead else {
            throw PersonalSyncCloudReplacementError.executionDisabled
        }
        guard var session = try sessionRepository.load(accountUserID: accountUserID) else {
            throw PersonalSyncCloudReplacementError.confirmationMissing
        }
        guard session.isBound(to: selection) else {
            throw PersonalSyncCloudReplacementError.invalidSelection
        }
        if session.phase == .complete {
            return try finalize(session, now: now, wasAlreadyApplied: true)
        }
        if session.phase == .localApplied {
            return try finalize(session, now: now, wasAlreadyApplied: true)
        }

        let freshInventory = try await remote.fetchPersonalSyncInventory()
        if freshInventory != session.serverInventory {
            if session.phase == .applying,
               try applier.looksApplied(
                recordCount: session.serverInventory.recordCount,
                tombstoneCount: session.serverInventory.tombstoneCount,
                profileID: profileID,
                accountUserID: accountUserID
               ) {
                session = session.updating(phase: .localApplied, at: now)
                try sessionRepository.save(session)
                return try finalize(session, now: now, wasAlreadyApplied: true)
            }
            throw PersonalSyncCloudReplacementError.cloudChanged
        }

        let changes = try await downloadSnapshot(expectedHighWater: session.serverInventory.highWaterRevision)
        let currentChanges = try PersonalSyncCloudSnapshotValidator.validate(
            changes,
            against: session.serverInventory
        )
        let snapshot = try applier.stage(
            currentChanges,
            profileID: profileID,
            accountUserID: accountUserID
        )

        switch session.phase {
        case .confirmed:
            guard now <= session.expiresAt else {
                throw PersonalSyncCloudReplacementError.confirmationExpired
            }
            guard try PersonalSyncPreparationService.contentEvidenceMatches(report, context: modelContext) else {
                throw PersonalSyncCloudReplacementError.localEvidenceChanged
            }
            try PersonalSyncPreparationService.verifySafetyBackup(
                report,
                profileID: profileID,
                directory: safetyArtifactDirectory
            )
            session = session.updating(phase: .applying, at: now)
            try sessionRepository.save(session)
            try applier.replace(with: snapshot, profileID: profileID)
        case .applying:
            if !(try applier.currentMatches(snapshot, profileID: profileID)) {
                guard try PersonalSyncPreparationService.contentEvidenceMatches(report, context: modelContext) else {
                    throw PersonalSyncCloudReplacementError.localEvidenceChanged
                }
                try PersonalSyncPreparationService.verifySafetyBackup(
                    report,
                    profileID: profileID,
                    directory: safetyArtifactDirectory
                )
                try applier.replace(with: snapshot, profileID: profileID)
            }
        case .localApplied, .complete:
            preconditionFailure("Terminal replacement phases return before downloading")
        }

        session = session.updating(phase: .localApplied, at: now)
        try sessionRepository.save(session)
        return try finalize(session, now: now, wasAlreadyApplied: false)
    }

    private func downloadSnapshot(expectedHighWater: Int64) async throws -> [PersonalSyncServerChange] {
        var afterRevision: Int64 = 0
        var changes: [PersonalSyncServerChange] = []
        var pageCount = 0
        repeat {
            pageCount += 1
            guard pageCount <= 10_000 else {
                throw PersonalSyncCloudReplacementError.excessivePages
            }
            let page = try await remote.readPersonalSyncChanges(afterRevision: afterRevision, limit: 500)
            try PersonalSyncChangePageValidator.validate(page, afterRevision: afterRevision)
            guard page.highWaterRevision == expectedHighWater else {
                throw PersonalSyncCloudReplacementError.cloudChanged
            }
            changes.append(contentsOf: page.changes)
            afterRevision = page.nextRevision
            if !page.hasMore { break }
        } while true
        guard afterRevision == expectedHighWater else {
            throw PersonalSyncCloudReplacementError.invalidCloudSnapshot
        }
        return changes
    }

    private func finalize(
        _ session: PersonalSyncCloudReplacementSession,
        now: Date,
        wasAlreadyApplied: Bool
    ) throws -> PersonalSyncCloudReplacementResult {
        let revision = session.serverInventory.highWaterRevision
        try cursorRepository.save(PersonalSyncCursor(
            profileID: profileID,
            accountUserID: accountUserID,
            revision: revision,
            highWaterRevision: revision,
            updatedAt: now
        ))
        let completed = session.updating(phase: .complete, at: now)
        try sessionRepository.save(completed)
        return result(for: completed, wasAlreadyApplied: wasAlreadyApplied)
    }

    private func result(
        for session: PersonalSyncCloudReplacementSession,
        wasAlreadyApplied: Bool
    ) -> PersonalSyncCloudReplacementResult {
        PersonalSyncCloudReplacementResult(
            recordCount: session.serverInventory.recordCount,
            tombstoneCount: session.serverInventory.tombstoneCount,
            cursorRevision: session.serverInventory.highWaterRevision,
            wasAlreadyApplied: wasAlreadyApplied
        )
    }
}

/// A deterministic, injected coordinator. The app constructs it only after user consent;
/// the three emergency feature gates can still make production execution inert.
@MainActor
final class PersonalSyncReconciliationCoordinator {
    private let remote: any PersonalSyncRemoteService
    private let outbox: MutationOutbox
    private let localState: PersonalSyncLocalStateStore
    private let cursorRepository: PersonalSyncCursorRepository
    private let inboundApplier: PersonalSyncInboundChangeApplier
    private let profileID: LocalProfileID
    private let accountUserID: UUID
    private let selection: PersonalSyncBootstrapSelection
    private let currentLocalReport: PersonalSyncReconciliationReport?
    private let currentServerInventory: PersonalSyncServerInventory?
    private let bootstrapSessionRepository: PersonalSyncBootstrapSessionRepository?
    private let cloudReplacementSession: PersonalSyncCloudReplacementSession?
    private let policy: PersonalSyncExecutionPolicy
    private let makeBatchID: () -> UUID

    init(
        remote: any PersonalSyncRemoteService,
        outbox: MutationOutbox,
        localState: PersonalSyncLocalStateStore,
        cursorRepository: PersonalSyncCursorRepository,
        inboundApplier: PersonalSyncInboundChangeApplier,
        profileID: LocalProfileID,
        accountUserID: UUID,
        selection: PersonalSyncBootstrapSelection,
        currentLocalReport: PersonalSyncReconciliationReport? = nil,
        currentServerInventory: PersonalSyncServerInventory? = nil,
        bootstrapSessionRepository: PersonalSyncBootstrapSessionRepository? = nil,
        cloudReplacementSession: PersonalSyncCloudReplacementSession? = nil,
        policy: PersonalSyncExecutionPolicy = .production,
        makeBatchID: @escaping () -> UUID = UUID.init
    ) {
        self.remote = remote
        self.outbox = outbox
        self.localState = localState
        self.cursorRepository = cursorRepository
        self.inboundApplier = inboundApplier
        self.profileID = profileID
        self.accountUserID = accountUserID
        self.selection = selection
        self.currentLocalReport = currentLocalReport
        self.currentServerInventory = currentServerInventory
        self.bootstrapSessionRepository = bootstrapSessionRepository
        self.cloudReplacementSession = cloudReplacementSession
        self.policy = policy
        self.makeBatchID = makeBatchID
    }

    func reconcile(now: Date = Date()) async throws -> PersonalSyncReconciliationResult {
        guard selection.choice != .deviceOnly else { return .noWork }
        guard selection.profileID == profileID,
              selection.accountUserID == accountUserID,
              let preparationID = selection.preparationID else {
            throw PersonalSyncReconciliationError.invalidBootstrapSelection
        }
        guard policy.allowRead || policy.allowWrite else { return .noWork }
        var bootstrapSession = try bootstrapSessionRepository?.load(accountUserID: accountUserID)
        if let session = bootstrapSession {
            guard session.isBound(to: selection) else {
                throw PersonalSyncReconciliationError.invalidBootstrapSelection
            }
            bootstrapSession = try refreshBootstrapProgress(session, now: now)
            if bootstrapSession?.phase == .blocked {
                throw PersonalSyncReconciliationError.bootstrapSessionBlocked
            }
        } else if let cloudReplacementSession {
            guard cloudReplacementSession.phase == .complete,
                  cloudReplacementSession.isBound(to: selection) else {
                throw PersonalSyncReconciliationError.invalidBootstrapSelection
            }
        } else {
            if bootstrapSessionRepository != nil, selection.choice == .uploadThisDevice {
                throw PersonalSyncReconciliationError.invalidBootstrapSelection
            }
            guard PersonalSyncBootstrapPlanner.isCurrent(
                selection,
                profileID: profileID,
                accountUserID: accountUserID,
                localReport: currentLocalReport,
                serverInventory: currentServerInventory
            ) else {
                throw PersonalSyncReconciliationError.invalidBootstrapSelection
            }
        }

        var uploadedCount = 0
        var blockedCount = 0
        if policy.allowWrite {
            let leaseID = MutationUploadLease.activeProcessID
            try outbox.recoverInterruptedClaims(
                profileID: profileID,
                activeLeaseID: leaseID,
                staleBefore: now.addingTimeInterval(-MutationUploadLease.staleInterval)
            )
            let pending = try outbox.pending(profileID: profileID)
            let bootstrapMutationIDs = bootstrapSession.map { Set($0.mutationIDs) }
            var recordHeads: Set<String> = []
            let oldestPerRecord = pending.filter { mutation in
                guard let entity = SyncEntity(rawValue: mutation.entity.rawValue) else {
                    return false
                }
                return recordHeads.insert(StoredSyncMetadata.key(
                    entity: entity,
                    recordID: mutation.recordID
                )).inserted
            }
            let eligible = oldestPerRecord.filter { mutation in
                guard mutation.state == .pending || mutation.state == .retryScheduled,
                      mutation.nextAttemptAt == nil || mutation.nextAttemptAt! <= now else {
                    return false
                }
                if let session = bootstrapSession {
                    switch session.phase {
                    case .uploading:
                        return bootstrapMutationIDs?.contains(mutation.id) == true
                    case .complete:
                        return true
                    case .awaitingDownload, .downloading, .blocked:
                        return false
                    }
                }
                return true
            }
            let readyIDs = eligible.map(\.id).prefix(100)
            let claimed: [LocalMutation]
            if readyIDs.isEmpty {
                claimed = []
            } else {
                claimed = try outbox.claim(
                    ids: Array(readyIDs),
                    profileID: profileID,
                    leaseID: leaseID,
                    claimedAt: now
                )
            }
            var localMutations: [LocalMutation] = []
            var serverMutations: [PersonalSyncServerMutation] = []
            for mutation in claimed {
                do {
                    serverMutations.append(try PersonalSyncMutationEncoder.serverMutation(from: mutation))
                    localMutations.append(mutation)
                } catch {
                    try outbox.recordAttempt(
                        ids: [mutation.id],
                        profileID: profileID,
                        attemptedAt: now,
                        outcome: .blocked(failureCode: "invalid_local_mutation")
                    )
                    blockedCount += 1
                }
            }

            if !serverMutations.isEmpty {
                let batch = PersonalSyncBatch(
                    batchID: makeBatchID(),
                    preparationID: preparationID,
                    mutations: serverMutations
                )
                do {
                    let result = try await remote.applyPersonalSyncBatch(batch)
                    try localState.apply(
                        result,
                        for: batch,
                        localMutations: localMutations,
                        profileID: profileID,
                        accountUserID: accountUserID,
                        acknowledgedAt: now
                    )
                    uploadedCount = result.acknowledgements.filter { $0.status == .applied }.count
                    if let session = bootstrapSession {
                        bootstrapSession = try refreshBootstrapProgress(
                            session,
                            highWaterRevision: result.highWaterRevision,
                            now: now
                        )
                    }
                } catch let error as PersonalSyncAcknowledgementError {
                    // A malformed server reply is not a transport failure. Leave every
                    // unacknowledged mutation untouched so a later audited build can recover.
                    throw error
                } catch {
                    try outbox.recordAttempt(
                        ids: Set(localMutations.map(\.id)),
                        profileID: profileID,
                        attemptedAt: now,
                        outcome: .retryable(failureCode: "personal_sync_transport")
                    )
                    throw error
                }
            }
        }

        var downloadedCount = 0
        var cursorRevision: Int64?
        let sessionAllowsDownload = bootstrapSession.map {
            [.awaitingDownload, .downloading, .complete].contains($0.phase)
        } ?? true
        if policy.allowRead, sessionAllowsDownload {
            let current = try cursorRepository.load(accountUserID: accountUserID)
            let afterRevision = current?.revision ?? 0
            let page = try await remote.readPersonalSyncChanges(afterRevision: afterRevision, limit: 200)
            try PersonalSyncChangePageValidator.validate(page, afterRevision: afterRevision)
            if !page.changes.isEmpty {
                try inboundApplier.apply(
                    page.changes,
                    profileID: profileID,
                    accountUserID: accountUserID
                )
                downloadedCount = page.changes.count
            }
            let cursor = PersonalSyncCursor(
                profileID: profileID,
                accountUserID: accountUserID,
                revision: page.nextRevision,
                highWaterRevision: page.highWaterRevision,
                updatedAt: now
            )
            try cursorRepository.save(cursor)
            cursorRevision = cursor.revision
            if let session = bootstrapSession,
               session.phase == .awaitingDownload || session.phase == .downloading {
                let nextPhase: PersonalSyncBootstrapSessionPhase = page.hasMore ? .downloading : .complete
                let updated = session.updating(
                    lastServerHighWaterRevision: max(
                        session.lastServerHighWaterRevision,
                        page.highWaterRevision
                    ),
                    phase: nextPhase,
                    at: max(now, session.updatedAt)
                )
                try bootstrapSessionRepository?.save(updated)
                bootstrapSession = updated
            }
        }

        return PersonalSyncReconciliationResult(
            uploadedCount: uploadedCount,
            blockedBeforeUploadCount: blockedCount,
            downloadedCount: downloadedCount,
            cursorRevision: cursorRevision
        )
    }

    private func refreshBootstrapProgress(
        _ session: PersonalSyncBootstrapSession,
        highWaterRevision: Int64? = nil,
        now: Date
    ) throws -> PersonalSyncBootstrapSession {
        guard session.phase == .uploading else { return session }
        let snapshotIDs = Set(session.mutationIDs)
        let remaining = try outbox.pending(profileID: profileID).filter {
            snapshotIDs.contains($0.id)
        }
        let blocked = remaining.filter { $0.state == .blocked }.count
        let confirmed = session.mutationCount - remaining.count
        let phase: PersonalSyncBootstrapSessionPhase
        if blocked > 0 {
            phase = .blocked
        } else if remaining.isEmpty {
            phase = .awaitingDownload
        } else {
            phase = .uploading
        }
        let updated = session.updating(
            confirmedMutationCount: confirmed,
            blockedMutationCount: blocked,
            lastServerHighWaterRevision: max(
                session.lastServerHighWaterRevision,
                highWaterRevision ?? session.lastServerHighWaterRevision
            ),
            phase: phase,
            at: max(now, session.updatedAt)
        )
        if updated != session {
            try bootstrapSessionRepository?.save(updated)
        }
        return updated
    }

}
