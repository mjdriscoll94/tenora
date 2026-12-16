import Foundation
import SwiftData
import SwiftUI

extension Notification.Name {
    static let tenoraPersonalDataDidChange = Notification.Name(
        "com.tenora.app.personal-data-did-change"
    )
}

/// One container and repository shared by the application and its App Intents.
@MainActor
final class AppRuntime {
    static let shared = AppRuntime()
    let container: ModelContainer
    let persistenceIssue: PersistenceIssue?
    let tasks: TaskStore
    let calendar: CalendarStore
    let transitions: TransitionStore
    let habits: HabitStore
    let saved: SavedStore
    let appSettings: AppSettingsStore
    let profileID: LocalProfileID
    let settings: SettingsRepository
    let outbox: MutationOutbox?
    let personalSyncInventoryReport: PersonalSyncInventoryReport?

    private init() {
        let uiTesting: Bool
        #if DEBUG
        uiTesting = ProcessInfo.processInfo.arguments.contains("-ui-testing")
        #else
        uiTesting = false
        #endif

        let profileRepository = UserDefaultsProfileRepository()
        profileID = profileRepository.activeProfileID
        settings = UserDefaultsSettingsRepository(profileID: profileID)
        let savedBase: URL?
        #if DEBUG
        let testNamespace = ProcessInfo.processInfo.environment["SAVED_TEST_NAMESPACE"] ?? UUID().uuidString
        savedBase = uiTesting ? FileManager.default.temporaryDirectory.appendingPathComponent("SavedUITests-" + String(testNamespace.filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(80))) : nil
        #else
        savedBase = nil
        #endif
        saved = SavedStore(repository: SavedCaptureRepository(profileID: profileID, baseURL: savedBase))
        if !uiTesting, saved.ready {
            UserDefaults(suiteName: SavedPaths.group)?.set(profileID.rawValue, forKey: SavedPaths.activeProfileKey)
        }
        appSettings = AppSettingsStore(repository: settings)
        ReminderService.shared.configure(settings: settings)

        let resolvedContainer: ModelContainer
        let resolvedIssue: PersistenceIssue?
        do {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-reset-working-schedule") {
                UserDefaults.standard.removeObject(forKey: AttentionPreferences.scheduleKey)
            }
            if uiTesting {
                if ProcessInfo.processInfo.arguments.contains("-ui-testing-persistent-store") {
                    let rawNamespace = ProcessInfo.processInfo.environment["TENORA_PERSISTENCE_TEST_NAMESPACE"] ?? UUID().uuidString
                    let namespace = String(rawNamespace.filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(80))
                    let directory = FileManager.default.temporaryDirectory
                        .appendingPathComponent("TenoraPersistenceUITests", isDirectory: true)
                        .appendingPathComponent(namespace.isEmpty ? UUID().uuidString : namespace, isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    resolvedContainer = try TenoraModelContainerFactory.make(at: directory.appendingPathComponent("Tenora.store"))
                } else {
                    resolvedContainer = try TenoraModelContainerFactory.makeInMemory()
                }
            } else {
                resolvedContainer = try TenoraModelContainerFactory.makePersistent(profileID: profileID)
            }
            #else
            resolvedContainer = try TenoraModelContainerFactory.makePersistent(profileID: profileID)
            #endif
            resolvedIssue = nil
        } catch {
            resolvedIssue = PersistenceIssue(
                title: "Tenora couldn't open your saved data",
                message: "Nothing was deleted. Tenora opened a temporary recovery store so the original data remains untouched.",
                technicalDetails: String(describing: error)
            )
            do {
                resolvedContainer = try TenoraModelContainerFactory.makeInMemory()
            } catch {
                fatalError("Unable to initialize Tenora's recovery store: \(error)")
            }
        }

        container = resolvedContainer
        persistenceIssue = resolvedIssue
        let transactionalOutbox = SwiftDataMutationOutbox(modelContext: container.mainContext)
        if let legacyOutbox = try? FileMutationOutbox() {
            _ = try? legacyOutbox.migratePending(profileID: profileID, to: transactionalOutbox)
        }
        outbox = transactionalOutbox
        personalSyncInventoryReport = try? PersonalSyncMetadataStore(modelContext: container.mainContext)
            .backfill(profileID: profileID)
        tasks = TaskStore(
            repository: SwiftDataTaskRepository(
                modelContext: container.mainContext,
                profileID: profileID,
                outbox: outbox
            ),
            settings: settings
        )
        let habitRepository = SwiftDataHabitRepository(
            modelContext: container.mainContext,
            profileID: profileID,
            outbox: outbox
        )
        habits = HabitStore(
            habitRepository: habitRepository,
            completionRepository: habitRepository,
            progressRepository: habitRepository,
            retainedRepository: habitRepository
        )
        let calendarRepository = EventKitCalendarRepository()
        calendar = CalendarStore(repository: calendarRepository, settings: settings)
        transitions = TransitionStore(repository: UserDefaultsTransitionRepository(settings: settings, outbox: outbox))

        do {
            #if DEBUG
            if uiTesting {
                if ProcessInfo.processInfo.arguments.contains("-continuity-fixture") {
                    var allDaySchedule = WorkingSchedule()
                    for index in allDaySchedule.days.indices {
                        allDaySchedule.days[index].startMinute = 0
                        allDaySchedule.days[index].endMinute = 0
                    }
                    if let data = try? JSONEncoder().encode(allDaySchedule),
                       let json = String(data: data, encoding: .utf8) {
                        UserDefaults.standard.set(json, forKey: AttentionPreferences.scheduleKey)
                    }
                    let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))
                    let task = TenoraTask(
                        title: "Finish lesson notes",
                        nextStep: "Write the opening paragraph",
                        heldAt: Date(),
                        holdReason: "Lunch",
                        keepInFrontUntil: tomorrow
                    )
                    container.mainContext.insert(StoredTask(task: task))
                    try container.mainContext.save()
                }
                if ProcessInfo.processInfo.arguments.contains("-swipe-fixture") {
                    container.mainContext.insert(StoredTask(task: TenoraTask(title: "Swipe action task")))
                    try container.mainContext.save()
                }
                if ProcessInfo.processInfo.arguments.contains("-completed-task-fixture") {
                    var task = TenoraTask(title: "Finished setup")
                    task.complete(at: Date())
                    container.mainContext.insert(StoredTask(task: task))
                    try container.mainContext.save()
                }
                return
            }
            #endif
            calendarRepository.onChange = { [weak calendar] in Task { await calendar?.refresh() } }
            tasks.didChange = { [weak self] tasks in
                self?.publishWidget()
                await ReminderService.shared.synchronizeJustStart(tasks: tasks)
                await ReminderService.shared.synchronize(tasks: tasks.filter { $0.id != self?.tasks.focusedTaskID })
                if TenoraFeatures.agentBridgeEnabled {
                    AgentBridgeSyncService.shared.enqueue(tasks: tasks, events: self?.calendar.events ?? [], focusedTaskID: self?.tasks.focusedTaskID)
                }
                NotificationCenter.default.post(name: .tenoraPersonalDataDidChange, object: nil)
            }
            transitions.didChange = { plans in await ReminderService.shared.synchronizeTransitions(plans: plans) }
            habits.didChange = { [weak self] in
                guard let self else { return }
                self.publishWidget()
                await ReminderService.shared.synchronizeHabits(habits: self.habits.activeHabits, completions: self.habits.completions)
                NotificationCenter.default.post(name: .tenoraPersonalDataDidChange, object: nil)
            }
            calendar.didChange = { [weak self] in
                guard let self else { return }
                Task {
                    await self.tasks.resolveReturnTriggers(events: self.calendar.events, availability: self.calendar.availability)
                    await self.transitions.synchronize(events: self.calendar.events)
                    self.publishWidget()
                    if TenoraFeatures.agentBridgeEnabled {
                        AgentBridgeSyncService.shared.enqueue(tasks: self.tasks.tasks, events: self.calendar.events, focusedTaskID: self.tasks.focusedTaskID)
                    }
                }
            }
            ReminderService.shared.handleAction = { [weak tasks] id, action in
                await tasks?.notificationAction(id: id, action: action) ?? false
            }
            ReminderService.shared.handleHabitAction = { [weak habits] id in
                await habits?.completeFromWidget(id: id) ?? false
            }
        } catch {
            assertionFailure("Unable to prepare Tenora's UI-test fixture: \(error)")
        }
    }

    func publishWidget() {
        WidgetPublisher.publish(tasks: tasks.tasks, events: calendar.events,
            calendarKnown: calendar.availability != nil, focusedTaskID: tasks.focusedTaskID,
            profileID: profileID, settings: settings)
        WidgetPublisher.publishHabits(habits.widgetSnapshot, profileID: profileID)
    }
}

