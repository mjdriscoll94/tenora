import SwiftData
import XCTest
@testable import Tenora

@MainActor
final class PersonalSyncFoundationTests: XCTestCase {
    func testVersionOneStoreMigratesToV2WithoutChangingContent() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "TenoraPhase4Migration-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "Tenora.store")
        let task = TenoraTask(title: "Preserve me", notes: "Still private")

        do {
            let schema = Schema(versionedSchema: TenoraSchemaV1.self)
            let configuration = ModelConfiguration("Tenora", schema: schema, url: storeURL, allowsSave: true)
            let v1 = try ModelContainer(for: schema, configurations: configuration)
            v1.mainContext.insert(StoredTask(task: task))
            try v1.mainContext.save()
        }

        let v2 = try TenoraModelContainerFactory.make(at: storeURL)
        XCTAssertEqual(try v2.mainContext.fetch(FetchDescriptor<StoredTask>()).map(\.domainModel), [task])
        XCTAssertTrue(try v2.mainContext.fetch(FetchDescriptor<StoredSyncMetadata>()).isEmpty)

        let report = try PersonalSyncMetadataStore(modelContext: v2.mainContext).backfill(profileID: .offline)
        XCTAssertEqual(report.metadataCreatedCount, 1)
        XCTAssertEqual(try PersonalSyncMetadataStore(modelContext: v2.mainContext).allMetadata().first?.state, .localOnly)
    }

    func testBackfillInventoriesExistingRecordsAsPrivateLocalOnlyData() throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let profile = LocalProfileID(rawValue: "adult-a")
        let task = TenoraTask(title: "Private task", notes: "Never include this in diagnostics")
        let habit = Habit(name: "Private habit")
        let completion = HabitCompletion(habitID: habit.id, completionDate: Date(), xpAwarded: 0)
        container.mainContext.insert(StoredTask(task: task))
        container.mainContext.insert(StoredHabit(habit: habit))
        container.mainContext.insert(StoredHabitCompletion(completion: completion))
        container.mainContext.insert(StoredPlayerProgress())
        container.mainContext.insert(StoredGameUnlock(id: "legacy-item", kind: "retired"))
        try container.mainContext.save()

        let store = PersonalSyncMetadataStore(modelContext: container.mainContext)
        let report = try store.backfill(profileID: profile)
        let metadata = try store.allMetadata()

        XCTAssertEqual(report.recordCount, 5)
        XCTAssertEqual(report.metadataCreatedCount, 5)
        XCTAssertEqual(Set(metadata.map(\.entity)), Set(SyncEntity.allCases))
        XCTAssertTrue(metadata.allSatisfy { $0.scope == .personal })
        XCTAssertTrue(metadata.allSatisfy { $0.localOwnerProfileID == profile })
        XCTAssertTrue(metadata.allSatisfy { $0.ownerUserID == nil && $0.householdID == nil })
        XCTAssertTrue(metadata.allSatisfy { $0.state == .localOnly })
        XCTAssertTrue(metadata.allSatisfy { $0.serverVersion == nil && $0.lastAcknowledgedAt == nil })
    }

    func testBackfillIsIdempotent() throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        container.mainContext.insert(StoredTask(task: TenoraTask(title: "One")))
        try container.mainContext.save()
        let store = PersonalSyncMetadataStore(modelContext: container.mainContext)

        XCTAssertEqual(try store.backfill(profileID: .offline).metadataCreatedCount, 1)
        let second = try store.backfill(profileID: .offline)

        XCTAssertEqual(second.metadataCreatedCount, 0)
        XCTAssertEqual(second.metadataAlreadyPresentCount, 1)
        XCTAssertEqual(try store.allMetadata().count, 1)
    }

    func testRepositoryMaintainsMetadataAndDeletionTombstoneWithoutEnablingUpload() async throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let profile = LocalProfileID(rawValue: "adult-b")
        let repository = SwiftDataTaskRepository(modelContext: container.mainContext, profileID: profile)
        let task = TenoraTask(title: "Keep private")

        try await repository.save(task)
        var metadata = try PersonalSyncMetadataStore(modelContext: container.mainContext).allMetadata()
        XCTAssertEqual(metadata.count, 1)
        XCTAssertNil(metadata[0].deletedAt)
        XCTAssertEqual(metadata[0].state, .localOnly)

        try await repository.delete(id: task.id)
        metadata = try PersonalSyncMetadataStore(modelContext: container.mainContext).allMetadata()
        XCTAssertEqual(metadata.count, 1)
        XCTAssertNotNil(metadata[0].deletedAt)
        XCTAssertEqual(metadata[0].state, .localOnly)
    }

    func testPlayerProgressUpdateStagesWithItsMetadataInOneSave() throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let profile = LocalProfileID(rawValue: "progress-journal-profile")
        let outbox = SwiftDataMutationOutbox(modelContext: container.mainContext)
        let repository = SwiftDataHabitRepository(
            modelContext: container.mainContext,
            profileID: profile,
            outbox: outbox
        )
        let progress = PlayerProgress(totalCompletions: 9, currentMomentum: 3)

        try repository.savePlayerProgress(progress)

        let mutation = try XCTUnwrap(outbox.pending(profileID: profile).first)
        XCTAssertEqual(mutation.entity, .playerProgress)
        XCTAssertEqual(mutation.recordID, "local-player")
        XCTAssertEqual(
            try mutation.payload.map { try JSONDecoder().decode(PlayerProgress.self, from: $0) },
            progress
        )
        let metadata = try XCTUnwrap(PersonalSyncMetadataStore(modelContext: container.mainContext)
            .allMetadata().first)
        XCTAssertEqual(metadata.entity, .playerProgress)
        XCTAssertEqual(metadata.recordID, "local-player")
        XCTAssertEqual(metadata.state, .localOnly)
    }

    func testMutableVersionMismatchAndDeletionRequireVisibleConflict() {
        let mismatch = PersonalSyncConflictRule.resolution(
            entity: .task,
            recordID: "task",
            baseServerVersion: 1,
            currentServerVersion: 2,
            remoteDeleted: false
        )
        let deleted = PersonalSyncConflictRule.resolution(
            entity: .habit,
            recordID: "habit",
            baseServerVersion: 2,
            currentServerVersion: 2,
            remoteDeleted: true
        )
        let immutableEvent = PersonalSyncConflictRule.resolution(
            entity: .habitCompletion,
            recordID: "completion",
            baseServerVersion: nil,
            currentServerVersion: 99,
            remoteDeleted: false
        )

        if case .failure(let conflict) = mismatch {
            XCTAssertEqual(conflict, .incompatibleEdit(entity: .task, recordID: "task"))
        } else {
            XCTFail("A mutable version mismatch must remain visible")
        }
        if case .failure(let conflict) = deleted {
            XCTAssertEqual(conflict, .editedAfterRemoteDeletion(entity: .habit, recordID: "habit"))
        } else {
            XCTFail("An edit after remote deletion must remain visible")
        }
        XCTAssertNoThrow(try immutableEvent.get())
    }

    func testPreparationCreatesVerifiedBackupAndContentFreeReport() throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let profile = LocalProfileID(rawValue: "private-adult-profile")
        let recordDate = Date(timeIntervalSince1970: 1_799_999_000)
        let task = TenoraTask(
            title: "Extremely private task",
            notes: "Never expose this note",
            createdAt: recordDate
        )
        let habit = Habit(name: "Private health routine", createdAt: recordDate)
        let completion = HabitCompletion(
            habitID: habit.id,
            completionDate: recordDate,
            xpAwarded: 0,
            createdAt: recordDate
        )
        container.mainContext.insert(StoredTask(task: task))
        container.mainContext.insert(StoredHabit(habit: habit))
        container.mainContext.insert(StoredHabitCompletion(completion: completion))
        try container.mainContext.save()
        _ = try PersonalSyncMetadataStore(modelContext: container.mainContext).backfill(profileID: profile)

        let outbox = SwiftDataMutationOutbox(modelContext: container.mainContext)
        let mutation = LocalMutation(
            profileID: profile,
            entity: .task,
            recordID: task.id.uuidString,
            operation: .upsert,
            payload: Data("private mutation payload".utf8)
        )
        try outbox.enqueue(mutation)

        let directory = FileManager.default.temporaryDirectory
            .appending(path: "TenoraSyncPreparation-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let preparedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let artifacts = try PersonalSyncPreparationService.prepare(
            context: container.mainContext,
            transitionPlans: [],
            profileID: profile,
            now: preparedAt,
            directory: directory
        )

        XCTAssertTrue(FileManager.default.fileExists(atPath: artifacts.backupURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: artifacts.reportURL.path))
        XCTAssertTrue(artifacts.report.isReady)
        XCTAssertEqual(artifacts.report.preparedAt, preparedAt)
        XCTAssertEqual(artifacts.report.contentRecordCount, 3)
        XCTAssertEqual(artifacts.report.metadataRecordCount, 3)
        XCTAssertEqual(artifacts.report.journal.mutationCount, 1)
        XCTAssertEqual(artifacts.report.journal.pendingCount, 1)
        XCTAssertTrue(artifacts.report.issues.isEmpty)

        let backup = try TenoraDataArchive.decode(Data(contentsOf: artifacts.backupURL))
        XCTAssertEqual(backup.tasks, [task])
        XCTAssertEqual(backup.habits, [habit])
        XCTAssertEqual(backup.habitCompletions, [completion])

        let reportData = try Data(contentsOf: artifacts.reportURL)
        let reportText = try XCTUnwrap(String(data: reportData, encoding: .utf8))
        XCTAssertFalse(reportText.contains(task.title))
        XCTAssertFalse(reportText.contains(task.notes))
        XCTAssertFalse(reportText.contains(habit.name))
        XCTAssertFalse(reportText.contains(task.id.uuidString))
        XCTAssertFalse(reportText.contains(profile.rawValue))
        XCTAssertFalse(reportText.contains("private mutation payload"))

        let refreshed = try PersonalSyncPreparationService.prepare(
            context: container.mainContext,
            transitionPlans: [],
            profileID: profile,
            now: preparedAt.addingTimeInterval(60),
            directory: directory
        )
        XCTAssertEqual(
            refreshed.report.entities.map(\.identifierDigest),
            artifacts.report.entities.map(\.identifierDigest)
        )
        XCTAssertEqual(
            refreshed.report.entities.map(\.contentDigest),
            artifacts.report.entities.map(\.contentDigest)
        )
        XCTAssertEqual(refreshed.report.journal.mutationDigest, artifacts.report.journal.mutationDigest)
        XCTAssertEqual(
            try PersonalSyncPreparationService.latestReport(profileID: profile, directory: directory),
            refreshed.report
        )
        try PersonalSyncPreparationService.removeArtifacts(profileID: profile, directory: directory)
        XCTAssertFalse(FileManager.default.fileExists(atPath: artifacts.backupURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: artifacts.reportURL.path))
        XCTAssertNil(try PersonalSyncPreparationService.latestReport(profileID: profile, directory: directory))
    }

    func testPreparationSavesBackupButBlocksReadinessWhenReconciliationFindsIssues() throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let profile = LocalProfileID(rawValue: "expected-profile")
        let task = TenoraTask(title: "Inventoried")
        container.mainContext.insert(StoredTask(task: task))
        try container.mainContext.save()
        _ = try PersonalSyncMetadataStore(modelContext: container.mainContext).backfill(profileID: profile)

        let metadata = try XCTUnwrap(
            container.mainContext.fetch(FetchDescriptor<StoredSyncMetadata>()).first
        )
        metadata.localOwnerProfileID = "different-profile"
        metadata.scopeValue = SyncRecordScope.household.rawValue
        let orphan = StoredSyncMetadata(
            entity: .habit,
            recordID: UUID().uuidString,
            localOwnerProfileID: profile,
            updatedAt: Date()
        )
        container.mainContext.insert(orphan)
        container.mainContext.insert(StoredHabit(habit: Habit(name: "Missing metadata")))
        try container.mainContext.save()

        let directory = FileManager.default.temporaryDirectory
            .appending(path: "TenoraSyncPreparationIssues-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let artifacts = try PersonalSyncPreparationService.prepare(
            context: container.mainContext,
            transitionPlans: [],
            profileID: profile,
            directory: directory
        )

        XCTAssertTrue(FileManager.default.fileExists(atPath: artifacts.backupURL.path))
        XCTAssertFalse(artifacts.report.isReady)
        XCTAssertTrue(artifacts.report.issues.contains(.missingMetadata))
        XCTAssertTrue(artifacts.report.issues.contains(.orphanedLiveMetadata))
        XCTAssertTrue(artifacts.report.issues.contains(.profileMismatch))
        XCTAssertTrue(artifacts.report.issues.contains(.scopeMismatch))
    }

    func testBootstrapPlannerAllowsDeviceOnlyWithoutAccountOrCloudEvidence() throws {
        let profile = LocalProfileID(rawValue: "device-only")
        let decidedAt = Date(timeIntervalSince1970: 1_800_001_000)

        let selection = try PersonalSyncBootstrapPlanner.selection(
            choice: .deviceOnly,
            profileID: profile,
            accountUserID: nil,
            localReport: nil,
            serverInventory: nil,
            now: decidedAt
        )

        XCTAssertEqual(selection.choice, .deviceOnly)
        XCTAssertEqual(selection.profileID, profile)
        XCTAssertNil(selection.accountUserID)
        XCTAssertEqual(selection.decidedAt, decidedAt)
        XCTAssertTrue(PersonalSyncBootstrapPlanner.isCurrent(
            selection,
            profileID: profile,
            accountUserID: nil,
            localReport: nil,
            serverInventory: nil
        ))
        XCTAssertFalse(PersonalSyncBootstrapPlanner.isCurrent(
            selection,
            profileID: LocalProfileID(rawValue: "another-device"),
            accountUserID: nil,
            localReport: nil,
            serverInventory: nil
        ))
    }

    func testAutomaticBootstrapDecisionNeedsInputOnlyForCompetingCopies() {
        let emptyCloud = serverInventory(recordCount: 0, fingerprint: "empty", revision: 0)
        let populatedCloud = serverInventory(recordCount: 4, fingerprint: "existing", revision: 9)

        XCTAssertEqual(
            PersonalSyncBootstrapPlanner.automaticDecision(
                localRecordCount: 8,
                serverInventory: emptyCloud
            ),
            .uploadDevice
        )
        XCTAssertEqual(
            PersonalSyncBootstrapPlanner.automaticDecision(
                localRecordCount: 0,
                serverInventory: populatedCloud
            ),
            .adoptCloudAutomatically
        )
        XCTAssertEqual(
            PersonalSyncBootstrapPlanner.automaticDecision(
                localRecordCount: 8,
                serverInventory: populatedCloud
            ),
            .resolveCompetingCopies
        )
    }

    func testBootstrapPlannerNeverSilentlyOverwritesOrCombinesStartingCopies() throws {
        let profile = LocalProfileID(rawValue: "adult-sync")
        let accountID = UUID()
        let report = readyReport()
        let emptyCloud = serverInventory(recordCount: 0, fingerprint: "empty", revision: 0)
        let existingCloud = serverInventory(recordCount: 4, fingerprint: "existing", revision: 9)

        XCTAssertThrowsError(try PersonalSyncBootstrapPlanner.selection(
            choice: .uploadThisDevice,
            profileID: profile,
            accountUserID: accountID,
            localReport: report,
            serverInventory: existingCloud
        )) { XCTAssertEqual($0 as? PersonalSyncBootstrapError, .cloudMustBeEmpty) }

        XCTAssertThrowsError(try PersonalSyncBootstrapPlanner.selection(
            choice: .useExistingCloud,
            profileID: profile,
            accountUserID: accountID,
            localReport: report,
            serverInventory: emptyCloud
        )) { XCTAssertEqual($0 as? PersonalSyncBootstrapError, .cloudCopyRequired) }

        XCTAssertNoThrow(try PersonalSyncBootstrapPlanner.selection(
            choice: .uploadThisDevice,
            profileID: profile,
            accountUserID: accountID,
            localReport: report,
            serverInventory: emptyCloud
        ))
        XCTAssertNoThrow(try PersonalSyncBootstrapPlanner.selection(
            choice: .useExistingCloud,
            profileID: profile,
            accountUserID: accountID,
            localReport: report,
            serverInventory: existingCloud
        ))
    }

    func testCloudBootstrapChoiceRequiresAccountReadyBackupAndInventory() {
        let profile = LocalProfileID(rawValue: "required-evidence")
        let accountID = UUID()
        let report = readyReport()
        let inventory = serverInventory(recordCount: 0, fingerprint: "empty", revision: 0)

        XCTAssertThrowsError(try PersonalSyncBootstrapPlanner.selection(
            choice: .uploadThisDevice,
            profileID: profile,
            accountUserID: nil,
            localReport: report,
            serverInventory: inventory
        )) { XCTAssertEqual($0 as? PersonalSyncBootstrapError, .signInRequired) }
        XCTAssertThrowsError(try PersonalSyncBootstrapPlanner.selection(
            choice: .uploadThisDevice,
            profileID: profile,
            accountUserID: accountID,
            localReport: nil,
            serverInventory: inventory
        )) { XCTAssertEqual($0 as? PersonalSyncBootstrapError, .safetyBackupRequired) }
        XCTAssertThrowsError(try PersonalSyncBootstrapPlanner.selection(
            choice: .uploadThisDevice,
            profileID: profile,
            accountUserID: accountID,
            localReport: report,
            serverInventory: nil
        )) { XCTAssertEqual($0 as? PersonalSyncBootstrapError, .serverInventoryRequired) }
    }

    func testCloudBootstrapChoiceIsBoundToAccountBackupAndServerEvidence() throws {
        let profile = LocalProfileID(rawValue: "bound-choice")
        let accountID = UUID()
        let report = readyReport()
        let inventory = serverInventory(recordCount: 0, fingerprint: "server-a", revision: 3)
        let selection = try PersonalSyncBootstrapPlanner.selection(
            choice: .uploadThisDevice,
            profileID: profile,
            accountUserID: accountID,
            localReport: report,
            serverInventory: inventory
        )

        XCTAssertTrue(PersonalSyncBootstrapPlanner.isCurrent(
            selection,
            profileID: profile,
            accountUserID: accountID,
            localReport: report,
            serverInventory: inventory
        ))
        XCTAssertFalse(PersonalSyncBootstrapPlanner.isCurrent(
            selection,
            profileID: profile,
            accountUserID: UUID(),
            localReport: report,
            serverInventory: inventory
        ))
        XCTAssertFalse(PersonalSyncBootstrapPlanner.isCurrent(
            selection,
            profileID: profile,
            accountUserID: accountID,
            localReport: readyReport(backupDigest: "new-backup"),
            serverInventory: inventory
        ))
        XCTAssertFalse(PersonalSyncBootstrapPlanner.isCurrent(
            selection,
            profileID: profile,
            accountUserID: accountID,
            localReport: report,
            serverInventory: serverInventory(recordCount: 0, fingerprint: "server-b", revision: 4)
        ))
    }

    func testBootstrapRepositoryIsProfileIsolatedAndRejectsMismatchedProfile() throws {
        let suiteName = "PersonalSyncBootstrapTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let profileA = LocalProfileID(rawValue: "profile-a")
        let profileB = LocalProfileID(rawValue: "profile-b")
        let repositoryA = UserDefaultsPersonalSyncBootstrapRepository(profileID: profileA, defaults: defaults)
        let repositoryB = UserDefaultsPersonalSyncBootstrapRepository(profileID: profileB, defaults: defaults)
        let selection = try PersonalSyncBootstrapPlanner.selection(
            choice: .deviceOnly,
            profileID: profileA,
            accountUserID: nil,
            localReport: nil,
            serverInventory: nil,
            now: Date(timeIntervalSince1970: 1_800_000_123)
        )

        try repositoryA.save(selection)
        XCTAssertEqual(repositoryA.selection(), selection)
        XCTAssertNil(repositoryB.selection())
        XCTAssertThrowsError(try repositoryB.save(selection)) {
            XCTAssertEqual($0 as? PersonalSyncBootstrapRepositoryError, .profileMismatch)
        }
        repositoryA.clear()
        XCTAssertNil(repositoryA.selection())
    }

    func testPersonalSyncRemoteContractMatchesServerJSON() throws {
        let inventoryJSON = Data(#"{"schemaVersion":1,"recordCount":2,"tombstoneCount":1,"highWaterRevision":8,"fingerprint":"abc","entities":{"task":{"recordCount":2,"tombstoneCount":1}}}"#.utf8)
        let inventory = try JSONDecoder().decode(PersonalSyncServerInventory.self, from: inventoryJSON)
        XCTAssertEqual(inventory.recordCount, 2)
        XCTAssertEqual(inventory.entities["task"]?.tombstoneCount, 1)

        let changeJSON = Data(#"{"schemaVersion":1,"changes":[{"revision":8,"entity":"task","recordID":"task-1","operation":"upsert","serverVersion":2,"contentHash":"hash","payload":{"title":"Private"},"deletedAt":null,"changedAt":"2026-11-13T12:00:00Z"}],"nextRevision":8,"highWaterRevision":8,"hasMore":false}"#.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let page = try decoder.decode(PersonalSyncChangePage.self, from: changeJSON)
        XCTAssertEqual(page.changes.first?.payload, .object(["title": .string("Private")]))
        XCTAssertFalse(page.hasMore)

        let mutation = PersonalSyncServerMutation(
            clientMutationID: UUID(),
            entity: .task,
            recordID: "task-1",
            operation: .upsert,
            baseServerVersion: 1,
            payload: .object(["title": .string("Private")])
        )
        let encoded = try JSONEncoder().encode(mutation)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(object["entity"] as? String, "task")
        XCTAssertEqual(object["recordID"] as? String, "task-1")
        XCTAssertEqual(object["baseServerVersion"] as? Int, 1)
        XCTAssertEqual((object["payload"] as? [String: Any])?["title"] as? String, "Private")
    }

    func testCursorIsProfileAndAccountBoundAndNeverRegresses() throws {
        let suiteName = "PersonalSyncCursorTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let profile = LocalProfileID(rawValue: "cursor-profile")
        let accountID = UUID()
        let repository = UserDefaultsPersonalSyncCursorRepository(profileID: profile, defaults: defaults)
        let first = PersonalSyncCursor(
            profileID: profile,
            accountUserID: accountID,
            revision: 8,
            highWaterRevision: 10,
            updatedAt: Date(timeIntervalSince1970: 1_800_010_000)
        )

        try repository.save(first)
        XCTAssertEqual(try repository.load(accountUserID: accountID), first)
        XCTAssertThrowsError(try repository.load(accountUserID: UUID())) {
            XCTAssertEqual($0 as? PersonalSyncCursorRepositoryError, .accountMismatch)
        }
        XCTAssertThrowsError(try repository.save(PersonalSyncCursor(
            profileID: profile,
            accountUserID: accountID,
            revision: 7,
            highWaterRevision: 10,
            updatedAt: Date()
        ))) {
            XCTAssertEqual($0 as? PersonalSyncCursorRepositoryError, .revisionRegressed)
        }
        XCTAssertEqual(try repository.load(accountUserID: accountID), first)
    }

    func testAcknowledgementsApplyAtomicallyAndKeepConflictsVisible() throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let profile = LocalProfileID(rawValue: "ack-profile")
        let accountID = UUID()
        let task = TenoraTask(title: "Local only")
        container.mainContext.insert(StoredTask(task: task))
        try container.mainContext.save()
        _ = try PersonalSyncMetadataStore(modelContext: container.mainContext).backfill(profileID: profile)
        let outbox = SwiftDataMutationOutbox(modelContext: container.mainContext)
        let mutation = LocalMutation(
            profileID: profile,
            entity: .task,
            recordID: task.id.uuidString,
            operation: .upsert,
            payload: Data(#"{"title":"Local only"}"#.utf8)
        )
        try outbox.enqueue(mutation)
        let serverMutation = try PersonalSyncMutationEncoder.serverMutation(from: mutation)
        let batch = PersonalSyncBatch(preparationID: UUID(), mutations: [serverMutation])
        let acknowledgement = PersonalSyncMutationAcknowledgement(
            clientMutationID: mutation.id,
            entity: .task,
            recordID: task.id.uuidString,
            status: .applied,
            failureCode: nil,
            deduplicated: false,
            serverVersion: 1,
            currentServerVersion: nil,
            serverRevision: 4,
            contentHash: "content-hash",
            ordinal: 1
        )

        try PersonalSyncLocalStateStore(modelContext: container.mainContext).apply(
            PersonalSyncBatchResult(
                batchID: batch.batchID,
                preparationID: batch.preparationID,
                schemaVersion: 1,
                acknowledgements: [acknowledgement],
                highWaterRevision: 4
            ),
            for: batch,
            localMutations: [mutation],
            profileID: profile,
            accountUserID: accountID,
            acknowledgedAt: Date(timeIntervalSince1970: 1_800_010_100)
        )

        XCTAssertTrue(try outbox.pending(profileID: profile).isEmpty)
        var metadata = try XCTUnwrap(PersonalSyncMetadataStore(modelContext: container.mainContext).allMetadata().first)
        XCTAssertEqual(metadata.state, .synchronized)
        XCTAssertEqual(metadata.ownerUserID, accountID)
        XCTAssertEqual(metadata.serverVersion, 1)

        let conflicting = LocalMutation(
            profileID: profile,
            entity: .task,
            recordID: task.id.uuidString,
            operation: .upsert,
            payload: Data(#"{"title":"Changed again"}"#.utf8),
            baseServerVersion: 1
        )
        try outbox.enqueue(conflicting)
        let conflictBatch = PersonalSyncBatch(
            preparationID: UUID(),
            mutations: [try PersonalSyncMutationEncoder.serverMutation(from: conflicting)]
        )
        let conflict = PersonalSyncMutationAcknowledgement(
            clientMutationID: conflicting.id,
            entity: .task,
            recordID: task.id.uuidString,
            status: .conflict,
            failureCode: "server_version_mismatch",
            deduplicated: nil,
            serverVersion: nil,
            currentServerVersion: 2,
            serverRevision: 5,
            contentHash: "remote-hash",
            ordinal: 1
        )
        try PersonalSyncLocalStateStore(modelContext: container.mainContext).apply(
            PersonalSyncBatchResult(
                batchID: conflictBatch.batchID,
                preparationID: conflictBatch.preparationID,
                schemaVersion: 1,
                acknowledgements: [conflict],
                highWaterRevision: 5
            ),
            for: conflictBatch,
            localMutations: [conflicting],
            profileID: profile,
            accountUserID: accountID,
            acknowledgedAt: Date(timeIntervalSince1970: 1_800_010_200)
        )

        let blocked = try XCTUnwrap(outbox.pending(profileID: profile).first)
        XCTAssertEqual(blocked.state, .blocked)
        XCTAssertEqual(blocked.lastFailureCode, "server_version_mismatch")
        metadata = try XCTUnwrap(PersonalSyncMetadataStore(modelContext: container.mainContext).allMetadata().first)
        XCTAssertEqual(metadata.state, .conflicted)
    }

    func testMalformedAcknowledgementLeavesEntireBatchUntouched() throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let profile = LocalProfileID(rawValue: "atomic-profile")
        let accountID = UUID()
        let firstTask = TenoraTask(title: "First")
        let secondTask = TenoraTask(title: "Second")
        container.mainContext.insert(StoredTask(task: firstTask))
        container.mainContext.insert(StoredTask(task: secondTask))
        try container.mainContext.save()
        _ = try PersonalSyncMetadataStore(modelContext: container.mainContext).backfill(profileID: profile)
        let outbox = SwiftDataMutationOutbox(modelContext: container.mainContext)
        let mutations = [firstTask, secondTask].map {
            LocalMutation(
                profileID: profile,
                entity: .task,
                recordID: $0.id.uuidString,
                operation: .upsert,
                payload: Data(#"{"title":"Local"}"#.utf8)
            )
        }
        try mutations.forEach(outbox.enqueue)
        let batch = PersonalSyncBatch(
            preparationID: UUID(),
            mutations: try mutations.map(PersonalSyncMutationEncoder.serverMutation)
        )
        let valid = PersonalSyncMutationAcknowledgement(
            clientMutationID: mutations[0].id,
            entity: .task,
            recordID: mutations[0].recordID,
            status: .applied,
            failureCode: nil,
            deduplicated: false,
            serverVersion: 1,
            currentServerVersion: nil,
            serverRevision: 1,
            contentHash: "hash",
            ordinal: 1
        )
        let malformed = PersonalSyncMutationAcknowledgement(
            clientMutationID: nil,
            entity: .task,
            recordID: mutations[1].recordID,
            status: .rejected,
            failureCode: "invalid_mutation_id",
            deduplicated: nil,
            serverVersion: nil,
            currentServerVersion: nil,
            serverRevision: nil,
            contentHash: nil,
            ordinal: 2
        )

        XCTAssertThrowsError(try PersonalSyncLocalStateStore(modelContext: container.mainContext).apply(
            PersonalSyncBatchResult(
                batchID: batch.batchID,
                preparationID: batch.preparationID,
                schemaVersion: 1,
                acknowledgements: [valid, malformed],
                highWaterRevision: 1
            ),
            for: batch,
            localMutations: mutations,
            profileID: profile,
            accountUserID: accountID,
            acknowledgedAt: Date()
        )) {
            XCTAssertEqual($0 as? PersonalSyncAcknowledgementError, .missingMutationID)
        }
        XCTAssertEqual(try outbox.pending(profileID: profile).count, 2)
        XCTAssertTrue(try PersonalSyncMetadataStore(modelContext: container.mainContext)
            .allMetadata().allSatisfy { $0.state == .localOnly })
    }

    func testCoordinatorUsesOnlyInjectedServicesAndAdvancesCursorAfterInboundApply() async throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let profile = LocalProfileID(rawValue: "coordinator-profile")
        let accountID = UUID()
        let task = TenoraTask(title: "Queued")
        container.mainContext.insert(StoredTask(task: task))
        try container.mainContext.save()
        _ = try PersonalSyncMetadataStore(modelContext: container.mainContext).backfill(profileID: profile)
        let outbox = SwiftDataMutationOutbox(modelContext: container.mainContext)
        let mutation = LocalMutation(
            profileID: profile,
            entity: .task,
            recordID: task.id.uuidString,
            operation: .upsert,
            payload: Data(#"{"title":"Queued"}"#.utf8)
        )
        try outbox.enqueue(mutation)
        let remote = FakePersonalSyncRemoteService()
        remote.batchHandler = { batch in
            PersonalSyncBatchResult(
                batchID: batch.batchID,
                preparationID: batch.preparationID,
                schemaVersion: 1,
                acknowledgements: batch.mutations.enumerated().map { index, item in
                    PersonalSyncMutationAcknowledgement(
                        clientMutationID: item.clientMutationID,
                        entity: item.entity,
                        recordID: item.recordID,
                        status: .applied,
                        failureCode: nil,
                        deduplicated: false,
                        serverVersion: 1,
                        currentServerVersion: nil,
                        serverRevision: Int64(index + 1),
                        contentHash: "hash-\(index)",
                        ordinal: index + 1
                    )
                },
                highWaterRevision: 1
            )
        }
        remote.changePage = PersonalSyncChangePage(
            schemaVersion: 1,
            changes: [PersonalSyncServerChange(
                revision: 1,
                entity: .task,
                recordID: task.id.uuidString,
                operation: .upsert,
                serverVersion: 1,
                contentHash: "hash-0",
                payload: .object(["title": .string("Queued")]),
                deletedAt: nil,
                changedAt: Date(timeIntervalSince1970: 1_800_010_300)
            )],
            nextRevision: 1,
            highWaterRevision: 1,
            hasMore: false
        )
        let suiteName = "PersonalSyncCoordinatorTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let cursor = UserDefaultsPersonalSyncCursorRepository(profileID: profile, defaults: defaults)
        let inbound = FakePersonalSyncInboundApplier()
        let report = readyReport()
        let inventory = serverInventory(recordCount: 0, fingerprint: "empty", revision: 0)
        let selection = try PersonalSyncBootstrapPlanner.selection(
            choice: .uploadThisDevice,
            profileID: profile,
            accountUserID: accountID,
            localReport: report,
            serverInventory: inventory
        )
        let coordinator = PersonalSyncReconciliationCoordinator(
            remote: remote,
            outbox: outbox,
            localState: PersonalSyncLocalStateStore(modelContext: container.mainContext),
            cursorRepository: cursor,
            inboundApplier: inbound,
            profileID: profile,
            accountUserID: accountID,
            selection: selection,
            currentLocalReport: report,
            currentServerInventory: inventory,
            policy: PersonalSyncExecutionPolicy(allowRead: true, allowWrite: true),
            makeBatchID: { UUID(uuidString: "00000000-0000-0000-0000-000000000555")! }
        )

        let result = try await coordinator.reconcile(now: Date(timeIntervalSince1970: 1_800_010_400))

        XCTAssertEqual(result.uploadedCount, 1)
        XCTAssertEqual(result.downloadedCount, 1)
        XCTAssertEqual(result.cursorRevision, 1)
        XCTAssertEqual(remote.appliedBatchCount, 1)
        XCTAssertEqual(remote.readCount, 1)
        XCTAssertEqual(inbound.receivedChanges, remote.changePage.changes)
        XCTAssertEqual(try cursor.load(accountUserID: accountID)?.revision, 1)
        XCTAssertTrue(try outbox.pending(profileID: profile).isEmpty)
    }

    func testEmergencyDisabledPolicyPreventsCoordinatorFromCallingRemoteServices() async throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let profile = LocalProfileID(rawValue: "gated-profile")
        let accountID = UUID()
        let remote = FakePersonalSyncRemoteService()
        let inbound = FakePersonalSyncInboundApplier()
        let suiteName = "PersonalSyncDisabledTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let report = readyReport()
        let inventory = serverInventory(recordCount: 1, fingerprint: "cloud", revision: 1)
        let selection = try PersonalSyncBootstrapPlanner.selection(
            choice: .useExistingCloud,
            profileID: profile,
            accountUserID: accountID,
            localReport: report,
            serverInventory: inventory
        )
        let coordinator = PersonalSyncReconciliationCoordinator(
            remote: remote,
            outbox: SwiftDataMutationOutbox(modelContext: container.mainContext),
            localState: PersonalSyncLocalStateStore(modelContext: container.mainContext),
            cursorRepository: UserDefaultsPersonalSyncCursorRepository(profileID: profile, defaults: defaults),
            inboundApplier: inbound,
            profileID: profile,
            accountUserID: accountID,
            selection: selection,
            policy: .disabled
        )

        let result = try await coordinator.reconcile()
        XCTAssertEqual(result, .noWork)
        XCTAssertEqual(remote.appliedBatchCount, 0)
        XCTAssertEqual(remote.readCount, 0)
        XCTAssertTrue(inbound.receivedChanges.isEmpty)
    }

    func testInboundFailureDoesNotAdvanceCursor() async throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let profile = LocalProfileID(rawValue: "inbound-failure-profile")
        let accountID = UUID()
        let remote = FakePersonalSyncRemoteService()
        remote.changePage = PersonalSyncChangePage(
            schemaVersion: 1,
            changes: [PersonalSyncServerChange(
                revision: 1,
                entity: .task,
                recordID: UUID().uuidString,
                operation: .delete,
                serverVersion: 2,
                contentHash: "deleted-hash",
                payload: nil,
                deletedAt: Date(),
                changedAt: Date()
            )],
            nextRevision: 1,
            highWaterRevision: 1,
            hasMore: false
        )
        let inbound = FakePersonalSyncInboundApplier()
        inbound.error = FakePersonalSyncError.expected
        let suiteName = "PersonalSyncInboundFailureTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let cursor = UserDefaultsPersonalSyncCursorRepository(profileID: profile, defaults: defaults)
        let report = readyReport()
        let inventory = serverInventory(recordCount: 1, fingerprint: "cloud", revision: 1)
        let selection = try PersonalSyncBootstrapPlanner.selection(
            choice: .useExistingCloud,
            profileID: profile,
            accountUserID: accountID,
            localReport: report,
            serverInventory: inventory
        )
        let coordinator = PersonalSyncReconciliationCoordinator(
            remote: remote,
            outbox: SwiftDataMutationOutbox(modelContext: container.mainContext),
            localState: PersonalSyncLocalStateStore(modelContext: container.mainContext),
            cursorRepository: cursor,
            inboundApplier: inbound,
            profileID: profile,
            accountUserID: accountID,
            selection: selection,
            currentLocalReport: report,
            currentServerInventory: inventory,
            policy: PersonalSyncExecutionPolicy(allowRead: true, allowWrite: false)
        )

        do {
            _ = try await coordinator.reconcile()
            XCTFail("Inbound application should fail")
        } catch {
            XCTAssertEqual(error as? FakePersonalSyncError, .expected)
        }
        XCTAssertNil(try cursor.load(accountUserID: accountID))
    }

    func testEmptyInboundPageCannotSkipCursorForward() async throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let profile = LocalProfileID(rawValue: "cursor-skip-profile")
        let accountID = UUID()
        let remote = FakePersonalSyncRemoteService()
        remote.changePage = PersonalSyncChangePage(
            schemaVersion: 1,
            changes: [],
            nextRevision: 1,
            highWaterRevision: 1,
            hasMore: false
        )
        let suiteName = "PersonalSyncCursorSkipTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let cursor = UserDefaultsPersonalSyncCursorRepository(profileID: profile, defaults: defaults)
        let report = readyReport()
        let inventory = serverInventory(recordCount: 1, fingerprint: "cloud", revision: 1)
        let selection = try PersonalSyncBootstrapPlanner.selection(
            choice: .useExistingCloud,
            profileID: profile,
            accountUserID: accountID,
            localReport: report,
            serverInventory: inventory
        )
        let coordinator = PersonalSyncReconciliationCoordinator(
            remote: remote,
            outbox: SwiftDataMutationOutbox(modelContext: container.mainContext),
            localState: PersonalSyncLocalStateStore(modelContext: container.mainContext),
            cursorRepository: cursor,
            inboundApplier: FakePersonalSyncInboundApplier(),
            profileID: profile,
            accountUserID: accountID,
            selection: selection,
            currentLocalReport: report,
            currentServerInventory: inventory,
            policy: PersonalSyncExecutionPolicy(allowRead: true, allowWrite: false)
        )

        do {
            _ = try await coordinator.reconcile()
            XCTFail("An empty page must not advance past the requested cursor")
        } catch {
            XCTAssertEqual(error as? PersonalSyncReconciliationError, .invalidChangePage)
        }
        XCTAssertNil(try cursor.load(accountUserID: accountID))
    }

    func testFirstCopyStagerCreatesDeterministicCanonicalJournalForEveryEntity() throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let profile = LocalProfileID(rawValue: "first-copy-profile")
        let now = Date(timeIntervalSince1970: 1_800_020_000)
        let task = TenoraTask(title: "First copy", createdAt: now)
        let habit = Habit(name: "Water", createdAt: now)
        let completion = HabitCompletion(
            habitID: habit.id,
            completionDate: now,
            xpAwarded: 10,
            createdAt: now
        )
        context.insert(StoredTask(task: task))
        context.insert(StoredHabit(habit: habit))
        context.insert(StoredHabitCompletion(completion: completion))
        context.insert(StoredPlayerProgress(progress: PlayerProgress(totalCompletions: 1)))
        context.insert(StoredGameUnlock(id: "legacy-leaf", kind: "retired", unlockedAt: now))
        try context.save()
        _ = try PersonalSyncMetadataStore(modelContext: context).backfill(profileID: profile, now: now)

        let deletedHabitID = UUID()
        try PersonalSyncMetadataStore(modelContext: context).recordLocalDeletion(
            entity: .habit,
            recordID: deletedHabitID.uuidString,
            profileID: profile,
            deletedAt: now
        )
        let oldTaskMutation = LocalMutation(
            profileID: profile,
            entity: .task,
            recordID: task.id.uuidString,
            operation: .upsert,
            payload: try JSONEncoder().encode(task)
        )
        let transitionMutation = LocalMutation(
            profileID: profile,
            entity: .transitionPlan,
            recordID: "transition-1",
            operation: .upsert,
            payload: Data(#"{"state":"pending"}"#.utf8)
        )
        let outbox = SwiftDataMutationOutbox(modelContext: context)
        try outbox.enqueue(oldTaskMutation)
        try outbox.enqueue(transitionMutation)

        let directory = FileManager.default.temporaryDirectory
            .appending(path: "TenoraFirstCopy-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let report = try PersonalSyncPreparationService.prepare(
            context: context,
            transitionPlans: [],
            profileID: profile,
            now: now,
            directory: directory
        ).report
        let stager = PersonalSyncFirstCopyStager(modelContext: context)

        let first = try stager.stage(report: report, profileID: profile)
        let firstJournal = try outbox.pending(profileID: profile)
        let firstSyncMutations = firstJournal.filter { $0.entity != .transitionPlan }
        let firstIDs = firstSyncMutations.map(\.id)

        XCTAssertEqual(first.mutationCount, 6)
        XCTAssertEqual(first.mutationIDs, firstIDs.sorted { $0.uuidString < $1.uuidString })
        XCTAssertEqual(first.replacedMutationCount, 1)
        XCTAssertEqual(firstJournal.filter { $0.entity == .transitionPlan }, [transitionMutation])
        XCTAssertEqual(Set(firstSyncMutations.map(\.entity)), Set([
            .task, .habit, .habitCompletion, .playerProgress, .gameUnlock
        ]))
        XCTAssertTrue(firstSyncMutations.allSatisfy { $0.baseServerVersion == 0 })
        for mutation in firstSyncMutations {
            XCTAssertNoThrow(try PersonalSyncMutationEncoder.serverMutation(from: mutation))
        }
        XCTAssertEqual(
            firstSyncMutations.first { $0.recordID == deletedHabitID.uuidString }?.operation,
            .delete
        )
        XCTAssertTrue(try PersonalSyncMetadataStore(modelContext: context)
            .allMetadata().allSatisfy { $0.state == .pendingUpload })

        let second = try stager.stage(report: report, profileID: profile)
        let secondSyncMutations = try outbox.pending(profileID: profile)
            .filter { $0.entity != .transitionPlan }
        XCTAssertEqual(second.mutationIdentifierDigest, first.mutationIdentifierDigest)
        XCTAssertEqual(Set(secondSyncMutations.map(\.id)), Set(firstIDs))
        XCTAssertEqual(second.replacedMutationCount, 6)
    }

    func testBootstrapSessionRepositoryRejectsIdentityChangesAndProgressRegression() throws {
        let profile = LocalProfileID(rawValue: "bootstrap-session-profile")
        let accountID = UUID()
        let mutationID = UUID()
        let suiteName = "PersonalSyncBootstrapSessionRepositoryTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let repository = UserDefaultsPersonalSyncBootstrapSessionRepository(
            profileID: profile,
            defaults: defaults
        )
        let startedAt = Date(timeIntervalSince1970: 1_800_030_000)
        let session = PersonalSyncBootstrapSession(
            schemaVersion: 1,
            sessionID: UUID(),
            profileID: profile,
            accountUserID: accountID,
            choice: .uploadThisDevice,
            preparationID: UUID(),
            backupDigest: "backup",
            initialServerFingerprint: "empty",
            initialServerHighWaterRevision: 0,
            mutationIdentifierDigest: "mutation-ids",
            mutationIDs: [mutationID],
            confirmedMutationCount: 0,
            blockedMutationCount: 0,
            lastServerHighWaterRevision: 0,
            phase: .uploading,
            startedAt: startedAt,
            updatedAt: startedAt
        )

        try repository.save(session)
        XCTAssertEqual(try repository.load(accountUserID: accountID), session)
        XCTAssertThrowsError(try repository.load(accountUserID: UUID())) {
            XCTAssertEqual($0 as? PersonalSyncBootstrapSessionRepositoryError, .accountMismatch)
        }
        let advanced = session.updating(
            confirmedMutationCount: 1,
            lastServerHighWaterRevision: 1,
            phase: .awaitingDownload,
            at: startedAt.addingTimeInterval(1)
        )
        try repository.save(advanced)
        let sameProgressWithinJSONPrecision = advanced.updating(
            at: advanced.updatedAt.addingTimeInterval(-0.0005)
        )
        XCTAssertNoThrow(try repository.save(sameProgressWithinJSONPrecision))
        XCTAssertThrowsError(try repository.save(session)) {
            XCTAssertEqual($0 as? PersonalSyncBootstrapSessionRepositoryError, .progressRegressed)
        }
    }

    func testBootstrapUploadResumesAcrossBatchesAfterCloudBecomesNonempty() async throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let profile = LocalProfileID(rawValue: "bootstrap-resume-profile")
        let accountID = UUID()
        let preparedAt = Date(timeIntervalSince1970: 1_800_031_000)
        for index in 0..<205 {
            context.insert(StoredTask(task: TenoraTask(
                title: "Task \(index)",
                createdAt: preparedAt.addingTimeInterval(Double(index))
            )))
        }
        try context.save()
        _ = try PersonalSyncMetadataStore(modelContext: context).backfill(
            profileID: profile,
            now: preparedAt
        )
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "TenoraBootstrapResume-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let report = try PersonalSyncPreparationService.prepare(
            context: context,
            transitionPlans: [],
            profileID: profile,
            now: preparedAt,
            directory: directory
        ).report
        let initialInventory = serverInventory(recordCount: 0, fingerprint: "empty", revision: 0)
        let selection = try PersonalSyncBootstrapPlanner.selection(
            choice: .uploadThisDevice,
            profileID: profile,
            accountUserID: accountID,
            localReport: report,
            serverInventory: initialInventory
        )
        let suiteName = "PersonalSyncBootstrapResumeTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let sessionRepository = UserDefaultsPersonalSyncBootstrapSessionRepository(
            profileID: profile,
            defaults: defaults
        )
        let outbox = SwiftDataMutationOutbox(modelContext: context)
        let session = try PersonalSyncBootstrapSessionService(
            stager: PersonalSyncFirstCopyStager(modelContext: context),
            repository: sessionRepository
        ).beginUpload(
            selection: selection,
            report: report,
            serverInventory: initialInventory,
            profileID: profile,
            accountUserID: accountID,
            now: preparedAt
        )
        XCTAssertEqual(session.mutationCount, 205)

        let unrelated = LocalMutation(
            profileID: profile,
            entity: .transitionPlan,
            recordID: "leave-queued",
            operation: .upsert,
            payload: Data(#"{"state":"pending"}"#.utf8)
        )
        try outbox.enqueue(unrelated)
        let postSnapshotEdit = LocalMutation(
            profileID: profile,
            entity: .task,
            recordID: UUID().uuidString,
            operation: .upsert,
            payload: try JSONEncoder().encode(TenoraTask(title: "Created during bootstrap"))
        )
        try outbox.enqueue(postSnapshotEdit)
        let remote = FakePersonalSyncRemoteService()
        var serverRevision: Int64 = 0
        remote.batchHandler = { batch in
            let firstRevision = serverRevision + 1
            serverRevision += Int64(batch.mutations.count)
            return PersonalSyncBatchResult(
                batchID: batch.batchID,
                preparationID: batch.preparationID,
                schemaVersion: 1,
                acknowledgements: batch.mutations.enumerated().map { index, mutation in
                    PersonalSyncMutationAcknowledgement(
                        clientMutationID: mutation.clientMutationID,
                        entity: mutation.entity,
                        recordID: mutation.recordID,
                        status: .applied,
                        failureCode: nil,
                        deduplicated: false,
                        serverVersion: 1,
                        currentServerVersion: nil,
                        serverRevision: firstRevision + Int64(index),
                        contentHash: "hash-\(firstRevision + Int64(index))",
                        ordinal: index + 1
                    )
                },
                highWaterRevision: serverRevision
            )
        }
        var uploadedCounts: [Int] = []
        for batchIndex in 0..<3 {
            let coordinator = PersonalSyncReconciliationCoordinator(
                remote: remote,
                outbox: outbox,
                localState: PersonalSyncLocalStateStore(modelContext: context),
                cursorRepository: UserDefaultsPersonalSyncCursorRepository(
                    profileID: profile,
                    defaults: defaults
                ),
                inboundApplier: FakePersonalSyncInboundApplier(),
                profileID: profile,
                accountUserID: accountID,
                selection: selection,
                currentLocalReport: nil,
                currentServerInventory: serverInventory(
                    recordCount: max(1, Int(serverRevision)),
                    fingerprint: "cloud-is-now-nonempty",
                    revision: serverRevision
                ),
                bootstrapSessionRepository: sessionRepository,
                policy: PersonalSyncExecutionPolicy(allowRead: false, allowWrite: true)
            )
            uploadedCounts.append(try await coordinator.reconcile(
                now: preparedAt.addingTimeInterval(Double(batchIndex + 1))
            ).uploadedCount)
        }

        XCTAssertEqual(uploadedCounts, [100, 100, 5])
        XCTAssertEqual(remote.appliedBatchCount, 3)
        let completedUpload = try XCTUnwrap(sessionRepository.load(accountUserID: accountID))
        XCTAssertEqual(completedUpload.confirmedMutationCount, 205)
        XCTAssertEqual(completedUpload.blockedMutationCount, 0)
        XCTAssertEqual(completedUpload.lastServerHighWaterRevision, 205)
        XCTAssertEqual(completedUpload.phase, .awaitingDownload)
        XCTAssertEqual(
            Set(try outbox.pending(profileID: profile).map(\.id)),
            Set([unrelated.id, postSnapshotEdit.id])
        )
    }

    func testBootstrapSessionCompletesOnlyAfterFinalDownloadPage() async throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let profile = LocalProfileID(rawValue: "bootstrap-download-profile")
        let accountID = UUID()
        let preparedAt = Date(timeIntervalSince1970: 1_800_032_000)
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "TenoraBootstrapDownload-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let report = try PersonalSyncPreparationService.prepare(
            context: context,
            transitionPlans: [],
            profileID: profile,
            now: preparedAt,
            directory: directory
        ).report
        let inventory = serverInventory(recordCount: 0, fingerprint: "empty", revision: 0)
        let selection = try PersonalSyncBootstrapPlanner.selection(
            choice: .uploadThisDevice,
            profileID: profile,
            accountUserID: accountID,
            localReport: report,
            serverInventory: inventory
        )
        let suiteName = "PersonalSyncBootstrapDownloadTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let sessionRepository = UserDefaultsPersonalSyncBootstrapSessionRepository(
            profileID: profile,
            defaults: defaults
        )
        let session = try PersonalSyncBootstrapSessionService(
            stager: PersonalSyncFirstCopyStager(modelContext: context),
            repository: sessionRepository
        ).beginUpload(
            selection: selection,
            report: report,
            serverInventory: inventory,
            profileID: profile,
            accountUserID: accountID,
            now: preparedAt
        )
        XCTAssertEqual(session.phase, .awaitingDownload)

        let result = try await PersonalSyncReconciliationCoordinator(
            remote: FakePersonalSyncRemoteService(),
            outbox: SwiftDataMutationOutbox(modelContext: context),
            localState: PersonalSyncLocalStateStore(modelContext: context),
            cursorRepository: UserDefaultsPersonalSyncCursorRepository(
                profileID: profile,
                defaults: defaults
            ),
            inboundApplier: FakePersonalSyncInboundApplier(),
            profileID: profile,
            accountUserID: accountID,
            selection: selection,
            bootstrapSessionRepository: sessionRepository,
            policy: PersonalSyncExecutionPolicy(allowRead: true, allowWrite: false)
        ).reconcile(now: preparedAt.addingTimeInterval(1))

        XCTAssertEqual(result.downloadedCount, 0)
        XCTAssertEqual(result.cursorRevision, 0)
        XCTAssertEqual(
            try sessionRepository.load(accountUserID: accountID)?.phase,
            .complete
        )
    }

    func testFirstCopyStagerRejectsContentChangedAfterSafetyBackup() throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let profile = LocalProfileID(rawValue: "stale-first-copy-profile")
        let task = TenoraTask(title: "Backed up value")
        context.insert(StoredTask(task: task))
        try context.save()
        _ = try PersonalSyncMetadataStore(modelContext: context).backfill(profileID: profile)
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "TenoraStaleFirstCopy-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let report = try PersonalSyncPreparationService.prepare(
            context: context,
            transitionPlans: [],
            profileID: profile,
            directory: directory
        ).report
        let stored = try XCTUnwrap(context.fetch(FetchDescriptor<StoredTask>()).first)
        stored.title = "Changed after backup"
        try context.save()

        XCTAssertThrowsError(try PersonalSyncFirstCopyStager(modelContext: context).stage(
            report: report,
            profileID: profile
        )) {
            XCTAssertEqual($0 as? PersonalSyncFirstCopyStagingError, .stalePreparation)
        }
        XCTAssertTrue(try SwiftDataMutationOutbox(modelContext: context).pending(profileID: profile).isEmpty)
        XCTAssertEqual(
            try PersonalSyncMetadataStore(modelContext: context).allMetadata().first?.state,
            .localOnly
        )
    }

    func testInboundApplierPersistsAllEntitiesAndReplaysWithoutDuplicates() throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let profile = LocalProfileID(rawValue: "inbound-all-profile")
        let accountID = UUID()
        let now = Date(timeIntervalSince1970: 1_800_021_000)
        let task = TenoraTask(title: "Cloud task", createdAt: now)
        let habit = Habit(name: "Cloud habit", createdAt: now)
        let completion = HabitCompletion(
            habitID: habit.id,
            completionDate: now,
            xpAwarded: 0,
            createdAt: now
        )
        let progress = PlayerProgress(totalCompletions: 3, currentMomentum: 2)
        let unlock = GameUnlockBackup(StoredGameUnlock(id: "cloud-leaf", kind: "retired", unlockedAt: now))
        let changes = [
            serverChange(revision: 1, entity: .task, recordID: task.id.uuidString, value: task, changedAt: now),
            serverChange(revision: 2, entity: .habit, recordID: habit.id.uuidString, value: habit, changedAt: now),
            serverChange(revision: 3, entity: .habitCompletion, recordID: completion.id.uuidString, value: completion, changedAt: now),
            serverChange(revision: 4, entity: .playerProgress, recordID: "local-player", value: progress, changedAt: now),
            serverChange(revision: 5, entity: .gameUnlock, recordID: unlock.id, value: unlock, changedAt: now)
        ]
        let applier = SwiftDataPersonalSyncInboundChangeApplier(modelContext: context)

        try applier.apply(changes, profileID: profile, accountUserID: accountID)
        try applier.apply(changes, profileID: profile, accountUserID: accountID)

        XCTAssertEqual(try context.fetch(FetchDescriptor<StoredTask>()).map(\.domainModel), [task])
        XCTAssertEqual(try context.fetch(FetchDescriptor<StoredHabit>()).map(\.domainModel), [habit])
        XCTAssertEqual(try context.fetch(FetchDescriptor<StoredHabitCompletion>()).map(\.domainModel), [completion])
        XCTAssertEqual(try context.fetch(FetchDescriptor<StoredPlayerProgress>()).map(\.domainModel), [progress])
        XCTAssertEqual(try context.fetch(FetchDescriptor<StoredGameUnlock>()).map(GameUnlockBackup.init), [unlock])
        let metadata = try PersonalSyncMetadataStore(modelContext: context).allMetadata()
        XCTAssertEqual(metadata.count, 5)
        XCTAssertTrue(metadata.allSatisfy {
            $0.ownerUserID == accountID && $0.state == .synchronized && $0.serverVersion == 1
        })

        let deletedAt = now.addingTimeInterval(60)
        try applier.apply([PersonalSyncServerChange(
            revision: 6,
            entity: .task,
            recordID: task.id.uuidString,
            operation: .delete,
            serverVersion: 2,
            contentHash: "deleted-task",
            payload: nil,
            deletedAt: deletedAt,
            changedAt: deletedAt
        )], profileID: profile, accountUserID: accountID)

        XCTAssertTrue(try context.fetch(FetchDescriptor<StoredTask>()).isEmpty)
        let taskMetadata = try XCTUnwrap(PersonalSyncMetadataStore(modelContext: context)
            .allMetadata().first { $0.entity == .task })
        XCTAssertEqual(taskMetadata.deletedAt, deletedAt)
        XCTAssertEqual(taskMetadata.serverVersion, 2)
    }

    func testInboundApplierRefusesPendingMutationAndLeavesWholePageUntouched() throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let profile = LocalProfileID(rawValue: "inbound-conflict-profile")
        let accountID = UUID()
        let localTask = TenoraTask(title: "Local pending")
        context.insert(StoredTask(task: localTask))
        try context.save()
        _ = try PersonalSyncMetadataStore(modelContext: context).backfill(profileID: profile)
        try SwiftDataMutationOutbox(modelContext: context).enqueue(LocalMutation(
            profileID: profile,
            entity: .task,
            recordID: localTask.id.uuidString,
            operation: .upsert,
            payload: try JSONEncoder().encode(localTask)
        ))
        let remoteHabit = Habit(name: "Must not appear")
        let changes = [
            serverChange(revision: 1, entity: .habit, recordID: remoteHabit.id.uuidString, value: remoteHabit),
            serverChange(revision: 2, entity: .task, recordID: localTask.id.uuidString, value: localTask)
        ]

        XCTAssertThrowsError(try SwiftDataPersonalSyncInboundChangeApplier(modelContext: context).apply(
            changes,
            profileID: profile,
            accountUserID: accountID
        )) {
            XCTAssertEqual($0 as? PersonalSyncInboundApplicationError, .localMutationConflict)
        }
        XCTAssertTrue(try context.fetch(FetchDescriptor<StoredHabit>()).isEmpty)
        XCTAssertEqual(try context.fetch(FetchDescriptor<StoredTask>()).first?.domainModel, localTask)
    }

    func testInboundEchoAtPendingBaseVersionDoesNotOverwriteLocalSuccessor() throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let profile = LocalProfileID(rawValue: "pending-echo-profile")
        let accountID = UUID()
        let oldServerTask = TenoraTask(title: "Acknowledged predecessor")
        var localTask = oldServerTask
        localTask.title = "Waiting successor"
        context.insert(StoredTask(task: localTask))
        let metadata = StoredSyncMetadata(
            entity: .task,
            recordID: localTask.id.uuidString,
            localOwnerProfileID: profile,
            updatedAt: localTask.createdAt
        )
        metadata.ownerUserID = accountID
        metadata.serverVersion = 3
        metadata.stateValue = SyncRecordState.pendingUpload.rawValue
        context.insert(metadata)
        try context.save()
        try SwiftDataMutationOutbox(modelContext: context).enqueue(LocalMutation(
            profileID: profile,
            entity: .task,
            recordID: localTask.id.uuidString,
            operation: .upsert,
            payload: try JSONEncoder().encode(localTask),
            baseServerVersion: 3
        ))
        let applier = SwiftDataPersonalSyncInboundChangeApplier(modelContext: context)

        XCTAssertNoThrow(try applier.apply([
            PersonalSyncServerChange(
                revision: 9,
                entity: .task,
                recordID: oldServerTask.id.uuidString,
                operation: .upsert,
                serverVersion: 3,
                contentHash: "predecessor",
                payload: try JSONDecoder().decode(
                    PersonalSyncJSONValue.self,
                    from: JSONEncoder().encode(oldServerTask)
                ),
                deletedAt: nil,
                changedAt: Date(timeIntervalSince1970: 1_800_050_000)
            )
        ], profileID: profile, accountUserID: accountID))
        XCTAssertEqual(try context.fetch(FetchDescriptor<StoredTask>()).first?.domainModel, localTask)
        XCTAssertEqual(metadata.serverVersion, 3)
        XCTAssertEqual(metadata.stateValue, SyncRecordState.pendingUpload.rawValue)

        XCTAssertThrowsError(try applier.apply([
            PersonalSyncServerChange(
                revision: 10,
                entity: .task,
                recordID: oldServerTask.id.uuidString,
                operation: .upsert,
                serverVersion: 4,
                contentHash: "newer-remote",
                payload: try JSONDecoder().decode(
                    PersonalSyncJSONValue.self,
                    from: JSONEncoder().encode(oldServerTask)
                ),
                deletedAt: nil,
                changedAt: Date(timeIntervalSince1970: 1_800_050_100)
            )
        ], profileID: profile, accountUserID: accountID)) {
            XCTAssertEqual($0 as? PersonalSyncInboundApplicationError, .localMutationConflict)
        }
        XCTAssertEqual(try context.fetch(FetchDescriptor<StoredTask>()).first?.domainModel, localTask)
    }

    func testInboundApplierDoesNotSilentlyMergeLocalOnlyContent() throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let profile = LocalProfileID(rawValue: "local-only-profile")
        let accountID = UUID()
        let localTask = TenoraTask(title: "Keep local")
        let remoteTask = TenoraTask(id: localTask.id, title: "Cloud replacement")
        context.insert(StoredTask(task: localTask))
        try context.save()

        XCTAssertThrowsError(try SwiftDataPersonalSyncInboundChangeApplier(modelContext: context).apply(
            [serverChange(revision: 1, entity: .task, recordID: remoteTask.id.uuidString, value: remoteTask)],
            profileID: profile,
            accountUserID: accountID
        )) {
            XCTAssertEqual($0 as? PersonalSyncInboundApplicationError, .localOnlyRecordConflict)
        }
        XCTAssertEqual(try context.fetch(FetchDescriptor<StoredTask>()).first?.domainModel, localTask)
        XCTAssertTrue(try context.fetch(FetchDescriptor<StoredSyncMetadata>()).isEmpty)
    }

    func testCloudReplacementRequiresConfirmationAndPreservesSafetyBackupAndTransitionJournal() async throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let profile = LocalProfileID(rawValue: "cloud-replacement-profile")
        let accountID = UUID()
        let now = Date(timeIntervalSince1970: 1_800_040_000)
        let localTask = TenoraTask(title: "Local copy", createdAt: now)
        context.insert(StoredTask(task: localTask))
        try context.save()
        _ = try PersonalSyncMetadataStore(modelContext: context).backfill(profileID: profile, now: now)
        let transitionMutation = LocalMutation(
            profileID: profile,
            entity: .transitionPlan,
            recordID: "transition-kept",
            operation: .upsert,
            payload: Data(#"{"step":"leave untouched"}"#.utf8)
        )
        try SwiftDataMutationOutbox(modelContext: context).enqueue(transitionMutation)

        let directory = FileManager.default.temporaryDirectory
            .appending(path: "TenoraCloudReplacement-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let report = try PersonalSyncPreparationService.prepare(
            context: context,
            transitionPlans: [],
            profileID: profile,
            now: now,
            directory: directory
        ).report

        let cloudTask = TenoraTask(title: "Cloud copy", createdAt: now.addingTimeInterval(10))
        let cloudHabit = Habit(name: "Cloud routine", createdAt: now.addingTimeInterval(20))
        let changes = [
            serverChange(revision: 1, entity: .task, recordID: cloudTask.id.uuidString, value: cloudTask, changedAt: now),
            serverChange(revision: 2, entity: .habit, recordID: cloudHabit.id.uuidString, value: cloudHabit, changedAt: now)
        ]
        let inventory = try PersonalSyncCloudSnapshotValidator.inventory(for: changes, highWaterRevision: 2)
        let selection = try PersonalSyncBootstrapPlanner.selection(
            choice: .useExistingCloud,
            profileID: profile,
            accountUserID: accountID,
            localReport: report,
            serverInventory: inventory,
            now: now
        )
        let suiteName = "PersonalSyncCloudReplacementTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let sessionRepository = UserDefaultsPersonalSyncCloudReplacementSessionRepository(
            profileID: profile,
            defaults: defaults
        )
        let cursorRepository = UserDefaultsPersonalSyncCursorRepository(profileID: profile, defaults: defaults)
        let remote = FakePersonalSyncRemoteService()
        remote.inventory = inventory
        remote.changePageHandler = { afterRevision, _ in
            if afterRevision == 0 {
                return PersonalSyncChangePage(
                    schemaVersion: 1,
                    changes: [changes[0]],
                    nextRevision: 1,
                    highWaterRevision: 2,
                    hasMore: true
                )
            }
            return PersonalSyncChangePage(
                schemaVersion: 1,
                changes: [changes[1]],
                nextRevision: 2,
                highWaterRevision: 2,
                hasMore: false
            )
        }
        let service = PersonalSyncCloudReplacementService(
            remote: remote,
            modelContext: context,
            applier: PersonalSyncCloudReplacementApplier(modelContext: context),
            cursorRepository: cursorRepository,
            sessionRepository: sessionRepository,
            profileID: profile,
            accountUserID: accountID,
            selection: selection,
            report: report,
            selectedInventory: inventory,
            safetyArtifactDirectory: directory,
            policy: PersonalSyncExecutionPolicy(allowRead: true, allowWrite: false)
        )

        do {
            _ = try await service.replace(now: now)
            XCTFail("Replacement must require a separate confirmation")
        } catch {
            XCTAssertEqual(error as? PersonalSyncCloudReplacementError, .confirmationMissing)
        }
        XCTAssertEqual(try context.fetch(FetchDescriptor<StoredTask>()).map(\.domainModel), [localTask])

        let confirmation = try service.confirmReplacement(now: now)
        XCTAssertEqual(confirmation.phase, .confirmed)
        let result = try await service.replace(now: now.addingTimeInterval(1))

        XCTAssertEqual(result.recordCount, 2)
        XCTAssertEqual(result.cursorRevision, 2)
        XCTAssertFalse(result.wasAlreadyApplied)
        XCTAssertEqual(try context.fetch(FetchDescriptor<StoredTask>()).map(\.domainModel), [cloudTask])
        XCTAssertEqual(try context.fetch(FetchDescriptor<StoredHabit>()).map(\.domainModel), [cloudHabit])
        XCTAssertEqual(try SwiftDataMutationOutbox(modelContext: context).pending(profileID: profile), [transitionMutation])
        let metadata = try PersonalSyncMetadataStore(modelContext: context).allMetadata()
        XCTAssertEqual(metadata.count, 2)
        XCTAssertTrue(metadata.allSatisfy {
            $0.ownerUserID == accountID && $0.state == .synchronized && $0.serverVersion == 1
        })
        XCTAssertEqual(try cursorRepository.load(accountUserID: accountID)?.revision, 2)
        XCTAssertEqual(try sessionRepository.load(accountUserID: accountID)?.phase, .complete)
        XCTAssertNoThrow(try PersonalSyncPreparationService.verifySafetyBackup(
            report,
            profileID: profile,
            directory: directory
        ))
    }

    func testCloudReplacementStopsWhenCloudChangesAfterConfirmation() async throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let profile = LocalProfileID(rawValue: "cloud-changed-profile")
        let accountID = UUID()
        let now = Date(timeIntervalSince1970: 1_800_041_000)
        let localTask = TenoraTask(title: "Do not replace", createdAt: now)
        context.insert(StoredTask(task: localTask))
        try context.save()
        _ = try PersonalSyncMetadataStore(modelContext: context).backfill(profileID: profile, now: now)
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "TenoraCloudChanged-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let report = try PersonalSyncPreparationService.prepare(
            context: context,
            transitionPlans: [],
            profileID: profile,
            now: now,
            directory: directory
        ).report
        let cloudTask = TenoraTask(title: "Selected cloud copy", createdAt: now)
        let changes = [serverChange(
            revision: 1,
            entity: .task,
            recordID: cloudTask.id.uuidString,
            value: cloudTask,
            changedAt: now
        )]
        let inventory = try PersonalSyncCloudSnapshotValidator.inventory(for: changes, highWaterRevision: 1)
        let selection = try PersonalSyncBootstrapPlanner.selection(
            choice: .useExistingCloud,
            profileID: profile,
            accountUserID: accountID,
            localReport: report,
            serverInventory: inventory
        )
        let suiteName = "PersonalSyncCloudChangedTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let remote = FakePersonalSyncRemoteService()
        remote.inventory = inventory
        let service = PersonalSyncCloudReplacementService(
            remote: remote,
            modelContext: context,
            applier: PersonalSyncCloudReplacementApplier(modelContext: context),
            cursorRepository: UserDefaultsPersonalSyncCursorRepository(profileID: profile, defaults: defaults),
            sessionRepository: UserDefaultsPersonalSyncCloudReplacementSessionRepository(
                profileID: profile,
                defaults: defaults
            ),
            profileID: profile,
            accountUserID: accountID,
            selection: selection,
            report: report,
            selectedInventory: inventory,
            safetyArtifactDirectory: directory,
            policy: PersonalSyncExecutionPolicy(allowRead: true, allowWrite: false)
        )
        try service.confirmReplacement(now: now)
        remote.inventory = PersonalSyncServerInventory(
            schemaVersion: 1,
            recordCount: inventory.recordCount,
            tombstoneCount: inventory.tombstoneCount,
            highWaterRevision: 2,
            fingerprint: "changed",
            entities: inventory.entities
        )

        do {
            _ = try await service.replace(now: now.addingTimeInterval(1))
            XCTFail("A changed cloud copy must require a fresh decision")
        } catch {
            XCTAssertEqual(error as? PersonalSyncCloudReplacementError, .cloudChanged)
        }
        XCTAssertEqual(try context.fetch(FetchDescriptor<StoredTask>()).map(\.domainModel), [localTask])
        XCTAssertNil(try UserDefaultsPersonalSyncCursorRepository(
            profileID: profile,
            defaults: defaults
        ).load(accountUserID: accountID))
    }

    func testCloudReplacementRecoversAfterAtomicLocalApplyBeforeCheckpoint() async throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let profile = LocalProfileID(rawValue: "cloud-recovery-profile")
        let accountID = UUID()
        let now = Date(timeIntervalSince1970: 1_800_042_000)
        context.insert(StoredTask(task: TenoraTask(title: "Original local", createdAt: now)))
        try context.save()
        _ = try PersonalSyncMetadataStore(modelContext: context).backfill(profileID: profile, now: now)
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "TenoraCloudRecovery-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let report = try PersonalSyncPreparationService.prepare(
            context: context,
            transitionPlans: [],
            profileID: profile,
            now: now,
            directory: directory
        ).report
        let cloudTask = TenoraTask(title: "Applied cloud", createdAt: now.addingTimeInterval(1))
        let changes = [serverChange(
            revision: 1,
            entity: .task,
            recordID: cloudTask.id.uuidString,
            value: cloudTask,
            changedAt: now
        )]
        let inventory = try PersonalSyncCloudSnapshotValidator.inventory(for: changes, highWaterRevision: 1)
        let selection = try PersonalSyncBootstrapPlanner.selection(
            choice: .useExistingCloud,
            profileID: profile,
            accountUserID: accountID,
            localReport: report,
            serverInventory: inventory
        )
        let suiteName = "PersonalSyncCloudRecoveryTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let sessions = UserDefaultsPersonalSyncCloudReplacementSessionRepository(
            profileID: profile,
            defaults: defaults
        )
        let cursors = UserDefaultsPersonalSyncCursorRepository(profileID: profile, defaults: defaults)
        let applier = PersonalSyncCloudReplacementApplier(modelContext: context)
        let remote = FakePersonalSyncRemoteService()
        remote.inventory = inventory
        let service = PersonalSyncCloudReplacementService(
            remote: remote,
            modelContext: context,
            applier: applier,
            cursorRepository: cursors,
            sessionRepository: sessions,
            profileID: profile,
            accountUserID: accountID,
            selection: selection,
            report: report,
            selectedInventory: inventory,
            safetyArtifactDirectory: directory,
            policy: PersonalSyncExecutionPolicy(allowRead: true, allowWrite: false)
        )
        let confirmed = try service.confirmReplacement(now: now)
        try sessions.save(confirmed.updating(phase: .applying, at: now.addingTimeInterval(1)))
        let snapshot = try applier.stage(changes, profileID: profile, accountUserID: accountID)
        try applier.replace(with: snapshot, profileID: profile)

        // Simulate a crash before the local-applied checkpoint, followed by a remote edit.
        remote.inventory = PersonalSyncServerInventory(
            schemaVersion: 1,
            recordCount: 2,
            tombstoneCount: 0,
            highWaterRevision: 2,
            fingerprint: "new-cloud-state",
            entities: inventory.entities
        )
        let result = try await service.replace(now: now.addingTimeInterval(2))

        XCTAssertTrue(result.wasAlreadyApplied)
        XCTAssertEqual(result.cursorRevision, 1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<StoredTask>()).map(\.domainModel), [cloudTask])
        XCTAssertEqual(try cursors.load(accountUserID: accountID)?.revision, 1)
        XCTAssertEqual(try sessions.load(accountUserID: accountID)?.phase, .complete)
    }

    func testCloudReplacementConfirmationRejectsTamperedSafetyBackup() throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let profile = LocalProfileID(rawValue: "tampered-backup-profile")
        let accountID = UUID()
        let task = TenoraTask(title: "Keep safe")
        context.insert(StoredTask(task: task))
        try context.save()
        _ = try PersonalSyncMetadataStore(modelContext: context).backfill(profileID: profile)
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "TenoraTamperedBackup-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let artifacts = try PersonalSyncPreparationService.prepare(
            context: context,
            transitionPlans: [],
            profileID: profile,
            directory: directory
        )
        try Data("tampered".utf8).write(to: artifacts.backupURL, options: .atomic)
        let cloudTask = TenoraTask(title: "Cloud")
        let changes = [serverChange(
            revision: 1,
            entity: .task,
            recordID: cloudTask.id.uuidString,
            value: cloudTask
        )]
        let inventory = try PersonalSyncCloudSnapshotValidator.inventory(for: changes, highWaterRevision: 1)
        let selection = try PersonalSyncBootstrapPlanner.selection(
            choice: .useExistingCloud,
            profileID: profile,
            accountUserID: accountID,
            localReport: artifacts.report,
            serverInventory: inventory
        )
        let suiteName = "TamperedBackup.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let service = PersonalSyncCloudReplacementService(
            remote: FakePersonalSyncRemoteService(),
            modelContext: context,
            applier: PersonalSyncCloudReplacementApplier(modelContext: context),
            cursorRepository: UserDefaultsPersonalSyncCursorRepository(profileID: profile, defaults: defaults),
            sessionRepository: UserDefaultsPersonalSyncCloudReplacementSessionRepository(
                profileID: profile,
                defaults: defaults
            ),
            profileID: profile,
            accountUserID: accountID,
            selection: selection,
            report: artifacts.report,
            selectedInventory: inventory,
            safetyArtifactDirectory: directory
        )

        XCTAssertThrowsError(try service.confirmReplacement()) {
            XCTAssertEqual($0 as? PersonalSyncPreparationError, .backupVerificationFailed)
        }
    }

    func testRepeatedEditsToSynchronizedRecordCompactToLatestPayloadAndVersion() async throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let profile = LocalProfileID(rawValue: "compaction-profile")
        let accountID = UUID()
        var task = TenoraTask(title: "Server value")
        context.insert(StoredTask(task: task))
        let metadata = StoredSyncMetadata(
            entity: .task,
            recordID: task.id.uuidString,
            localOwnerProfileID: profile,
            updatedAt: task.createdAt
        )
        metadata.ownerUserID = accountID
        metadata.serverVersion = 7
        metadata.stateValue = SyncRecordState.synchronized.rawValue
        context.insert(metadata)
        try context.save()

        let outbox = SwiftDataMutationOutbox(modelContext: context)
        let repository = SwiftDataTaskRepository(
            modelContext: context,
            profileID: profile,
            outbox: outbox
        )
        task.title = "First offline edit"
        try await repository.save(task)
        let firstID = try XCTUnwrap(outbox.pending(profileID: profile).first?.id)
        task.title = "Latest offline edit"
        try await repository.save(task)

        let pending = try outbox.pending(profileID: profile)
        let compacted = try XCTUnwrap(pending.first)
        XCTAssertEqual(pending.count, 1)
        XCTAssertNotEqual(compacted.id, firstID)
        XCTAssertEqual(compacted.baseServerVersion, 7)
        XCTAssertEqual(try compacted.payload.map { try JSONDecoder().decode(TenoraTask.self, from: $0) }, task)
        XCTAssertEqual(metadata.stateValue, SyncRecordState.pendingUpload.rawValue)
        XCTAssertEqual(metadata.ownerUserID, accountID)
    }

    func testEditDuringUploadWaitsAndRebasesAfterAcknowledgement() async throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let profile = LocalProfileID(rawValue: "successor-profile")
        let accountID = UUID()
        let now = Date(timeIntervalSince1970: 1_800_060_000)
        var task = TenoraTask(title: "Server value", createdAt: now)
        context.insert(StoredTask(task: task))
        let metadata = StoredSyncMetadata(
            entity: .task,
            recordID: task.id.uuidString,
            localOwnerProfileID: profile,
            updatedAt: now
        )
        metadata.ownerUserID = accountID
        metadata.serverVersion = 3
        metadata.stateValue = SyncRecordState.synchronized.rawValue
        context.insert(metadata)
        try context.save()

        let outbox = SwiftDataMutationOutbox(modelContext: context)
        let repository = SwiftDataTaskRepository(
            modelContext: context,
            profileID: profile,
            outbox: outbox
        )
        task.title = "Already sending"
        try await repository.save(task)
        let first = try XCTUnwrap(outbox.pending(profileID: profile).first)
        let claimed = try outbox.claim(
            ids: [first.id],
            profileID: profile,
            leaseID: UUID(),
            claimedAt: now.addingTimeInterval(1)
        )

        task.title = "Edited while sending"
        try await repository.save(task)
        var journal = try outbox.pending(profileID: profile)
        XCTAssertEqual(journal.count, 2)
        XCTAssertEqual(journal.filter { $0.state == .uploading }.map(\.id), [first.id])
        XCTAssertEqual(journal.filter { $0.state == .pending }.first?.baseServerVersion, 3)

        let batch = PersonalSyncBatch(
            preparationID: UUID(),
            mutations: try claimed.map(PersonalSyncMutationEncoder.serverMutation)
        )
        let acknowledgement = PersonalSyncMutationAcknowledgement(
            clientMutationID: first.id,
            entity: .task,
            recordID: task.id.uuidString,
            status: .applied,
            failureCode: nil,
            deduplicated: false,
            serverVersion: 4,
            currentServerVersion: nil,
            serverRevision: 10,
            contentHash: "version-four",
            ordinal: 1
        )
        try PersonalSyncLocalStateStore(modelContext: context).apply(
            PersonalSyncBatchResult(
                batchID: batch.batchID,
                preparationID: batch.preparationID,
                schemaVersion: 1,
                acknowledgements: [acknowledgement],
                highWaterRevision: 10
            ),
            for: batch,
            localMutations: claimed,
            profileID: profile,
            accountUserID: accountID,
            acknowledgedAt: now.addingTimeInterval(2)
        )

        journal = try outbox.pending(profileID: profile)
        let successor = try XCTUnwrap(journal.first)
        XCTAssertEqual(journal.count, 1)
        XCTAssertEqual(successor.baseServerVersion, 4)
        XCTAssertEqual(successor.state, .pending)
        XCTAssertEqual(try successor.payload.map { try JSONDecoder().decode(TenoraTask.self, from: $0) }, task)
        XCTAssertEqual(metadata.serverVersion, 4)
        XCTAssertEqual(metadata.stateValue, SyncRecordState.pendingUpload.rawValue)
    }

    func testInterruptedUploadClaimRecoversWithoutChangingIdempotencyKey() throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let outbox = SwiftDataMutationOutbox(modelContext: container.mainContext)
        let profile = LocalProfileID(rawValue: "claim-recovery-profile")
        let mutation = LocalMutation(
            profileID: profile,
            entity: .task,
            recordID: UUID().uuidString,
            operation: .delete
        )
        let now = Date(timeIntervalSince1970: 1_800_061_000)
        let abandonedLease = UUID()
        try outbox.enqueue(mutation)
        let claimed = try outbox.claim(
            ids: [mutation.id],
            profileID: profile,
            leaseID: abandonedLease,
            claimedAt: now
        )
        XCTAssertEqual(claimed.first?.state, .uploading)

        try outbox.recoverInterruptedClaims(
            profileID: profile,
            activeLeaseID: UUID(),
            staleBefore: now.addingTimeInterval(-1)
        )
        let recovered = try XCTUnwrap(outbox.pending(profileID: profile).first)
        XCTAssertEqual(recovered.id, mutation.id)
        XCTAssertEqual(recovered.state, .pending)
        XCTAssertNil(recovered.lastFailureCode)
        XCTAssertNil(recovered.lastAttemptAt)
    }

    func testCoordinatorUploadsOnlyOldestMutationForEachRecordAndRebasesSuccessor() async throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let profile = LocalProfileID(rawValue: "ordered-chain-profile")
        let accountID = UUID()
        let recordID = UUID().uuidString
        let metadata = StoredSyncMetadata(
            entity: .task,
            recordID: recordID,
            localOwnerProfileID: profile,
            updatedAt: Date(timeIntervalSince1970: 1_800_062_000)
        )
        metadata.ownerUserID = accountID
        metadata.serverVersion = 2
        metadata.stateValue = SyncRecordState.pendingUpload.rawValue
        context.insert(metadata)
        try context.save()
        let outbox = SwiftDataMutationOutbox(modelContext: context)
        let older = LocalMutation(
            profileID: profile,
            entity: .task,
            recordID: recordID,
            operation: .upsert,
            payload: try JSONEncoder().encode(TenoraTask(id: UUID(uuidString: recordID)!, title: "Older")),
            baseServerVersion: 2,
            attemptCount: 1,
            nextAttemptAt: Date(timeIntervalSince1970: 1_800_062_050),
            state: .retryScheduled
        )
        let latestTask = TenoraTask(id: UUID(uuidString: recordID)!, title: "Latest")
        let latest = LocalMutation(
            profileID: profile,
            entity: .task,
            recordID: recordID,
            operation: .upsert,
            payload: try JSONEncoder().encode(latestTask),
            baseServerVersion: 2
        )
        try outbox.enqueue(older)
        try outbox.enqueue(latest)

        let report = readyReport()
        let inventory = serverInventory(recordCount: 1, fingerprint: "existing", revision: 9)
        let selection = try PersonalSyncBootstrapPlanner.selection(
            choice: .useExistingCloud,
            profileID: profile,
            accountUserID: accountID,
            localReport: report,
            serverInventory: inventory
        )
        let remote = FakePersonalSyncRemoteService()
        remote.batchHandler = { batch in
            XCTAssertEqual(batch.mutations.map(\.clientMutationID), [older.id])
            return PersonalSyncBatchResult(
                batchID: batch.batchID,
                preparationID: batch.preparationID,
                schemaVersion: 1,
                acknowledgements: [PersonalSyncMutationAcknowledgement(
                    clientMutationID: older.id,
                    entity: .task,
                    recordID: recordID,
                    status: .applied,
                    failureCode: nil,
                    deduplicated: false,
                    serverVersion: 3,
                    currentServerVersion: nil,
                    serverRevision: 10,
                    contentHash: "version-three",
                    ordinal: 1
                )],
                highWaterRevision: 10
            )
        }
        let suiteName = "OrderedChain.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let coordinator = PersonalSyncReconciliationCoordinator(
            remote: remote,
            outbox: outbox,
            localState: PersonalSyncLocalStateStore(modelContext: context),
            cursorRepository: UserDefaultsPersonalSyncCursorRepository(profileID: profile, defaults: defaults),
            inboundApplier: FakePersonalSyncInboundApplier(),
            profileID: profile,
            accountUserID: accountID,
            selection: selection,
            currentLocalReport: report,
            currentServerInventory: inventory,
            policy: PersonalSyncExecutionPolicy(allowRead: false, allowWrite: true)
        )
        let waiting = try await coordinator.reconcile(now: Date(timeIntervalSince1970: 1_800_062_000))
        XCTAssertEqual(waiting.uploadedCount, 0)
        XCTAssertEqual(remote.appliedBatchCount, 0, "A successor must not leapfrog a predecessor in backoff")

        let result = try await coordinator.reconcile(now: Date(timeIntervalSince1970: 1_800_062_100))

        XCTAssertEqual(result.uploadedCount, 1)
        let remaining = try XCTUnwrap(outbox.pending(profileID: profile).first)
        XCTAssertEqual(try outbox.pending(profileID: profile).count, 1)
        XCTAssertEqual(remaining.id, latest.id)
        XCTAssertEqual(remaining.baseServerVersion, 3)
        XCTAssertEqual(metadata.serverVersion, 3)
        XCTAssertEqual(metadata.stateValue, SyncRecordState.pendingUpload.rawValue)
    }

    func testAppliedDeleteBlocksEditQueuedBehindIt() throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let profile = LocalProfileID(rawValue: "delete-successor-profile")
        let accountID = UUID()
        let recordID = UUID().uuidString
        let metadata = StoredSyncMetadata(
            entity: .task,
            recordID: recordID,
            localOwnerProfileID: profile,
            updatedAt: Date(timeIntervalSince1970: 1_800_063_000)
        )
        metadata.ownerUserID = accountID
        metadata.serverVersion = 4
        metadata.stateValue = SyncRecordState.pendingUpload.rawValue
        context.insert(metadata)
        try context.save()
        let outbox = SwiftDataMutationOutbox(modelContext: context)
        let deletion = LocalMutation(
            profileID: profile,
            entity: .task,
            recordID: recordID,
            operation: .delete,
            baseServerVersion: 4
        )
        try outbox.enqueue(deletion)
        let claimed = try outbox.claim(
            ids: [deletion.id],
            profileID: profile,
            leaseID: UUID(),
            claimedAt: Date(timeIntervalSince1970: 1_800_063_010)
        )
        let successor = LocalMutation(
            profileID: profile,
            entity: .task,
            recordID: recordID,
            operation: .upsert,
            payload: try JSONEncoder().encode(TenoraTask(id: UUID(uuidString: recordID)!, title: "Recreated")),
            baseServerVersion: 4
        )
        try outbox.enqueue(successor)
        let batch = PersonalSyncBatch(
            preparationID: UUID(),
            mutations: try claimed.map(PersonalSyncMutationEncoder.serverMutation)
        )
        try PersonalSyncLocalStateStore(modelContext: context).apply(
            PersonalSyncBatchResult(
                batchID: batch.batchID,
                preparationID: batch.preparationID,
                schemaVersion: 1,
                acknowledgements: [PersonalSyncMutationAcknowledgement(
                    clientMutationID: deletion.id,
                    entity: .task,
                    recordID: recordID,
                    status: .applied,
                    failureCode: nil,
                    deduplicated: false,
                    serverVersion: 5,
                    currentServerVersion: nil,
                    serverRevision: 12,
                    contentHash: "deleted",
                    ordinal: 1
                )],
                highWaterRevision: 12
            ),
            for: batch,
            localMutations: claimed,
            profileID: profile,
            accountUserID: accountID,
            acknowledgedAt: Date(timeIntervalSince1970: 1_800_063_020)
        )

        let blocked = try XCTUnwrap(outbox.pending(profileID: profile).first)
        XCTAssertEqual(blocked.id, successor.id)
        XCTAssertEqual(blocked.state, .blocked)
        XCTAssertEqual(blocked.lastFailureCode, "edited_after_remote_deletion")
        XCTAssertEqual(metadata.serverVersion, 5)
        XCTAssertEqual(metadata.stateValue, SyncRecordState.conflicted.rawValue)
    }

    func testProofMatrixLostResponseRetriesSameMutationAndServerDeduplicates() async throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let profile = LocalProfileID(rawValue: "proof-retry-profile")
        let accountID = UUID()
        let outbox = SwiftDataMutationOutbox(modelContext: context)
        let task = TenoraTask(title: "Survive a lost response")
        try await SwiftDataTaskRepository(
            modelContext: context,
            profileID: profile,
            outbox: outbox
        ).save(task)
        let mutationID = try XCTUnwrap(outbox.pending(profileID: profile).first?.id)
        let report = readyReport()
        let emptyInventory = serverInventory(recordCount: 0, fingerprint: "empty", revision: 0)
        let selection = try PersonalSyncBootstrapPlanner.selection(
            choice: .uploadThisDevice,
            profileID: profile,
            accountUserID: accountID,
            localReport: report,
            serverInventory: emptyInventory
        )
        let suiteName = "PersonalSyncProofRetry.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let server = ProofPersonalSyncServer()
        server.failAfterApplyingNextBatch = true
        let firstAttempt = Date(timeIntervalSince1970: 1_810_000_000)

        do {
            _ = try await PersonalSyncReconciliationCoordinator(
                remote: server,
                outbox: outbox,
                localState: PersonalSyncLocalStateStore(modelContext: context),
                cursorRepository: UserDefaultsPersonalSyncCursorRepository(
                    profileID: profile,
                    defaults: defaults
                ),
                inboundApplier: SwiftDataPersonalSyncInboundChangeApplier(modelContext: context),
                profileID: profile,
                accountUserID: accountID,
                selection: selection,
                currentLocalReport: report,
                currentServerInventory: emptyInventory,
                policy: PersonalSyncExecutionPolicy(allowRead: false, allowWrite: true)
            ).reconcile(now: firstAttempt)
            XCTFail("The simulated lost response must surface as a transport failure")
        } catch {
            XCTAssertEqual(error as? ProofPersonalSyncServerError, .lostResponse)
        }

        let scheduledRetry = try XCTUnwrap(outbox.pending(profileID: profile).first)
        XCTAssertEqual(scheduledRetry.id, mutationID)
        XCTAssertEqual(scheduledRetry.state, .retryScheduled)
        XCTAssertEqual(scheduledRetry.attemptCount, 1)
        XCTAssertEqual(server.uniqueAppliedMutationCount, 1)

        let result = try await PersonalSyncReconciliationCoordinator(
            remote: server,
            outbox: outbox,
            localState: PersonalSyncLocalStateStore(modelContext: context),
            cursorRepository: UserDefaultsPersonalSyncCursorRepository(
                profileID: profile,
                defaults: defaults
            ),
            inboundApplier: SwiftDataPersonalSyncInboundChangeApplier(modelContext: context),
            profileID: profile,
            accountUserID: accountID,
            selection: selection,
            currentLocalReport: report,
            currentServerInventory: emptyInventory,
            policy: PersonalSyncExecutionPolicy(allowRead: false, allowWrite: true)
        ).reconcile(now: firstAttempt.addingTimeInterval(31))

        XCTAssertEqual(result.uploadedCount, 1)
        XCTAssertEqual(server.deliveredMutationIDs, [mutationID, mutationID])
        XCTAssertEqual(server.uniqueAppliedMutationCount, 1)
        XCTAssertTrue(try outbox.pending(profileID: profile).isEmpty)
        let metadata = try XCTUnwrap(PersonalSyncMetadataStore(modelContext: context)
            .allMetadata().first)
        XCTAssertEqual(metadata.ownerUserID, accountID)
        XCTAssertEqual(metadata.serverVersion, 1)
        XCTAssertEqual(metadata.state, .synchronized)
    }

    func testProofMatrixRestoreInvalidatesEverySyncCheckpoint() throws {
        let profile = LocalProfileID(rawValue: "proof-restore-profile")
        let accountID = UUID()
        let now = Date(timeIntervalSince1970: 1_810_001_000)
        let source = try TenoraModelContainerFactory.makeInMemory()
        let restoredTask = TenoraTask(title: "Restored local copy", createdAt: now)
        source.mainContext.insert(StoredTask(task: restoredTask))
        try source.mainContext.save()
        let suiteName = "PersonalSyncProofRestore.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let payload = try TenoraDataArchive.decode(TenoraDataArchive.make(
            context: source.mainContext,
            transitionPlans: [],
            defaults: defaults,
            now: now
        ))
        let destination = try TenoraModelContainerFactory.makeInMemory()
        destination.mainContext.insert(StoredTask(task: TenoraTask(title: "Replaced copy")))
        try destination.mainContext.save()
        _ = try PersonalSyncMetadataStore(modelContext: destination.mainContext)
            .backfill(profileID: profile, now: now)
        let preparationID = UUID()
        let inventory = serverInventory(recordCount: 1, fingerprint: "old-cloud", revision: 7)
        let selection = PersonalSyncBootstrapSelection(
            choice: .uploadThisDevice,
            profileID: profile,
            accountUserID: accountID,
            preparationID: preparationID,
            localBackupDigest: "old-backup",
            serverFingerprint: "empty",
            serverHighWaterRevision: 0,
            decidedAt: now
        )
        try UserDefaultsPersonalSyncBootstrapRepository(
            profileID: profile,
            defaults: defaults
        ).save(selection)
        try UserDefaultsPersonalSyncCursorRepository(
            profileID: profile,
            defaults: defaults
        ).save(PersonalSyncCursor(
            profileID: profile,
            accountUserID: accountID,
            revision: 7,
            highWaterRevision: 7,
            updatedAt: now
        ))
        try UserDefaultsPersonalSyncBootstrapSessionRepository(
            profileID: profile,
            defaults: defaults
        ).save(PersonalSyncBootstrapSession(
            schemaVersion: 1,
            sessionID: UUID(),
            profileID: profile,
            accountUserID: accountID,
            choice: .uploadThisDevice,
            preparationID: preparationID,
            backupDigest: "old-backup",
            initialServerFingerprint: "empty",
            initialServerHighWaterRevision: 0,
            mutationIdentifierDigest: "old-mutations",
            mutationIDs: [],
            confirmedMutationCount: 0,
            blockedMutationCount: 0,
            lastServerHighWaterRevision: 7,
            phase: .complete,
            startedAt: now,
            updatedAt: now
        ))
        try UserDefaultsPersonalSyncCloudReplacementSessionRepository(
            profileID: profile,
            defaults: defaults
        ).save(PersonalSyncCloudReplacementSession(
            schemaVersion: 1,
            sessionID: UUID(),
            confirmationID: UUID(),
            profileID: profile,
            accountUserID: accountID,
            preparationID: UUID(),
            backupDigest: "old-backup",
            serverInventory: inventory,
            phase: .complete,
            confirmedAt: now,
            expiresAt: now.addingTimeInterval(900),
            updatedAt: now
        ))

        try TenoraDataArchive.restore(
            payload,
            context: destination.mainContext,
            defaults: defaults,
            profileID: profile
        )

        XCTAssertNil(UserDefaultsPersonalSyncBootstrapRepository(
            profileID: profile,
            defaults: defaults
        ).selection())
        XCTAssertNil(try UserDefaultsPersonalSyncCursorRepository(
            profileID: profile,
            defaults: defaults
        ).load(accountUserID: accountID))
        XCTAssertNil(try UserDefaultsPersonalSyncBootstrapSessionRepository(
            profileID: profile,
            defaults: defaults
        ).load(accountUserID: accountID))
        XCTAssertNil(try UserDefaultsPersonalSyncCloudReplacementSessionRepository(
            profileID: profile,
            defaults: defaults
        ).load(accountUserID: accountID))
        XCTAssertEqual(
            try destination.mainContext.fetch(FetchDescriptor<StoredTask>()).map(\.domainModel),
            [restoredTask]
        )
        let metadata = try PersonalSyncMetadataStore(modelContext: destination.mainContext).allMetadata()
        XCTAssertEqual(metadata.count, 1)
        XCTAssertEqual(metadata.first?.state, .localOnly)
        XCTAssertNil(metadata.first?.ownerUserID)
        XCTAssertNil(metadata.first?.serverVersion)
        XCTAssertTrue(try SwiftDataMutationOutbox(
            modelContext: destination.mainContext
        ).pending(profileID: profile).isEmpty)
    }

    func testProofMatrixAccountSwitchKeepsProfileCheckpointsIsolated() throws {
        let profileA = LocalProfileID(rawValue: "proof-account-a")
        let profileB = LocalProfileID(rawValue: "proof-account-b")
        let accountA = UUID()
        let accountB = UUID()
        let now = Date(timeIntervalSince1970: 1_810_002_000)
        let suiteName = "PersonalSyncProofAccountSwitch.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let cursorA = UserDefaultsPersonalSyncCursorRepository(profileID: profileA, defaults: defaults)
        let cursorB = UserDefaultsPersonalSyncCursorRepository(profileID: profileB, defaults: defaults)
        try cursorA.save(PersonalSyncCursor(
            profileID: profileA,
            accountUserID: accountA,
            revision: 3,
            highWaterRevision: 3,
            updatedAt: now
        ))
        try cursorB.save(PersonalSyncCursor(
            profileID: profileB,
            accountUserID: accountB,
            revision: 9,
            highWaterRevision: 9,
            updatedAt: now
        ))

        XCTAssertEqual(try cursorA.load(accountUserID: accountA)?.revision, 3)
        XCTAssertEqual(try cursorB.load(accountUserID: accountB)?.revision, 9)
        XCTAssertThrowsError(try cursorA.load(accountUserID: accountB)) {
            XCTAssertEqual($0 as? PersonalSyncCursorRepositoryError, .accountMismatch)
        }
        PersonalSyncLocalCheckpointInvalidator.invalidate(
            profileID: profileA,
            defaults: defaults
        )
        XCTAssertNil(try cursorA.load(accountUserID: accountA))
        XCTAssertEqual(try cursorB.load(accountUserID: accountB)?.revision, 9)
    }

    func testProofMatrixTwoDevicesConvergeAfterIndependentOfflineEdits() async throws {
        let server = ProofPersonalSyncServer()
        let accountID = UUID()
        let deviceA = try TenoraModelContainerFactory.makeInMemory()
        let profileA = LocalProfileID(rawValue: "proof-device-a")
        let outboxA = SwiftDataMutationOutbox(modelContext: deviceA.mainContext)
        let tasksA = SwiftDataTaskRepository(
            modelContext: deviceA.mainContext,
            profileID: profileA,
            outbox: outboxA
        )
        var sharedTask = TenoraTask(title: "Initial shared task")
        try await tasksA.save(sharedTask)
        let reportA = readyReport(backupDigest: "device-a")
        let emptyInventory = serverInventory(recordCount: 0, fingerprint: "empty", revision: 0)
        let selectionA = try PersonalSyncBootstrapPlanner.selection(
            choice: .uploadThisDevice,
            profileID: profileA,
            accountUserID: accountID,
            localReport: reportA,
            serverInventory: emptyInventory
        )
        let defaultsAName = "PersonalSyncProofDeviceA.\(UUID().uuidString)"
        let defaultsA = try XCTUnwrap(UserDefaults(suiteName: defaultsAName))
        defer { defaultsA.removePersistentDomain(forName: defaultsAName) }
        let cursorA = UserDefaultsPersonalSyncCursorRepository(profileID: profileA, defaults: defaultsA)

        _ = try await PersonalSyncReconciliationCoordinator(
            remote: server,
            outbox: outboxA,
            localState: PersonalSyncLocalStateStore(modelContext: deviceA.mainContext),
            cursorRepository: cursorA,
            inboundApplier: SwiftDataPersonalSyncInboundChangeApplier(modelContext: deviceA.mainContext),
            profileID: profileA,
            accountUserID: accountID,
            selection: selectionA,
            currentLocalReport: reportA,
            currentServerInventory: emptyInventory,
            policy: PersonalSyncExecutionPolicy(allowRead: true, allowWrite: true)
        ).reconcile(now: Date(timeIntervalSince1970: 1_810_003_000))

        let deviceB = try TenoraModelContainerFactory.makeInMemory()
        let profileB = LocalProfileID(rawValue: "proof-device-b")
        let outboxB = SwiftDataMutationOutbox(modelContext: deviceB.mainContext)
        let reportB = readyReport(backupDigest: "device-b")
        let existingInventory = try await server.fetchPersonalSyncInventory()
        let selectionB = try PersonalSyncBootstrapPlanner.selection(
            choice: .useExistingCloud,
            profileID: profileB,
            accountUserID: accountID,
            localReport: reportB,
            serverInventory: existingInventory
        )
        let defaultsBName = "PersonalSyncProofDeviceB.\(UUID().uuidString)"
        let defaultsB = try XCTUnwrap(UserDefaults(suiteName: defaultsBName))
        defer { defaultsB.removePersistentDomain(forName: defaultsBName) }
        let cursorB = UserDefaultsPersonalSyncCursorRepository(profileID: profileB, defaults: defaultsB)
        _ = try await PersonalSyncReconciliationCoordinator(
            remote: server,
            outbox: outboxB,
            localState: PersonalSyncLocalStateStore(modelContext: deviceB.mainContext),
            cursorRepository: cursorB,
            inboundApplier: SwiftDataPersonalSyncInboundChangeApplier(modelContext: deviceB.mainContext),
            profileID: profileB,
            accountUserID: accountID,
            selection: selectionB,
            currentLocalReport: reportB,
            currentServerInventory: existingInventory,
            policy: PersonalSyncExecutionPolicy(allowRead: true, allowWrite: true)
        ).reconcile(now: Date(timeIntervalSince1970: 1_810_003_010))

        sharedTask.title = "Edited offline on device A"
        try await tasksA.save(sharedTask)
        let sharedHabit = Habit(name: "Created offline on device B")
        try SwiftDataHabitRepository(
            modelContext: deviceB.mainContext,
            profileID: profileB,
            outbox: outboxB
        ).saveHabit(sharedHabit)

        _ = try await PersonalSyncReconciliationCoordinator(
            remote: server,
            outbox: outboxA,
            localState: PersonalSyncLocalStateStore(modelContext: deviceA.mainContext),
            cursorRepository: cursorA,
            inboundApplier: SwiftDataPersonalSyncInboundChangeApplier(modelContext: deviceA.mainContext),
            profileID: profileA,
            accountUserID: accountID,
            selection: selectionA,
            currentLocalReport: reportA,
            currentServerInventory: emptyInventory,
            policy: PersonalSyncExecutionPolicy(allowRead: true, allowWrite: true)
        ).reconcile(now: Date(timeIntervalSince1970: 1_810_003_020))
        _ = try await PersonalSyncReconciliationCoordinator(
            remote: server,
            outbox: outboxB,
            localState: PersonalSyncLocalStateStore(modelContext: deviceB.mainContext),
            cursorRepository: cursorB,
            inboundApplier: SwiftDataPersonalSyncInboundChangeApplier(modelContext: deviceB.mainContext),
            profileID: profileB,
            accountUserID: accountID,
            selection: selectionB,
            currentLocalReport: reportB,
            currentServerInventory: existingInventory,
            policy: PersonalSyncExecutionPolicy(allowRead: true, allowWrite: true)
        ).reconcile(now: Date(timeIntervalSince1970: 1_810_003_030))
        _ = try await PersonalSyncReconciliationCoordinator(
            remote: server,
            outbox: outboxA,
            localState: PersonalSyncLocalStateStore(modelContext: deviceA.mainContext),
            cursorRepository: cursorA,
            inboundApplier: SwiftDataPersonalSyncInboundChangeApplier(modelContext: deviceA.mainContext),
            profileID: profileA,
            accountUserID: accountID,
            selection: selectionA,
            currentLocalReport: reportA,
            currentServerInventory: emptyInventory,
            policy: PersonalSyncExecutionPolicy(allowRead: true, allowWrite: true)
        ).reconcile(now: Date(timeIntervalSince1970: 1_810_003_040))

        XCTAssertEqual(
            try deviceA.mainContext.fetch(FetchDescriptor<StoredTask>()).map(\.domainModel),
            [sharedTask]
        )
        XCTAssertEqual(
            try deviceB.mainContext.fetch(FetchDescriptor<StoredTask>()).map(\.domainModel),
            [sharedTask]
        )
        XCTAssertEqual(
            try deviceA.mainContext.fetch(FetchDescriptor<StoredHabit>()).map(\.domainModel),
            [sharedHabit]
        )
        XCTAssertEqual(
            try deviceB.mainContext.fetch(FetchDescriptor<StoredHabit>()).map(\.domainModel),
            [sharedHabit]
        )
        XCTAssertTrue(try outboxA.pending(profileID: profileA).isEmpty)
        XCTAssertTrue(try outboxB.pending(profileID: profileB).isEmpty)
        XCTAssertEqual(try cursorA.load(accountUserID: accountID)?.revision, 3)
        XCTAssertEqual(try cursorB.load(accountUserID: accountID)?.revision, 3)
        XCTAssertEqual(server.uniqueAppliedMutationCount, 3)
    }

    func testProductionPersonalSyncGatesAreEnabledButDevelopmentToolsRemainHidden() {
        XCTAssertTrue(TenoraFeatures.personalSyncSetupEnabled)
        XCTAssertTrue(TenoraFeatures.personalSyncReadEnabled)
        XCTAssertTrue(TenoraFeatures.personalSyncWriteEnabled)
        XCTAssertFalse(TenoraFeatures.personalSyncDevelopmentEnabled)
        XCTAssertTrue(TenoraFeatures.personalSyncSetupAvailable)
        XCTAssertTrue(TenoraFeatures.personalSyncExecutionAvailable)
    }

    func testSignedDeviceValidationPersistsOnlyContentFreeProgress() throws {
        let suiteName = "PersonalSyncValidation.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let repository = UserDefaultsPersonalSyncValidationRepository(
            profileID: LocalProfileID(rawValue: "validation-a"),
            defaults: defaults
        )
        let startedAt = Date(timeIntervalSince1970: 1_900_000_000)
        var run = PersonalSyncValidationRun.start(
            role: .firstDevice,
            cursorRevision: nil,
            at: startedAt
        )
        try repository.save(run)
        run = run.observing(cursorRevision: 4, at: startedAt.addingTimeInterval(10))
        try repository.save(run)
        XCTAssertEqual(run.stage, .waitingForLaterChange)
        run = run.observing(cursorRevision: 7, at: startedAt.addingTimeInterval(20))
        try repository.save(run)
        run = run.confirmingInterruptionRecovery(at: startedAt.addingTimeInterval(30))
        try repository.save(run)
        run = run.confirmingConvergence(at: startedAt.addingTimeInterval(40))
        try repository.save(run)

        XCTAssertEqual(try repository.load(), run)
        XCTAssertTrue(run.isComplete)
        XCTAssertEqual(run.baselineCursorRevision, 4)
        XCTAssertEqual(run.latestCursorRevision, 7)

        let encoded = try JSONEncoder().encode(run)
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any]).keys
        XCTAssertFalse(keys.contains("accountUserID"))
        XCTAssertFalse(keys.contains("recordID"))
        XCTAssertFalse(keys.contains("payload"))
        XCTAssertFalse(keys.contains("contentHash"))
    }

    func testSignedDeviceValidationReportIsPortableAndExcludesLocalIdentifiers() throws {
        let start = Date(timeIntervalSince1970: 1_900_000_000)
        let run = PersonalSyncValidationRun.start(
            role: .secondDevice,
            cursorRevision: 12,
            at: start
        )
        .observing(cursorRevision: 15, at: start.addingTimeInterval(10))
        .confirmingInterruptionRecovery(at: start.addingTimeInterval(20))
        .confirmingConvergence(at: start.addingTimeInterval(30))
        let report = PersonalSyncValidationReport(
            run: run,
            generatedAt: start.addingTimeInterval(40)
        )

        let data = try report.encodedData()
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertTrue(report.isComplete)
        XCTAssertEqual(report.baselineCursorRevision, 12)
        XCTAssertEqual(report.latestCursorRevision, 15)
        XCTAssertFalse(json.contains(run.runID.uuidString))
        XCTAssertFalse(object.keys.contains("accountUserID"))
        XCTAssertFalse(object.keys.contains("profileID"))
        XCTAssertFalse(object.keys.contains("recordID"))
        XCTAssertFalse(object.keys.contains("payload"))
        XCTAssertFalse(object.keys.contains("contentHash"))
    }

    func testSignedDeviceValidationReportRoundTripsForCrossDeviceComparison() throws {
        let start = Date(timeIntervalSince1970: 1_900_000_000)
        let run = PersonalSyncValidationRun.start(
            role: .firstDevice,
            cursorRevision: 10,
            at: start
        )
        .observing(cursorRevision: 14, at: start.addingTimeInterval(10))
        .confirmingInterruptionRecovery(at: start.addingTimeInterval(20))
        .confirmingConvergence(at: start.addingTimeInterval(30))
        let report = PersonalSyncValidationReport(
            run: run,
            generatedAt: start.addingTimeInterval(40)
        )

        XCTAssertEqual(
            try PersonalSyncValidationReport.decode(report.encodedData()),
            report
        )
    }

    func testSignedDeviceValidationPairRequiresCompletedDistinctRolesAtSameCheckpoint() throws {
        let start = Date(timeIntervalSince1970: 1_900_000_000)
        let first = completeValidationReport(
            role: .firstDevice,
            baseline: 4,
            latest: 9,
            start: start
        )
        let second = completeValidationReport(
            role: .secondDevice,
            baseline: 7,
            latest: 9,
            start: start.addingTimeInterval(60)
        )

        let summary = try PersonalSyncValidationPairValidator.compare(first, with: second)

        XCTAssertEqual(summary.sharedCheckpointRevision, 9)
        XCTAssertEqual(summary.firstDeviceGeneratedAt, first.generatedAt)
        XCTAssertEqual(summary.secondDeviceGeneratedAt, second.generatedAt)
        XCTAssertEqual(
            try PersonalSyncValidationPairValidator.compare(second, with: first),
            summary
        )
    }

    func testSignedDeviceValidationPairRejectsDuplicateRoleAndCheckpointMismatch() throws {
        let start = Date(timeIntervalSince1970: 1_900_000_000)
        let first = completeValidationReport(
            role: .firstDevice,
            baseline: 2,
            latest: 5,
            start: start
        )
        let duplicate = completeValidationReport(
            role: .firstDevice,
            baseline: 3,
            latest: 5,
            start: start.addingTimeInterval(60)
        )
        let mismatched = completeValidationReport(
            role: .secondDevice,
            baseline: 4,
            latest: 6,
            start: start.addingTimeInterval(120)
        )

        XCTAssertThrowsError(
            try PersonalSyncValidationPairValidator.compare(first, with: duplicate)
        ) { error in
            XCTAssertEqual(error as? PersonalSyncValidationPairError, .duplicateDeviceRole)
        }
        XCTAssertThrowsError(
            try PersonalSyncValidationPairValidator.compare(first, with: mismatched)
        ) { error in
            XCTAssertEqual(error as? PersonalSyncValidationPairError, .checkpointMismatch)
        }
    }

    func testSignedDeviceValidationPairRejectsIncompleteOrInvalidCheckpointEvidence() throws {
        let start = Date(timeIntervalSince1970: 1_900_000_000)
        let complete = completeValidationReport(
            role: .firstDevice,
            baseline: 4,
            latest: 8,
            start: start
        )
        let incomplete = PersonalSyncValidationReport(
            run: PersonalSyncValidationRun.start(
                role: .secondDevice,
                cursorRevision: 8,
                at: start.addingTimeInterval(60)
            ),
            generatedAt: start.addingTimeInterval(70)
        )

        XCTAssertThrowsError(
            try PersonalSyncValidationPairValidator.compare(complete, with: incomplete)
        ) { error in
            XCTAssertEqual(
                error as? PersonalSyncValidationPairError,
                .incompleteDevice(.secondDevice)
            )
        }

        var tamperedObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: complete.encodedData()) as? [String: Any]
        )
        tamperedObject["baselineCursorRevision"] = 8
        tamperedObject["latestCursorRevision"] = 8
        let tamperedData = try JSONSerialization.data(withJSONObject: tamperedObject)
        let tampered = try PersonalSyncValidationReport.decode(tamperedData)
        let validSecond = completeValidationReport(
            role: .secondDevice,
            baseline: 5,
            latest: 8,
            start: start.addingTimeInterval(120)
        )
        XCTAssertThrowsError(
            try PersonalSyncValidationPairValidator.compare(tampered, with: validSecond)
        ) { error in
            XCTAssertEqual(
                error as? PersonalSyncValidationPairError,
                .invalidCheckpoint(.firstDevice)
            )
        }
    }

    private func completeValidationReport(
        role: PersonalSyncValidationDeviceRole,
        baseline: Int64,
        latest: Int64,
        start: Date
    ) -> PersonalSyncValidationReport {
        let run = PersonalSyncValidationRun.start(
            role: role,
            cursorRevision: baseline,
            at: start
        )
        .observing(cursorRevision: latest, at: start.addingTimeInterval(10))
        .confirmingInterruptionRecovery(at: start.addingTimeInterval(20))
        .confirmingConvergence(at: start.addingTimeInterval(30))
        return PersonalSyncValidationReport(
            run: run,
            generatedAt: start.addingTimeInterval(40)
        )
    }

    func testSignedDeviceValidationIsProfileIsolatedAndCannotRegress() throws {
        let suiteName = "PersonalSyncValidationIsolation.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let firstRepository = UserDefaultsPersonalSyncValidationRepository(
            profileID: LocalProfileID(rawValue: "validation-first"),
            defaults: defaults
        )
        let otherRepository = UserDefaultsPersonalSyncValidationRepository(
            profileID: LocalProfileID(rawValue: "validation-other"),
            defaults: defaults
        )
        let start = Date(timeIntervalSince1970: 1_900_000_000)
        let current = PersonalSyncValidationRun.start(
            role: .secondDevice,
            cursorRevision: 5,
            at: start
        ).observing(cursorRevision: 8, at: start.addingTimeInterval(10))
        try firstRepository.save(current)

        XCTAssertNil(try otherRepository.load())

        let regressed = PersonalSyncValidationRun(
            schemaVersion: current.schemaVersion,
            runID: current.runID,
            deviceRole: current.deviceRole,
            startedAt: current.startedAt,
            baselineCursorRevision: 5,
            latestCursorRevision: 7,
            startingCopyEstablishedAt: current.startingCopyEstablishedAt,
            laterChangeObservedAt: current.laterChangeObservedAt,
            interruptionRecoveryConfirmedAt: nil,
            convergenceConfirmedAt: nil,
            updatedAt: start.addingTimeInterval(20)
        )
        XCTAssertThrowsError(try firstRepository.save(regressed)) { error in
            XCTAssertEqual(
                error as? PersonalSyncValidationRepositoryError,
                .progressRegressed
            )
        }
    }

    func testDisabledLifecycleCannotCreateValidationEvidence() throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let lifecycle = PersonalSyncLifecycleStore(
            remote: FakePersonalSyncRemoteService(),
            modelContext: container.mainContext,
            outbox: SwiftDataMutationOutbox(modelContext: container.mainContext),
            profileID: LocalProfileID(rawValue: "validation-disabled"),
            developmentEnabled: false
        )

        lifecycle.startValidation(as: .firstDevice)
        lifecycle.confirmValidationInterruptionRecovery()
        lifecycle.confirmValidationConvergence()

        XCTAssertNil(lifecycle.validationRun)
    }

    func testLifecycleCanStillBeDisabledByEmergencyProductionPolicy() throws {
        let container = try TenoraModelContainerFactory.makeInMemory()
        let remote = FakePersonalSyncRemoteService()
        let lifecycle = PersonalSyncLifecycleStore(
            remote: remote,
            modelContext: container.mainContext,
            outbox: SwiftDataMutationOutbox(modelContext: container.mainContext),
            profileID: LocalProfileID(rawValue: "lifecycle-disabled"),
            developmentEnabled: false,
            productionEnabled: false,
            executionPolicy: .disabled
        )

        lifecycle.inspect(accountUserID: UUID())

        XCTAssertEqual(lifecycle.status, .unavailable)
        XCTAssertEqual(remote.inventoryReadCount, 0)
        XCTAssertEqual(remote.appliedBatchCount, 0)
        XCTAssertEqual(remote.readCount, 0)
    }

    func testLifecycleReportsOnlyContentFreeSetupStates() throws {
        let suiteName = "PersonalSyncLifecycleStates.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try TenoraModelContainerFactory.makeInMemory()
        let profile = LocalProfileID(rawValue: "lifecycle-states")
        let accountID = UUID()
        let lifecycle = PersonalSyncLifecycleStore(
            remote: FakePersonalSyncRemoteService(),
            modelContext: container.mainContext,
            outbox: SwiftDataMutationOutbox(modelContext: container.mainContext),
            profileID: profile,
            developmentEnabled: false,
            productionEnabled: true,
            executionPolicy: .readWrite,
            defaults: defaults
        )

        lifecycle.inspect(accountUserID: nil)
        XCTAssertEqual(lifecycle.status, .signedOut)
        lifecycle.inspect(accountUserID: accountID)
        XCTAssertEqual(lifecycle.status, .setupRequired)

        let localChoice = try PersonalSyncBootstrapPlanner.selection(
            choice: .deviceOnly,
            profileID: profile,
            accountUserID: accountID,
            localReport: nil,
            serverInventory: nil
        )
        try UserDefaultsPersonalSyncBootstrapRepository(
            profileID: profile,
            defaults: defaults
        ).save(localChoice)
        lifecycle.inspect(accountUserID: accountID)
        XCTAssertEqual(lifecycle.status, .deviceOnly)

        let cloudChoice = PersonalSyncBootstrapSelection(
            choice: .useExistingCloud,
            profileID: profile,
            accountUserID: accountID,
            preparationID: UUID(),
            localBackupDigest: "private-digest",
            serverFingerprint: "cloud-digest",
            serverHighWaterRevision: 8,
            decidedAt: Date()
        )
        try UserDefaultsPersonalSyncBootstrapRepository(
            profileID: profile,
            defaults: defaults
        ).save(cloudChoice)
        lifecycle.inspect(accountUserID: accountID)
        XCTAssertEqual(lifecycle.status, .cloudReplacementRequired(recordCount: nil))
    }

    func testLifecycleSurfacesDurableRetryWithoutContent() throws {
        let suiteName = "PersonalSyncLifecycleRetry.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try TenoraModelContainerFactory.makeInMemory()
        let profile = LocalProfileID(rawValue: "lifecycle-retry")
        let accountID = UUID()
        let outbox = SwiftDataMutationOutbox(modelContext: container.mainContext)
        let mutation = LocalMutation(
            profileID: profile,
            entity: .task,
            recordID: UUID().uuidString,
            operation: .upsert,
            payload: try JSONEncoder().encode(PersonalSyncJSONValue.object(["title": .string("private")]))
        )
        try outbox.enqueue(mutation)
        let retryAt = Date(timeIntervalSince1970: 1_900_000_030)
        try outbox.recordAttempt(
            ids: [mutation.id],
            profileID: profile,
            attemptedAt: Date(timeIntervalSince1970: 1_900_000_000),
            outcome: .retryable(failureCode: "transport")
        )
        let selection = PersonalSyncBootstrapSelection(
            choice: .uploadThisDevice,
            profileID: profile,
            accountUserID: accountID,
            preparationID: UUID(),
            localBackupDigest: "private-digest",
            serverFingerprint: "empty",
            serverHighWaterRevision: 0,
            decidedAt: Date()
        )
        try UserDefaultsPersonalSyncBootstrapRepository(
            profileID: profile,
            defaults: defaults
        ).save(selection)
        let lifecycle = PersonalSyncLifecycleStore(
            remote: FakePersonalSyncRemoteService(),
            modelContext: container.mainContext,
            outbox: outbox,
            profileID: profile,
            developmentEnabled: true,
            defaults: defaults
        )

        lifecycle.inspect(accountUserID: accountID)

        XCTAssertEqual(lifecycle.status, .retryScheduled(pendingCount: 1, nextAttemptAt: retryAt))
    }

    func testSessionProgressComparesPersistedDatesWithoutFalseRegression() throws {
        let suite = "FractionalSessionDate-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for fraction in [0.0000002, 0.0002441, 0.0011223, 0.1234567, 0.5000001, 0.9998779] {
            let profile = LocalProfileID(rawValue: "fractional-session")
            let account = UUID()
            let date = Date(timeIntervalSince1970: 1_796_234_567 + fraction)
            let repository = UserDefaultsPersonalSyncBootstrapSessionRepository(profileID: profile, defaults: defaults)
            repository.clear()
            let session = PersonalSyncBootstrapSession(
                schemaVersion: 1, sessionID: UUID(), profileID: profile, accountUserID: account,
                choice: .uploadThisDevice, preparationID: UUID(), backupDigest: "backup",
                initialServerFingerprint: "empty", initialServerHighWaterRevision: 0,
                mutationIdentifierDigest: "mutations", mutationIDs: [UUID()],
                confirmedMutationCount: 0, blockedMutationCount: 0, lastServerHighWaterRevision: 0,
                phase: .uploading, startedAt: date, updatedAt: date
            )
            try repository.save(session)
            try repository.save(session.updating(confirmedMutationCount: 1, lastServerHighWaterRevision: 1, phase: .awaitingDownload, at: date))
            let loaded = try XCTUnwrap(repository.load(accountUserID: account))
            try repository.save(loaded.updating(phase: .downloading, at: date))
            XCTAssertEqual(try repository.load(accountUserID: account)?.confirmedMutationCount, 1)
            XCTAssertThrowsError(try repository.save(loaded.updating(confirmedMutationCount: 0, at: date)))
        }
    }

    func testProductionLifecycleStagesUploadsReplaysAndPublishesCurrentState() async throws {
        let suiteName = "PersonalSyncLifecycleExecution.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "PersonalSyncLifecycleExecution-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = try TenoraModelContainerFactory.makeInMemory()
        let profile = LocalProfileID(rawValue: "lifecycle-execution")
        let accountID = UUID()
        let task = TenoraTask(title: "Private test task")
        container.mainContext.insert(StoredTask(task: task))
        try container.mainContext.save()
        _ = try PersonalSyncMetadataStore(modelContext: container.mainContext)
            .backfill(profileID: profile)
        let report = try PersonalSyncPreparationService.prepare(
            context: container.mainContext,
            transitionPlans: [],
            profileID: profile,
            defaults: defaults,
            directory: directory
        ).report
        XCTAssertTrue(try PersonalSyncPreparationService.contentEvidenceMatches(report, context: container.mainContext))
        let remote = FakePersonalSyncRemoteService()
        let selection = try PersonalSyncBootstrapPlanner.selection(
            choice: .uploadThisDevice,
            profileID: profile,
            accountUserID: accountID,
            localReport: report,
            serverInventory: remote.inventory
        )
        try UserDefaultsPersonalSyncBootstrapRepository(
            profileID: profile,
            defaults: defaults
        ).save(selection)
        remote.batchHandler = { batch in
            let acknowledgements = batch.mutations.enumerated().map { index, mutation in
                PersonalSyncMutationAcknowledgement(
                    clientMutationID: mutation.clientMutationID,
                    entity: mutation.entity,
                    recordID: mutation.recordID,
                    status: .applied,
                    failureCode: nil,
                    deduplicated: false,
                    serverVersion: 1,
                    currentServerVersion: nil,
                    serverRevision: Int64(index + 1),
                    contentHash: "content-hash-\(index)",
                    ordinal: index + 1
                )
            }
            remote.changePageHandler = { afterRevision, _ in
                guard afterRevision == 0, let mutation = batch.mutations.first else {
                    return PersonalSyncChangePage(
                        schemaVersion: 1,
                        changes: [],
                        nextRevision: 1,
                        highWaterRevision: 1,
                        hasMore: false
                    )
                }
                return PersonalSyncChangePage(
                    schemaVersion: 1,
                    changes: [PersonalSyncServerChange(
                        revision: 1,
                        entity: mutation.entity,
                        recordID: mutation.recordID,
                        operation: mutation.operation,
                        serverVersion: 1,
                        contentHash: "content-hash-0",
                        payload: mutation.payload,
                        deletedAt: nil,
                        changedAt: Date()
                    )],
                    nextRevision: 1,
                    highWaterRevision: 1,
                    hasMore: false
                )
            }
            return PersonalSyncBatchResult(
                batchID: batch.batchID,
                preparationID: batch.preparationID,
                schemaVersion: 1,
                acknowledgements: acknowledgements,
                highWaterRevision: 1
            )
        }
        var reloadedAfterInbound = false
        let lifecycle = PersonalSyncLifecycleStore(
            remote: remote,
            modelContext: container.mainContext,
            outbox: SwiftDataMutationOutbox(modelContext: container.mainContext),
            profileID: profile,
            developmentEnabled: false,
            productionEnabled: true,
            executionPolicy: .readWrite,
            defaults: defaults,
            safetyArtifactDirectory: directory,
            didApplyRemoteChanges: { reloadedAfterInbound = true }
        )

        await lifecycle.synchronize(accountUserID: accountID)

        guard case .current(_, let revision) = lifecycle.status else {
            return XCTFail("Expected a current lifecycle state, got \(lifecycle.status)")
        }
        XCTAssertEqual(revision, 1)
        XCTAssertEqual(remote.inventoryReadCount, 1)
        XCTAssertEqual(remote.appliedBatchCount, 1)
        XCTAssertEqual(remote.readCount, 2)
        XCTAssertTrue(reloadedAfterInbound)
        XCTAssertTrue(try SwiftDataMutationOutbox(modelContext: container.mainContext)
            .pending(profileID: profile).isEmpty)

        await lifecycle.synchronize(accountUserID: accountID)

        guard case .current(_, let repeatedRevision) = lifecycle.status else {
            return XCTFail("Expected repeated sync to stay current, got \(lifecycle.status)")
        }
        XCTAssertEqual(repeatedRevision, 1)
        XCTAssertEqual(remote.inventoryReadCount, 1)
        XCTAssertEqual(remote.appliedBatchCount, 1)
        XCTAssertEqual(remote.readCount, 3)
    }

    func testDevelopmentLifecycleNeverReplacesCloudCopyDuringAutomaticSync() async throws {
        let suiteName = "PersonalSyncLifecycleNoAutomaticReplacement.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "PersonalSyncNoAutomaticReplacement-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = try TenoraModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let profile = LocalProfileID(rawValue: "no-automatic-replacement")
        let accountID = UUID()
        let localTask = TenoraTask(title: "Keep local until confirmed")
        context.insert(StoredTask(task: localTask))
        try context.save()
        _ = try PersonalSyncMetadataStore(modelContext: context).backfill(profileID: profile)
        let report = try PersonalSyncPreparationService.prepare(
            context: context,
            transitionPlans: [],
            profileID: profile,
            defaults: defaults,
            directory: directory
        ).report
        let cloudTask = TenoraTask(title: "Cloud copy")
        let changes = [serverChange(
            revision: 1,
            entity: .task,
            recordID: cloudTask.id.uuidString,
            value: cloudTask
        )]
        let inventory = try PersonalSyncCloudSnapshotValidator.inventory(
            for: changes,
            highWaterRevision: 1
        )
        let selection = try PersonalSyncBootstrapPlanner.selection(
            choice: .useExistingCloud,
            profileID: profile,
            accountUserID: accountID,
            localReport: report,
            serverInventory: inventory
        )
        try UserDefaultsPersonalSyncBootstrapRepository(
            profileID: profile,
            defaults: defaults
        ).save(selection)
        let remote = FakePersonalSyncRemoteService()
        remote.inventory = inventory
        remote.changePageHandler = { _, _ in
            PersonalSyncChangePage(
                schemaVersion: 1,
                changes: changes,
                nextRevision: 1,
                highWaterRevision: 1,
                hasMore: false
            )
        }
        let lifecycle = PersonalSyncLifecycleStore(
            remote: remote,
            modelContext: context,
            outbox: SwiftDataMutationOutbox(modelContext: context),
            profileID: profile,
            developmentEnabled: true,
            defaults: defaults,
            safetyArtifactDirectory: directory
        )

        await lifecycle.synchronize(accountUserID: accountID)

        XCTAssertEqual(lifecycle.status, .cloudReplacementRequired(recordCount: nil))
        XCTAssertEqual(try context.fetch(FetchDescriptor<StoredTask>()).map(\.domainModel), [localTask])
        XCTAssertEqual(remote.inventoryReadCount, 0)
        XCTAssertEqual(remote.readCount, 0)
    }

    func testConfirmedDevelopmentCloudReplacementContinuesWithIncrementalSync() async throws {
        let suiteName = "PersonalSyncLifecycleCloudReplacement.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "PersonalSyncLifecycleCloudReplacement-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = try TenoraModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let profile = LocalProfileID(rawValue: "lifecycle-cloud-replacement")
        let accountID = UUID()
        context.insert(StoredTask(task: TenoraTask(title: "Local starting copy")))
        try context.save()
        _ = try PersonalSyncMetadataStore(modelContext: context).backfill(profileID: profile)
        let report = try PersonalSyncPreparationService.prepare(
            context: context,
            transitionPlans: [],
            profileID: profile,
            defaults: defaults,
            directory: directory
        ).report
        let cloudTask = TenoraTask(title: "Cloud starting copy")
        let cloudHabit = Habit(name: "Later device change")
        let firstChange = serverChange(
            revision: 1,
            entity: .task,
            recordID: cloudTask.id.uuidString,
            value: cloudTask
        )
        let secondChange = serverChange(
            revision: 2,
            entity: .habit,
            recordID: cloudHabit.id.uuidString,
            value: cloudHabit
        )
        let initialInventory = try PersonalSyncCloudSnapshotValidator.inventory(
            for: [firstChange],
            highWaterRevision: 1
        )
        let selection = try PersonalSyncBootstrapPlanner.selection(
            choice: .useExistingCloud,
            profileID: profile,
            accountUserID: accountID,
            localReport: report,
            serverInventory: initialInventory
        )
        try UserDefaultsPersonalSyncBootstrapRepository(
            profileID: profile,
            defaults: defaults
        ).save(selection)
        let remote = FakePersonalSyncRemoteService()
        remote.inventory = initialInventory
        var includeIncrementalChange = false
        remote.changePageHandler = { afterRevision, _ in
            if afterRevision == 0 {
                return PersonalSyncChangePage(
                    schemaVersion: 1,
                    changes: [firstChange],
                    nextRevision: 1,
                    highWaterRevision: 1,
                    hasMore: false
                )
            }
            if includeIncrementalChange, afterRevision == 1 {
                return PersonalSyncChangePage(
                    schemaVersion: 1,
                    changes: [secondChange],
                    nextRevision: 2,
                    highWaterRevision: 2,
                    hasMore: false
                )
            }
            return PersonalSyncChangePage(
                schemaVersion: 1,
                changes: [],
                nextRevision: afterRevision,
                highWaterRevision: afterRevision,
                hasMore: false
            )
        }
        var reloadCount = 0
        let lifecycle = PersonalSyncLifecycleStore(
            remote: remote,
            modelContext: context,
            outbox: SwiftDataMutationOutbox(modelContext: context),
            profileID: profile,
            developmentEnabled: true,
            defaults: defaults,
            safetyArtifactDirectory: directory,
            didApplyRemoteChanges: { reloadCount += 1 }
        )

        await lifecycle.synchronize(accountUserID: accountID)
        XCTAssertEqual(lifecycle.status, .cloudReplacementRequired(recordCount: nil))

        await lifecycle.replaceWithSelectedCloudCopy(accountUserID: accountID)

        guard case .current(_, let replacementRevision) = lifecycle.status else {
            return XCTFail("Expected replacement to become current, got \(lifecycle.status)")
        }
        XCTAssertEqual(replacementRevision, 1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<StoredTask>()).map(\.domainModel), [cloudTask])
        XCTAssertEqual(reloadCount, 1)

        includeIncrementalChange = true
        await lifecycle.synchronize(accountUserID: accountID)

        guard case .current(_, let incrementalRevision) = lifecycle.status else {
            return XCTFail("Expected incremental sync to stay current, got \(lifecycle.status)")
        }
        XCTAssertEqual(incrementalRevision, 2)
        XCTAssertEqual(try context.fetch(FetchDescriptor<StoredHabit>()).map(\.domainModel), [cloudHabit])
        XCTAssertEqual(reloadCount, 2)
        XCTAssertEqual(remote.inventoryReadCount, 2)
    }

    private func readyReport(backupDigest: String = "backup-a") -> PersonalSyncReconciliationReport {
        PersonalSyncReconciliationReport(
            format: PersonalSyncReconciliationReport.format,
            version: PersonalSyncReconciliationReport.currentVersion,
            preparationID: UUID(uuidString: "00000000-0000-0000-0000-000000000100")!,
            preparedAt: Date(timeIntervalSince1970: 1_800_000_000),
            profileFingerprint: "profile",
            backupFilename: "Pre-Upload Backup.json",
            backupByteCount: 128,
            backupDigest: backupDigest,
            entities: [],
            transitionPlanCount: 0,
            transitionPlanIdentifierDigest: "transitions",
            transitionPlanContentDigest: "transition-content",
            journal: PersonalSyncJournalReconciliation(
                mutationCount: 0,
                pendingCount: 0,
                retryScheduledCount: 0,
                blockedCount: 0,
                invalidEntryCount: 0,
                identifierDigest: "journal-ids",
                mutationDigest: "journal"
            ),
            issues: []
        )
    }

    private func serverInventory(
        recordCount: Int,
        fingerprint: String,
        revision: Int64
    ) -> PersonalSyncServerInventory {
        PersonalSyncServerInventory(
            schemaVersion: 1,
            recordCount: recordCount,
            tombstoneCount: 0,
            highWaterRevision: revision,
            fingerprint: fingerprint,
            entities: [:]
        )
    }

    private func serverChange<Value: Encodable>(
        revision: Int64,
        entity: SyncEntity,
        recordID: String,
        value: Value,
        changedAt: Date = Date(timeIntervalSince1970: 1_800_022_000)
    ) -> PersonalSyncServerChange {
        PersonalSyncServerChange(
            revision: revision,
            entity: entity,
            recordID: recordID,
            operation: .upsert,
            serverVersion: 1,
            contentHash: "hash-\(revision)",
            payload: try! JSONDecoder().decode(
                PersonalSyncJSONValue.self,
                from: JSONEncoder().encode(value)
            ),
            deletedAt: nil,
            changedAt: changedAt
        )
    }
}

