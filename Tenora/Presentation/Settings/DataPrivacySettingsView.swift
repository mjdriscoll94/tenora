import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct DataPrivacySettingsView: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var transitionStore: TransitionStore
    @EnvironmentObject private var habitStore: HabitStore
    @EnvironmentObject private var saved: SavedStore
    @EnvironmentObject private var settings: AppSettingsStore
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var personalSyncLifecycle: PersonalSyncLifecycleStore
    @Environment(\.modelContext) private var modelContext
    @State private var showingExporter = false
    @State private var exportDocument = TenoraExportDocument(data: Data())
    @State private var showingSyncValidationExporter = false
    @State private var showingSyncValidationImporter = false
    @State private var syncValidationDocument = TenoraExportDocument(data: Data())
    @State private var syncValidationFilename = "Tenora Sync Validation"
    @State private var syncValidationPairSummary: PersonalSyncValidationPairSummary?
    @State private var showingImporter = false
    @State private var pendingRestore: TenoraBackupPayload?
    @State private var showingRestoreConfirmation = false
    @State private var showingCloudReplacementConfirmation = false
    @State private var showingDeleteConfirmation = false
    @State private var deleting = false
    @State private var configuringPersonalSync = false
    @State private var pendingAutomaticCloudReplacement = false
    @State private var syncSafetyReport: PersonalSyncReconciliationReport?
    @State private var syncBootstrapSelection: PersonalSyncBootstrapSelection?
    @State private var serverInventory: PersonalSyncServerInventory?
    @State private var statusMessage: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("Tasks", value: "\(store.tasks.count)")
                LabeledContent("Habits", value: "\(habitStore.habits.count)")
                LabeledContent("Habit completions", value: "\(habitStore.completions.count)")
                LabeledContent("Saved captures", value: "\(saved.captures.count)")
                LabeledContent("Location", value: syncLocationLabel)
            } header: {
                Text("Storage")
            } footer: {
                Text("Personal sync includes tasks, habits, and check-in history after you turn it on. Saved captures, working hours, attention preferences, and calendar events stay on each device.")
            }

            Section {
                Button("Export Tenora backup") { prepareExport() }
                Button("Restore Tenora backup") { showingImporter = true }
            } header: {
                Text("Backup & Restore")
            } footer: {
                Text("Backups include tasks, habits, check-ins, Saved captures and media, transition plans, saved settings, and preserved game progress. Restoring validates the file and saves a local recovery copy first. Calendar events and sign-in tokens are never included.")
            }

            if TenoraFeatures.personalSyncExecutionAvailable {
                personalSyncStatusSection
            }

            if TenoraFeatures.personalSyncDevelopmentEnabled {
                personalSyncValidationSection
            }

            Section {
                Button("Delete all Tenora data", role: .destructive) { showingDeleteConfirmation = true }
                    .disabled(deleting)
            } header: {
                Text("Delete")
            } footer: {
                Text("This removes tasks, habits, check-in history, transition plans, reminder reservations, and Tenora preferences from this device. It does not change calendar or notification permissions in iOS Settings.")
            }

            if let statusMessage {
                Section { Text(statusMessage).foregroundStyle(.secondary) }
            }
        }
        .tenoraAdaptiveScrollContent(maxWidth: 720)
        .scrollContentBackground(.hidden)
        .background(TenoraScreenBackground())
        .tint(.tenoraForest)
        .navigationTitle("Data & Privacy")
        .onAppear {
            loadLatestSyncSafetyReport()
            loadSyncBootstrapSelection()
            personalSyncLifecycle.inspect(accountUserID: account.authenticatedAdult?.userID)
        }
        .onChange(of: personalSyncLifecycle.validationRun) { _, _ in
            syncValidationPairSummary = nil
        }
        .fileExporter(
            isPresented: $showingExporter,
            document: exportDocument,
            contentType: .json,
            defaultFilename: "Tenora Export"
        ) { result in
            if case .failure = result { statusMessage = "The export was not saved." }
        }
        .fileExporter(
            isPresented: $showingSyncValidationExporter,
            document: syncValidationDocument,
            contentType: .json,
            defaultFilename: syncValidationFilename
        ) { result in
            if case .failure = result {
                statusMessage = "The sync validation report was not saved."
            }
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.json]) { result in
            handleImport(result)
        }
        .fileImporter(
            isPresented: $showingSyncValidationImporter,
            allowedContentTypes: [.json]
        ) { result in
            handleSyncValidationImport(result)
        }
        .confirmationDialog(
            "Replace current Tenora data with this backup?",
            isPresented: $showingRestoreConfirmation,
            titleVisibility: .visible
        ) {
            Button("Restore backup", role: .destructive) { restorePendingBackup() }
            Button("Cancel", role: .cancel) { pendingRestore = nil }
        } message: {
            Text("Tenora will first preserve a recovery copy of the current data. Calendar events and account tokens are not changed.")
        }
        .confirmationDialog(
            "Delete all Tenora data?",
            isPresented: $showingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete all data", role: .destructive) { deleteAllData() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This cannot be undone. Export first if you want a copy.")
        }
        .confirmationDialog(
            cloudReplacementDialogTitle,
            isPresented: $showingCloudReplacementConfirmation,
            titleVisibility: .visible
        ) {
            Button("Use Cloud Data", role: .destructive) {
                confirmCloudReplacement()
            }
            Button(pendingAutomaticCloudReplacement ? "Keep Sync Off" : "Cancel", role: .cancel) {
                pendingAutomaticCloudReplacement = false
            }
        } message: {
            Text(cloudReplacementConfirmationMessage)
        }
    }

    private func prepareExport() {
        do {
            saved.importIncoming()
            guard saved.flushDraft() else { throw SavedError.unavailable }
            let data = try TenoraDataArchive.make(context: modelContext, transitionPlans: transitionStore.plans, savedArchive: saved.repository.archive())
            exportDocument = TenoraExportDocument(data: data)
            showingExporter = true
        } catch {
            statusMessage = "Tenora couldn't prepare the export."
        }
    }

    private func loadLatestSyncSafetyReport() {
        do {
            syncSafetyReport = try PersonalSyncPreparationService.latestReport(
                profileID: AppRuntime.shared.profileID
            )
        } catch {
            syncSafetyReport = nil
            statusMessage = (error as? LocalizedError)?.errorDescription
                ?? "Tenora couldn't read the previous sync safety report."
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            pendingRestore = try TenoraDataArchive.decode(Data(contentsOf: url))
            showingRestoreConfirmation = true
            statusMessage = nil
        } catch {
            statusMessage = (error as? LocalizedError)?.errorDescription ?? "Tenora couldn't read that backup."
        }
    }

    private func restorePendingBackup() {
        guard let payload = pendingRestore else { return }
        pendingRestore = nil
        deleting = true
        Task {
            do {
                guard saved.flushDraft() else { throw SavedError.unavailable }
                let oldSaved = try saved.repository.archive()
                let current = try TenoraDataArchive.make(context: modelContext, transitionPlans: transitionStore.plans, savedArchive: oldSaved)
                try TenoraDataArchive.savePreRestoreCopy(current, profileID: AppRuntime.shared.profileID)
                try saved.restore(payload.saved)
                do {
                    try TenoraDataArchive.restore(payload, context: modelContext, profileID: AppRuntime.shared.profileID)
                } catch {
                    try saved.restore(oldSaved)
                    throw error
                }
                await ReminderService.shared.synchronizeCaptures(saved.captures, profileID: saved.repository.profileID)
                settings.repository.refreshFromLegacyStore()
                settings.reload()
                await transitionStore.replaceAll(payload.transitionPlans)
                await store.load()
                await habitStore.load()
                store.restoreFocusedTaskID(payload.preferences.focusedTaskID)
                try? PersonalSyncPreparationService.removeArtifacts(
                    profileID: AppRuntime.shared.profileID
                )
                clearSyncBootstrapSelection()
                syncSafetyReport = nil
                statusMessage = "Your Tenora backup was restored."
            } catch {
                statusMessage = (error as? LocalizedError)?.errorDescription ?? "Tenora couldn't restore that backup."
            }
            deleting = false
        }
    }

    private func deleteAllData() {
        deleting = true
        Task {
            do { try saved.deleteAll() }
            catch { deleting = false; statusMessage = "Tenora couldn't remove Saved and its media. Nothing else was deleted."; return }
            guard await store.deleteAll() else {
                deleting = false
                statusMessage = store.errorMessage
                return
            }
            guard await habitStore.deleteAll() else {
                deleting = false
                statusMessage = habitStore.errorMessage
                return
            }
            await transitionStore.removeAll()
            await ReminderService.shared.removeAllTenoraNotifications()
            try? AppRuntime.shared.outbox?.removeAll(profileID: AppRuntime.shared.profileID)
            try? PersonalSyncMetadataStore(modelContext: modelContext).removeAll()
            PersonalSyncLocalCheckpointInvalidator.invalidate(
                profileID: AppRuntime.shared.profileID
            )
            let removedSafetyArtifacts: Bool
            do {
                try PersonalSyncPreparationService.removeArtifacts(
                    profileID: AppRuntime.shared.profileID
                )
                try TenoraDataArchive.removeRecoveryCopies(profileID: AppRuntime.shared.profileID)
                removedSafetyArtifacts = true
                syncSafetyReport = nil
            } catch {
                removedSafetyArtifacts = false
            }
            clearSyncBootstrapSelection()
            settings.reset()
            statusMessage = removedSafetyArtifacts
                ? "All local Tenora data was deleted."
                : "Tenora deleted the active data but couldn't remove its local safety backup."
            deleting = false
        }
    }

    private var syncLocationLabel: String {
        guard let selection = syncBootstrapSelection,
              selection.choice != .deviceOnly else {
            return "On this device"
        }
        return "This device + private cloud"
    }

    private func loadSyncBootstrapSelection() {
        syncBootstrapSelection = bootstrapRepository.selection()
    }

    private func enablePersonalSync() {
        guard let accountUserID = account.authenticatedAdult?.userID else {
            statusMessage = "Sign in from Account settings before enabling sync."
            return
        }
        guard !configuringPersonalSync else { return }
        configuringPersonalSync = true
        statusMessage = nil
        Task { @MainActor in
            defer { configuringPersonalSync = false }
            do {
                let artifacts = try PersonalSyncPreparationService.prepare(
                    context: modelContext,
                    transitionPlans: transitionStore.plans,
                    profileID: AppRuntime.shared.profileID
                )
                guard artifacts.report.isReady else {
                    throw PersonalSyncBootstrapError.safetyBackupRequired
                }
                syncSafetyReport = artifacts.report
                let inventory = try await account.fetchPersonalSyncInventory()
                serverInventory = inventory

                switch PersonalSyncBootstrapPlanner.automaticDecision(
                    localRecordCount: artifacts.report.contentRecordCount,
                    serverInventory: inventory
                ) {
                case .uploadDevice:
                    try persistSyncChoice(.uploadThisDevice, accountUserID: accountUserID)
                    statusMessage = "Sync is on. Tenora is securely uploading this device's data."
                    await personalSyncLifecycle.synchronize(accountUserID: accountUserID)
                case .adoptCloudAutomatically:
                    try persistSyncChoice(.useExistingCloud, accountUserID: accountUserID)
                    statusMessage = "Sync is on. Tenora is loading your cloud data."
                    await personalSyncLifecycle.replaceWithSelectedCloudCopy(
                        accountUserID: accountUserID
                    )
                case .resolveCompetingCopies:
                    pendingAutomaticCloudReplacement = true
                    showingCloudReplacementConfirmation = true
                }
            } catch {
                statusMessage = (error as? LocalizedError)?.errorDescription
                    ?? "Tenora couldn't enable sync. Your data remains on this device."
            }
        }
    }

    private func confirmCloudReplacement() {
        guard let accountUserID = account.authenticatedAdult?.userID else { return }
        Task { @MainActor in
            do {
                if pendingAutomaticCloudReplacement {
                    try persistSyncChoice(.useExistingCloud, accountUserID: accountUserID)
                }
                pendingAutomaticCloudReplacement = false
                statusMessage = "Sync is on. Tenora is loading your cloud data."
                await personalSyncLifecycle.replaceWithSelectedCloudCopy(
                    accountUserID: accountUserID
                )
            } catch {
                pendingAutomaticCloudReplacement = false
                statusMessage = (error as? LocalizedError)?.errorDescription
                    ?? "Tenora couldn't use the cloud copy. Your local recovery backup is still available."
            }
        }
    }

    private func persistSyncChoice(
        _ choice: PersonalSyncDataChoice,
        accountUserID: UUID
    ) throws {
        let selection = try PersonalSyncBootstrapPlanner.selection(
            choice: choice,
            profileID: AppRuntime.shared.profileID,
            accountUserID: accountUserID,
            localReport: syncSafetyReport,
            serverInventory: serverInventory
        )
        if bootstrapRepository.selection() != selection {
            clearPersonalSyncRuntimeCheckpoints()
        }
        try bootstrapRepository.save(selection)
        syncBootstrapSelection = selection
        personalSyncLifecycle.inspect(accountUserID: accountUserID)
    }

    private func disablePersonalSync() {
        do {
            let selection = try PersonalSyncBootstrapPlanner.selection(
                choice: .deviceOnly,
                profileID: AppRuntime.shared.profileID,
                accountUserID: nil,
                localReport: nil,
                serverInventory: nil
            )
            clearPersonalSyncRuntimeCheckpoints()
            try bootstrapRepository.save(selection)
            syncBootstrapSelection = selection
            serverInventory = nil
            personalSyncLifecycle.inspect(accountUserID: account.authenticatedAdult?.userID)
            statusMessage = "Sync is off on this device. Your cloud copy was not deleted."
        } catch {
            statusMessage = "Tenora couldn't turn off sync on this device."
        }
    }

    private func clearSyncBootstrapSelection() {
        bootstrapRepository.clear()
        clearPersonalSyncRuntimeCheckpoints()
        syncBootstrapSelection = nil
        serverInventory = nil
    }

    private func clearPersonalSyncRuntimeCheckpoints() {
        let profileID = AppRuntime.shared.profileID
        UserDefaultsPersonalSyncBootstrapSessionRepository(profileID: profileID).clear()
        UserDefaultsPersonalSyncCloudReplacementSessionRepository(profileID: profileID).clear()
        UserDefaultsPersonalSyncCursorRepository(profileID: profileID).clear()
    }

    private var bootstrapRepository: UserDefaultsPersonalSyncBootstrapRepository {
        UserDefaultsPersonalSyncBootstrapRepository(profileID: AppRuntime.shared.profileID)
    }

    @ViewBuilder
    private var personalSyncStatusSection: some View {
        Section {
            LabeledContent("Status", value: personalSyncStatusLabel)
            if let detail = personalSyncStatusDetail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if account.authenticatedAdult == nil {
                Text("Sign in from Account settings to sync your personal Tenora data.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if !personalSyncIsEnabled || personalSyncNeedsSetup {
                Button(configuringPersonalSync ? "Preparing Sync…" : personalSyncSetupButtonLabel) {
                    enablePersonalSync()
                }
                .disabled(configuringPersonalSync || personalSyncLifecycle.isWorking)
            }
            if personalSyncCanRun {
                Button(personalSyncLifecycle.isWorking ? "Syncing…" : "Sync now") {
                    Task {
                        await personalSyncLifecycle.synchronize(
                            accountUserID: account.authenticatedAdult?.userID
                        )
                    }
                }
                .disabled(personalSyncLifecycle.isWorking)
            }
            if personalSyncCanReplaceCloudCopy {
                Button("Replace this device with cloud copy", role: .destructive) {
                    showingCloudReplacementConfirmation = true
                }
                .disabled(personalSyncLifecycle.isWorking)
            }
            if personalSyncIsEnabled {
                Button("Turn Off Sync on This Device") {
                    disablePersonalSync()
                }
                .disabled(personalSyncLifecycle.isWorking || configuringPersonalSync)
            }
        } header: {
            Text("Sync Across Devices")
        } footer: {
            Text("Tenora automatically creates a local recovery backup before sync begins. Tasks, habits, and check-ins stay current across devices signed into the same account.")
        }
    }

    @ViewBuilder
    private var personalSyncValidationSection: some View {
        Section {
            if let run = personalSyncLifecycle.validationRun {
                LabeledContent("Validation device", value: run.deviceRole.displayName)
                validationRow("Starting copy established", isComplete: run.startingCopyEstablishedAt != nil)
                validationRow("Later cloud change received", isComplete: run.laterChangeObservedAt != nil)
                validationRow("Interruption recovery checked", isComplete: run.interruptionRecoveryConfirmedAt != nil)
                validationRow("Both devices match", isComplete: run.convergenceConfirmedAt != nil)

                if run.isComplete {
                    Label("Signed-device checklist complete", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(Color.tenoraForest)
                } else if run.laterChangeObservedAt != nil {
                    Button("Confirm forced-quit recovery passed") {
                        personalSyncLifecycle.confirmValidationInterruptionRecovery()
                    }
                    .disabled(run.interruptionRecoveryConfirmedAt != nil)
                    Button("Confirm both devices match") {
                        personalSyncLifecycle.confirmValidationConvergence()
                    }
                    .disabled(run.convergenceConfirmedAt != nil)
                } else {
                    Text("Sync a later change from the other device to advance this checklist.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Button("Export validation report") {
                    prepareSyncValidationExport(run)
                }

                Button("Compare another device's report") {
                    showingSyncValidationImporter = true
                }
                .disabled(!run.isComplete)

                if let summary = syncValidationPairSummary {
                    Label("Both device reports reached the same checkpoint", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(Color.tenoraForest)
                    LabeledContent(
                        "Shared cloud checkpoint",
                        value: "\(summary.sharedCheckpointRevision)"
                    )
                }

                Button("Reset validation checklist", role: .destructive) {
                    personalSyncLifecycle.resetValidation()
                    syncValidationPairSummary = nil
                }
            } else {
                Text("Track this device's two-device test without saving task or habit content.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Start as first device") {
                        personalSyncLifecycle.startValidation(as: .firstDevice)
                    }
                    Spacer()
                    Button("Start as second device") {
                        personalSyncLifecycle.startValidation(as: .secondDevice)
                    }
                }
                .disabled(account.authenticatedAdult == nil)
            }
        } header: {
            Text("Development Sync Test")
        } footer: {
            Text("Available only in an explicitly opted-in Debug launch. Status and validation evidence include counts, timing, and cloud checkpoints only—never task or habit content.")
        }
    }

    private func validationRow(_ title: String, isComplete: Bool) -> some View {
        Label(title, systemImage: isComplete ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(isComplete ? Color.tenoraForest : .secondary)
    }

    private func prepareSyncValidationExport(_ run: PersonalSyncValidationRun) {
        do {
            let report = PersonalSyncValidationReport(run: run)
            syncValidationDocument = TenoraExportDocument(data: try report.encodedData())
            syncValidationFilename = "Tenora Sync Validation - \(run.deviceRole.displayName)"
            showingSyncValidationExporter = true
        } catch {
            statusMessage = "Tenora couldn't prepare the sync validation report."
        }
    }

    private func handleSyncValidationImport(_ result: Result<URL, Error>) {
        do {
            guard let run = personalSyncLifecycle.validationRun else { return }
            let url = try result.get()
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            let local = PersonalSyncValidationReport(run: run)
            let other = try PersonalSyncValidationReport.decode(Data(contentsOf: url))
            syncValidationPairSummary = try PersonalSyncValidationPairValidator.compare(
                local,
                with: other
            )
            statusMessage = "Both completed reports reached the same private cloud checkpoint."
        } catch {
            syncValidationPairSummary = nil
            statusMessage = (error as? LocalizedError)?.errorDescription
                ?? "Tenora couldn't compare that sync validation report."
        }
    }

    private var personalSyncStatusLabel: String {
        switch personalSyncLifecycle.status {
        case .unavailable: return "Off"
        case .signedOut: return "Sign in required"
        case .setupRequired: return "Setup required"
        case .deviceOnly: return "Device only"
        case .ready: return "Ready"
        case .syncing: return "Syncing"
        case .replacingCloudCopy: return "Replacing from cloud"
        case .current: return "Up to date"
        case .retryScheduled: return "Retry scheduled"
        case .needsAttention: return "Needs attention"
        case .cloudReplacementRequired: return "Confirmation required"
        case .cloudReplacementStopped: return "Replacement stopped"
        }
    }

    private var personalSyncStatusDetail: String? {
        switch personalSyncLifecycle.status {
        case .ready(let count):
            return count == 0 ? "Ready to check for changes." : "\(count) private change(s) are ready to send."
        case .current(let date, let revision):
            let revisionText = revision.map { " Cloud checkpoint \($0)." } ?? ""
            return "Last completed \(date.formatted(date: .abbreviated, time: .shortened)).\(revisionText)"
        case .retryScheduled(let count, let date):
            let time = date.map { " after \($0.formatted(date: .omitted, time: .shortened))" } ?? ""
            return "\(count) change(s) will be safe to retry\(time)."
        case .needsAttention(let count):
            return count > 0
                ? "\(count) change(s) were paused instead of being overwritten."
                : "Tenora paused sync to protect your data. Choose Finish Sync Setup to recheck both copies safely."
        case .cloudReplacementRequired(let count):
            let records = count.map { " It contains \($0) record(s)." } ?? ""
            return "Using a cloud copy requires a separate replacement confirmation.\(records)"
        case .cloudReplacementStopped(let count):
            let records = count.map { " The selected copy contains \($0) record(s)." } ?? ""
            return "Nothing further was replaced. Try using the cloud data again when you are ready.\(records)"
        case .signedOut:
            return "Sign in from Account settings to sync this device."
        case .setupRequired:
            return "Choose Finish Sync Setup. Tenora will create the recovery backup and check the cloud automatically."
        case .deviceOnly:
            return "This profile will remain on this device."
        case .unavailable, .syncing, .replacingCloudCopy:
            return nil
        }
    }

    private var personalSyncCanRun: Bool {
        switch personalSyncLifecycle.status {
        case .ready, .current, .retryScheduled:
            return account.authenticatedAdult != nil
        default:
            return false
        }
    }

    private var personalSyncIsEnabled: Bool {
        guard let selection = syncBootstrapSelection else { return false }
        return selection.choice != .deviceOnly
    }

    private var personalSyncNeedsSetup: Bool {
        if case .setupRequired = personalSyncLifecycle.status { return true }
        return false
    }

    private var personalSyncSetupButtonLabel: String {
        personalSyncIsEnabled ? "Finish Sync Setup" : "Enable Sync"
    }

    private var personalSyncCanReplaceCloudCopy: Bool {
        guard account.authenticatedAdult != nil else { return false }
        switch personalSyncLifecycle.status {
        case .cloudReplacementRequired, .cloudReplacementStopped:
            return true
        default:
            return false
        }
    }

    private var cloudReplacementConfirmationMessage: String {
        let count = serverInventory?.recordCount
        let countText = count.map { " The cloud contains \($0) record(s)." } ?? ""
        return "Tenora already created a recovery backup.\(countText) Using the cloud data will replace local tasks, habits, and check-ins. Settings and calendar access stay on this device."
    }

    private var cloudReplacementDialogTitle: String {
        pendingAutomaticCloudReplacement
            ? "Tenora Found Data on This Device and in the Cloud"
            : "Replace This Device with the Cloud Data?"
    }
}

private struct TenoraExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