struct PersistenceIssue: Equatable, Sendable {
    let title: String
    let message: String
    let technicalDetails: String
}

enum PersonalSyncLifecycleStatus: Equatable, Sendable {
    case unavailable
    case signedOut
    case setupRequired
    case deviceOnly
    case ready(pendingCount: Int)
    case syncing
    case replacingCloudCopy
    case current(lastCompletedAt: Date, cursorRevision: Int64?)
    case retryScheduled(pendingCount: Int, nextAttemptAt: Date?)
    case needsAttention(blockedCount: Int)
    case cloudReplacementRequired(recordCount: Int?)
    case cloudReplacementStopped(recordCount: Int?)
}

/// Owns the only app-lifecycle connection to personal sync. Production execution still
/// requires sign-in, a verified safety backup, and a completed automatic setup decision.
@MainActor
final class PersonalSyncLifecycleStore: ObservableObject {
    @Published private(set) var status: PersonalSyncLifecycleStatus = .unavailable
    @Published private(set) var isWorking = false
    @Published private(set) var validationRun: PersonalSyncValidationRun?

    private let remote: any PersonalSyncRemoteService
    private let modelContext: ModelContext
    private let outbox: (any MutationOutbox)?
    private let profileID: LocalProfileID
    private let developmentEnabled: Bool
    private let syncEnabled: Bool
    private let executionPolicy: PersonalSyncExecutionPolicy
    private let defaults: UserDefaults
    private let safetyArtifactDirectory: URL?
    private let didApplyRemoteChanges: (() async -> Void)?