@MainActor
private final class FakePersonalSyncRemoteService: PersonalSyncRemoteService {
    var inventoryReadCount = 0
    var appliedBatchCount = 0
    var readCount = 0
    var batchHandler: ((PersonalSyncBatch) throws -> PersonalSyncBatchResult)?
    var inventory = PersonalSyncServerInventory(
        schemaVersion: 1,
        recordCount: 0,
        tombstoneCount: 0,
        highWaterRevision: 0,
        fingerprint: "empty",
        entities: [:]
    )
    var inventoryHandler: (() throws -> PersonalSyncServerInventory)?
    var changePageHandler: ((Int64, Int) throws -> PersonalSyncChangePage)?
    var changePage = PersonalSyncChangePage(
        schemaVersion: 1,
        changes: [],
        nextRevision: 0,
        highWaterRevision: 0,
        hasMore: false
    )

    func fetchPersonalSyncInventory() async throws -> PersonalSyncServerInventory {
        inventoryReadCount += 1
        return try inventoryHandler?() ?? inventory
    }

    func applyPersonalSyncBatch(_ batch: PersonalSyncBatch) async throws -> PersonalSyncBatchResult {
        appliedBatchCount += 1
        guard let batchHandler else { throw FakePersonalSyncError.expected }
        return try batchHandler(batch)
    }