    init(
        remote: any PersonalSyncRemoteService,
        modelContext: ModelContext,
        outbox: (any MutationOutbox)?,
        profileID: LocalProfileID,
        developmentEnabled: Bool = TenoraFeatures.personalSyncDevelopmentEnabled,
        productionEnabled: Bool = TenoraFeatures.personalSyncExecutionAvailable,
        executionPolicy: PersonalSyncExecutionPolicy = .production,
        defaults: UserDefaults = .standard,
        safetyArtifactDirectory: URL? = nil,
        didApplyRemoteChanges: (() async -> Void)? = nil
    ) {
        self.remote = remote
        self.modelContext = modelContext
        self.outbox = outbox
        self.profileID = profileID
        self.developmentEnabled = developmentEnabled
        self.syncEnabled = developmentEnabled || productionEnabled
        self.executionPolicy = developmentEnabled ? .readWrite : executionPolicy
        self.defaults = defaults
        self.safetyArtifactDirectory = safetyArtifactDirectory
        self.didApplyRemoteChanges = didApplyRemoteChanges
        self.validationRun = developmentEnabled
            ? try? UserDefaultsPersonalSyncValidationRepository(
                profileID: profileID,
                defaults: defaults
            ).load()
            : nil
    }

    func inspect(accountUserID: UUID?) {
        defer { recordValidationObservationIfPossible() }
        guard syncEnabled, let outbox else {
            status = .unavailable
            return
        }
        guard let accountUserID else {
            status = .signedOut
            return
        }
        let selectionRepository = UserDefaultsPersonalSyncBootstrapRepository(
            profileID: profileID,
            defaults: defaults
        )
        guard let selection = selectionRepository.selection(),
              selection.profileID == profileID else {
            status = .setupRequired
            return
        }
        if selection.choice == .deviceOnly {
            status = .deviceOnly
            return
        }
        guard selection.accountUserID == accountUserID else {
            status = .setupRequired
            return
        }
        do {
            let mutations = try personalMutations(in: outbox)
            switch selection.choice {
            case .deviceOnly:
                preconditionFailure("Device-only selections return before account validation")
            case .uploadThisDevice:
                let session = try bootstrapSessionRepository.load(accountUserID: accountUserID)
                if session?.phase == .blocked {
                    status = .needsAttention(blockedCount: max(1, session?.blockedMutationCount ?? 0))
                } else {
                    let cursor = try cursorRepository.load(accountUserID: accountUserID)
                    updateStatus(
                        mutations: mutations,
                        completedAt: session?.phase == .complete
                            ? cursor?.updatedAt ?? session?.updatedAt
                            : nil,
                        cursorRevision: cursor?.revision
                    )
                }
            case .useExistingCloud:
                let replacement = try cloudReplacementSessionRepository.load(
                    accountUserID: accountUserID
                )
                if let replacement,
                   replacement.phase == .complete,
                   replacement.isBound(to: selection) {
                    let cursor = try cursorRepository.load(accountUserID: accountUserID)
                    updateStatus(
                        mutations: mutations,
                        completedAt: cursor?.updatedAt ?? replacement.updatedAt,
                        cursorRevision: cursor?.revision
                    )
                } else {
                    status = .cloudReplacementRequired(
                        recordCount: replacement?.serverInventory.recordCount
                    )
                }
            }
        } catch {
            status = .needsAttention(blockedCount: 0)
        }
    }

    func startValidation(as role: PersonalSyncValidationDeviceRole) {
        guard developmentEnabled else { return }
        let run = PersonalSyncValidationRun.start(
            role: role,
            cursorRevision: currentCursorRevision,
            at: Date()
        )
        do {
            try validationRepository.replace(with: run)
            validationRun = run
        } catch {
            validationRun = nil
        }
    }

    func confirmValidationInterruptionRecovery() {
        guard developmentEnabled,
              let run = validationRun,
              run.laterChangeObservedAt != nil else { return }
        saveValidationRun(run.confirmingInterruptionRecovery(at: Date()))
    }

    func confirmValidationConvergence() {
        guard developmentEnabled,
              let run = validationRun,
              run.laterChangeObservedAt != nil else { return }
        saveValidationRun(run.confirmingConvergence(at: Date()))
    }

    func resetValidation() {
        guard developmentEnabled else { return }
        validationRepository.clear()
        validationRun = nil
    }

    func synchronize(accountUserID: UUID?) async {
        guard !isWorking else { return }
        inspect(accountUserID: accountUserID)
        guard syncEnabled,
              let outbox,
              let accountUserID,
              let selection = selectionRepository.selection(),
              selection.profileID == profileID,
              selection.accountUserID == accountUserID else { return }
        guard selection.choice != .deviceOnly else { return }

        let cloudReplacement: PersonalSyncCloudReplacementSession?
        if selection.choice == .useExistingCloud {
            guard let replacement = try? cloudReplacementSessionRepository.load(
                accountUserID: accountUserID
            ),
                  replacement.phase == .complete,
                  replacement.isBound(to: selection) else { return }
            cloudReplacement = replacement
        } else {
            cloudReplacement = nil
        }

        isWorking = true
        status = .syncing
        defer { isWorking = false }
        do {
            guard let report = try PersonalSyncPreparationService.latestReport(
                profileID: profileID,
                directory: safetyArtifactDirectory
            ),
                  report.isReady else {
                status = .setupRequired
                return
            }
            try PersonalSyncPreparationService.verifySafetyBackup(
                report,
                profileID: profileID,
                directory: safetyArtifactDirectory
            )
            var inventory: PersonalSyncServerInventory?
            let usesUploadSession = selection.choice == .uploadThisDevice
            if usesUploadSession {
                let session = try bootstrapSessionRepository.load(accountUserID: accountUserID)
                if let session {
                    guard session.isBound(to: selection) else {
                        status = .setupRequired
                        return
                    }
                } else {
                    let freshInventory = try await remote.fetchPersonalSyncInventory()
                    guard PersonalSyncBootstrapPlanner.isCurrent(
                        selection,
                        profileID: profileID,
                        accountUserID: accountUserID,
                        localReport: report,
                        serverInventory: freshInventory
                    ) else {
                        status = .setupRequired
                        return
                    }
                    inventory = freshInventory
                    _ = try PersonalSyncBootstrapSessionService(
                        stager: PersonalSyncFirstCopyStager(modelContext: modelContext),
                        repository: bootstrapSessionRepository
                    ).beginUpload(
                        selection: selection,
                        report: report,
                        serverInventory: freshInventory,
                        profileID: profileID,
                        accountUserID: accountUserID
                    )
                }
            }

            let coordinator = PersonalSyncReconciliationCoordinator(
                remote: remote,
                outbox: outbox,
                localState: PersonalSyncLocalStateStore(modelContext: modelContext),
                cursorRepository: cursorRepository,
                inboundApplier: SwiftDataPersonalSyncInboundChangeApplier(modelContext: modelContext),
                profileID: profileID,
                accountUserID: accountUserID,
                selection: selection,
                currentLocalReport: report,
                currentServerInventory: inventory,
                bootstrapSessionRepository: usesUploadSession ? bootstrapSessionRepository : nil,
                cloudReplacementSession: cloudReplacement,
                policy: executionPolicy
            )

            var downloadedCount = 0
            for _ in 0..<10 {
                let result = try await coordinator.reconcile()
                downloadedCount += result.downloadedCount
                if result.uploadedCount == 0,
                   result.downloadedCount == 0,
                   result.blockedBeforeUploadCount == 0 {
                    break
                }
            }
            if downloadedCount > 0 {
                await didApplyRemoteChanges?()
            }
            inspect(accountUserID: accountUserID)
        } catch {
            inspect(accountUserID: accountUserID)
            if case .ready = status {
                status = .needsAttention(blockedCount: 0)
            }
        }
    }