    func readPersonalSyncChanges(afterRevision: Int64, limit: Int) async throws -> PersonalSyncChangePage {
        readCount += 1
        return try changePageHandler?(afterRevision, limit) ?? changePage
    }
}

@MainActor
private final class FakePersonalSyncInboundApplier: PersonalSyncInboundChangeApplier {
    var receivedChanges: [PersonalSyncServerChange] = []
    var error: Error?

    func apply(
        _ changes: [PersonalSyncServerChange],
        profileID: LocalProfileID,
        accountUserID: UUID
    ) throws {
        if let error { throw error }
        receivedChanges.append(contentsOf: changes)
    }
}

@MainActor
private final class ProofPersonalSyncServer: PersonalSyncRemoteService {
    private struct Record {
        let entity: SyncEntity
        let recordID: String
        let operation: LocalMutation.Operation
        let version: Int64
        let payload: PersonalSyncJSONValue?
        let deletedAt: Date?
        let contentHash: String
    }

    var failAfterApplyingNextBatch = false
    private(set) var deliveredMutationIDs: [UUID] = []
    private var records: [String: Record] = [:]
    private var changes: [PersonalSyncServerChange] = []
    private var receipts: [UUID: PersonalSyncMutationAcknowledgement] = [:]
    private var highWaterRevision: Int64 = 0