    /// Runs only after the separate destructive confirmation in Data & Privacy.
    /// Foreground synchronization never calls this method automatically.
    func replaceWithSelectedCloudCopy(accountUserID: UUID?) async {
        guard !isWorking,
              syncEnabled,
              executionPolicy.allowRead,
              let accountUserID,
              let selection = selectionRepository.selection(),
              selection.profileID == profileID,
              selection.accountUserID == accountUserID,
              selection.choice == .useExistingCloud else { return }

        isWorking = true
        status = .replacingCloudCopy
        defer { isWorking = false }
        var selectedRecordCount: Int?
        do {
            guard let report = try PersonalSyncPreparationService.latestReport(
                profileID: profileID,
                directory: safetyArtifactDirectory
            ),
                  report.isReady else {
                status = .setupRequired
                return
            }
            let existingSession = try cloudReplacementSessionRepository.load(
                accountUserID: accountUserID
            )
            let inventory: PersonalSyncServerInventory
            if let existingSession, existingSession.isBound(to: selection) {
                inventory = existingSession.serverInventory
            } else {
                inventory = try await remote.fetchPersonalSyncInventory()
            }
            selectedRecordCount = inventory.recordCount
            guard PersonalSyncBootstrapPlanner.isCurrent(
                selection,
                profileID: profileID,
                accountUserID: accountUserID,
                localReport: report,
                serverInventory: inventory
            ) else {
                status = .setupRequired
                return
            }
            let service = PersonalSyncCloudReplacementService(
                remote: remote,
                modelContext: modelContext,
                applier: PersonalSyncCloudReplacementApplier(modelContext: modelContext),
                cursorRepository: cursorRepository,
                sessionRepository: cloudReplacementSessionRepository,
                profileID: profileID,
                accountUserID: accountUserID,
                selection: selection,
                report: report,
                selectedInventory: inventory,
                safetyArtifactDirectory: safetyArtifactDirectory,
                policy: PersonalSyncExecutionPolicy(
                    allowRead: executionPolicy.allowRead,
                    allowWrite: false
                )
            )
            try service.confirmReplacement()
            _ = try await service.replace()
            await didApplyRemoteChanges?()
            inspect(accountUserID: accountUserID)
        } catch {
            status = .cloudReplacementStopped(recordCount: selectedRecordCount)
        }
    }