    var uniqueAppliedMutationCount: Int { receipts.count }

    func fetchPersonalSyncInventory() async throws -> PersonalSyncServerInventory {
        let active = records.values.filter { $0.operation == .upsert }
        let tombstones = records.values.filter { $0.operation == .delete }
        let grouped = Dictionary(grouping: records.values, by: { $0.entity.rawValue })
        return PersonalSyncServerInventory(
            schemaVersion: 1,
            recordCount: active.count,
            tombstoneCount: tombstones.count,
            highWaterRevision: highWaterRevision,
            fingerprint: highWaterRevision == 0 ? "empty" : "proof-\(highWaterRevision)",
            entities: grouped.mapValues { values in
                PersonalSyncServerEntityInventory(
                    recordCount: values.filter { $0.operation == .upsert }.count,
                    tombstoneCount: values.filter { $0.operation == .delete }.count
                )
            }
        )
    }

    func applyPersonalSyncBatch(_ batch: PersonalSyncBatch) async throws -> PersonalSyncBatchResult {
        var acknowledgements: [PersonalSyncMutationAcknowledgement] = []
        for (index, mutation) in batch.mutations.enumerated() {
            deliveredMutationIDs.append(mutation.clientMutationID)
            if let receipt = receipts[mutation.clientMutationID] {
                acknowledgements.append(PersonalSyncMutationAcknowledgement(
                    clientMutationID: receipt.clientMutationID,
                    entity: receipt.entity,
                    recordID: receipt.recordID,
                    status: receipt.status,
                    failureCode: receipt.failureCode,
                    deduplicated: true,
                    serverVersion: receipt.serverVersion,
                    currentServerVersion: receipt.currentServerVersion,
                    serverRevision: receipt.serverRevision,
                    contentHash: receipt.contentHash,
                    ordinal: index + 1
                ))
                continue
            }

            let key = recordKey(entity: mutation.entity, recordID: mutation.recordID)
            let current = records[key]
            let baseMatches: Bool
            if let current {
                baseMatches = mutation.baseServerVersion == current.version
            } else {
                baseMatches = mutation.baseServerVersion == nil || mutation.baseServerVersion == 0
            }
            guard baseMatches else {
                acknowledgements.append(PersonalSyncMutationAcknowledgement(
                    clientMutationID: mutation.clientMutationID,
                    entity: mutation.entity,
                    recordID: mutation.recordID,
                    status: .conflict,
                    failureCode: "version_conflict",
                    deduplicated: nil,
                    serverVersion: nil,
                    currentServerVersion: current?.version,
                    serverRevision: current.flatMap { record in
                        changes.last(where: {
                            $0.entity == record.entity && $0.recordID == record.recordID
                        })?.revision
                    },
                    contentHash: current?.contentHash,
                    ordinal: index + 1
                ))
                continue
            }

            highWaterRevision += 1
            let revision = highWaterRevision
            let version = (current?.version ?? 0) + 1
            let changedAt = Date(timeIntervalSince1970: 1_811_000_000 + Double(revision))
            let deletedAt = mutation.operation == .delete ? changedAt : nil
            let contentHash = "proof-content-\(revision)"
            let record = Record(
                entity: mutation.entity,
                recordID: mutation.recordID,
                operation: mutation.operation,
                version: version,
                payload: mutation.payload,
                deletedAt: deletedAt,
                contentHash: contentHash
            )
            records[key] = record
            changes.append(PersonalSyncServerChange(
                revision: revision,
                entity: mutation.entity,
                recordID: mutation.recordID,
                operation: mutation.operation,
                serverVersion: version,
                contentHash: contentHash,
                payload: mutation.payload,
                deletedAt: deletedAt,
                changedAt: changedAt
            ))
            let acknowledgement = PersonalSyncMutationAcknowledgement(
                clientMutationID: mutation.clientMutationID,
                entity: mutation.entity,
                recordID: mutation.recordID,
                status: .applied,
                failureCode: nil,
                deduplicated: false,
                serverVersion: version,
                currentServerVersion: nil,
                serverRevision: revision,
                contentHash: contentHash,
                ordinal: index + 1
            )
            receipts[mutation.clientMutationID] = acknowledgement
            acknowledgements.append(acknowledgement)
        }
        let result = PersonalSyncBatchResult(
            batchID: batch.batchID,
            preparationID: batch.preparationID,
            schemaVersion: batch.schemaVersion,
            acknowledgements: acknowledgements,
            highWaterRevision: highWaterRevision
        )
        if failAfterApplyingNextBatch {
            failAfterApplyingNextBatch = false
            throw ProofPersonalSyncServerError.lostResponse
        }
        return result
    }

    func readPersonalSyncChanges(afterRevision: Int64, limit: Int) async throws -> PersonalSyncChangePage {
        let pageChanges = Array(changes.filter { $0.revision > afterRevision }.prefix(max(0, limit)))
        let nextRevision = pageChanges.last?.revision ?? afterRevision
        return PersonalSyncChangePage(
            schemaVersion: 1,
            changes: pageChanges,
            nextRevision: nextRevision,
            highWaterRevision: highWaterRevision,
            hasMore: nextRevision < highWaterRevision
        )
    }

    private func recordKey(entity: SyncEntity, recordID: String) -> String {
        "\(entity.rawValue)\u{1f}\(recordID)"
    }
}

private enum FakePersonalSyncError: Error, Equatable {
    case expected
}

private enum ProofPersonalSyncServerError: Error, Equatable {
    case lostResponse
}