    private var selectionRepository: UserDefaultsPersonalSyncBootstrapRepository {
        UserDefaultsPersonalSyncBootstrapRepository(profileID: profileID, defaults: defaults)
    }

    private var bootstrapSessionRepository: UserDefaultsPersonalSyncBootstrapSessionRepository {
        UserDefaultsPersonalSyncBootstrapSessionRepository(profileID: profileID, defaults: defaults)
    }

    private var cursorRepository: UserDefaultsPersonalSyncCursorRepository {
        UserDefaultsPersonalSyncCursorRepository(profileID: profileID, defaults: defaults)
    }

    private var cloudReplacementSessionRepository:
        UserDefaultsPersonalSyncCloudReplacementSessionRepository {
        UserDefaultsPersonalSyncCloudReplacementSessionRepository(
            profileID: profileID,
            defaults: defaults
        )
    }

    private var validationRepository: UserDefaultsPersonalSyncValidationRepository {
        UserDefaultsPersonalSyncValidationRepository(profileID: profileID, defaults: defaults)
    }

    private var currentCursorRevision: Int64? {
        guard case .current(_, let revision) = status else { return nil }
        return revision
    }

    private func recordValidationObservationIfPossible() {
        guard developmentEnabled else {
            validationRun = nil
            return
        }
        do {
            guard let stored = try validationRepository.load() else {
                validationRun = nil
                return
            }
            guard let revision = currentCursorRevision else {
                validationRun = stored
                return
            }
            let observed = stored.observing(cursorRevision: revision, at: Date())
            if observed != stored {
                try validationRepository.save(observed)
            }
            validationRun = observed
        } catch {
            validationRun = nil
        }
    }

    private func saveValidationRun(_ run: PersonalSyncValidationRun) {
        do {
            try validationRepository.save(run)
            validationRun = run
        } catch {
            validationRun = nil
        }
    }

    private func updateStatus(
        mutations: [LocalMutation],
        completedAt: Date?,
        cursorRevision: Int64?
    ) {
        let blocked = mutations.filter { $0.state == .blocked }.count
        if blocked > 0 {
            status = .needsAttention(blockedCount: blocked)
            return
        }
        let retrying = mutations.filter { $0.state == .retryScheduled }
        if !retrying.isEmpty {
            status = .retryScheduled(
                pendingCount: retrying.count,
                nextAttemptAt: retrying.compactMap(\.nextAttemptAt).min()
            )
        } else if let completedAt, mutations.isEmpty {
            status = .current(
                lastCompletedAt: completedAt,
                cursorRevision: cursorRevision
            )
        } else {
            status = .ready(pendingCount: mutations.count)
        }
    }

    private func personalMutations(in outbox: any MutationOutbox) throws -> [LocalMutation] {
        try outbox.pending(profileID: profileID).filter { SyncEntity(rawValue: $0.entity.rawValue) != nil }
    }
}
