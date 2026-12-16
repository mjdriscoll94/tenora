import Foundation

protocol HouseholdService: Sendable {
    var isConfigured: Bool { get }
    func fetchHousehold(for adult: AuthenticatedAdult) async throws -> HouseholdSnapshot?
    func createHousehold(named name: String, memberName: String, for adult: AuthenticatedAdult) async throws -> HouseholdSnapshot
    func createInvitation(email: String?, role: HouseholdRole) async throws -> CreatedHouseholdInvitation
    func previewInvitation(token: String) async throws -> HouseholdInvitationPreview?
    func acceptInvitation(token: String, memberName: String, for adult: AuthenticatedAdult) async throws -> HouseholdSnapshot
    func setMemberName(_ name: String) async throws
    func revokeInvitation(id: UUID) async throws
    func requestOwnershipTransfer(to recipientUserID: UUID) async throws
    func cancelOwnershipTransfer(id: UUID) async throws
    func declineOwnershipTransfer(id: UUID) async throws
    func acceptOwnershipTransfer(id: UUID) async throws
    func leaveHousehold() async throws
    func closeHousehold() async throws
}

struct UnconfiguredHouseholdService: HouseholdService {
    let isConfigured = false

    func fetchHousehold(for adult: AuthenticatedAdult) async throws -> HouseholdSnapshot? { nil }
    func createHousehold(named name: String, memberName: String, for adult: AuthenticatedAdult) async throws -> HouseholdSnapshot {
        throw HouseholdServiceError.notConfigured
    }
    func createInvitation(email: String?, role: HouseholdRole) async throws -> CreatedHouseholdInvitation {
        throw HouseholdServiceError.notConfigured
    }
    func previewInvitation(token: String) async throws -> HouseholdInvitationPreview? {
        throw HouseholdServiceError.notConfigured
    }
    func acceptInvitation(token: String, memberName: String, for adult: AuthenticatedAdult) async throws -> HouseholdSnapshot {
        throw HouseholdServiceError.notConfigured
    }
    func setMemberName(_ name: String) async throws { throw HouseholdServiceError.notConfigured }
    func revokeInvitation(id: UUID) async throws { throw HouseholdServiceError.notConfigured }
    func requestOwnershipTransfer(to recipientUserID: UUID) async throws { throw HouseholdServiceError.notConfigured }
    func cancelOwnershipTransfer(id: UUID) async throws { throw HouseholdServiceError.notConfigured }
    func declineOwnershipTransfer(id: UUID) async throws { throw HouseholdServiceError.notConfigured }
    func acceptOwnershipTransfer(id: UUID) async throws { throw HouseholdServiceError.notConfigured }
    func leaveHousehold() async throws { throw HouseholdServiceError.notConfigured }
    func closeHousehold() async throws { throw HouseholdServiceError.notConfigured }
}

protocol HouseholdTaskService: Sendable {
    var isConfigured: Bool { get }
    func fetchHouseholdTasks(householdID: UUID) async throws -> [HouseholdTask]
    func createHouseholdTask(_ task: NewHouseholdTask) async throws -> HouseholdTask
    func updateHouseholdTask(_ task: HouseholdTask, with update: HouseholdTaskUpdate) async throws -> HouseholdTask
    func setHouseholdTaskCompleted(_ task: HouseholdTask, completed: Bool) async throws -> HouseholdTask
    func archiveHouseholdTask(_ task: HouseholdTask) async throws
    func fetchHouseholdTaskEvents(taskID: UUID, householdID: UUID) async throws -> [HouseholdTaskEvent]
    func fetchHouseholdTaskComments(taskID: UUID, householdID: UUID) async throws -> [HouseholdTaskComment]
    func addHouseholdTaskComment(taskID: UUID, householdID: UUID, body: String) async throws -> HouseholdTaskComment
    func fetchHouseholdTaskAttentionPreferences(householdID: UUID) async throws -> [HouseholdTaskAttentionPreference]
    func setHouseholdTaskKeepInFront(
        _ task: HouseholdTask,
        until: Date?
    ) async throws -> HouseholdTaskAttentionPreference?
}

struct UnconfiguredHouseholdTaskService: HouseholdTaskService {
    let isConfigured = false

    func fetchHouseholdTasks(householdID: UUID) async throws -> [HouseholdTask] { [] }
    func createHouseholdTask(_ task: NewHouseholdTask) async throws -> HouseholdTask {
        throw HouseholdTaskServiceError.notConfigured
    }
    func updateHouseholdTask(_ task: HouseholdTask, with update: HouseholdTaskUpdate) async throws -> HouseholdTask {
        throw HouseholdTaskServiceError.notConfigured
    }
    func setHouseholdTaskCompleted(_ task: HouseholdTask, completed: Bool) async throws -> HouseholdTask {
        throw HouseholdTaskServiceError.notConfigured
    }
    func archiveHouseholdTask(_ task: HouseholdTask) async throws {
        throw HouseholdTaskServiceError.notConfigured
    }
    func fetchHouseholdTaskEvents(taskID: UUID, householdID: UUID) async throws -> [HouseholdTaskEvent] { [] }
    func fetchHouseholdTaskComments(taskID: UUID, householdID: UUID) async throws -> [HouseholdTaskComment] { [] }
    func addHouseholdTaskComment(taskID: UUID, householdID: UUID, body: String) async throws -> HouseholdTaskComment {
        throw HouseholdTaskServiceError.notConfigured
    }
    func fetchHouseholdTaskAttentionPreferences(householdID: UUID) async throws -> [HouseholdTaskAttentionPreference] { [] }
    func setHouseholdTaskKeepInFront(
        _ task: HouseholdTask,
        until: Date?
    ) async throws -> HouseholdTaskAttentionPreference? {
        throw HouseholdTaskServiceError.notConfigured
    }
}

protocol HouseholdRoutineService: Sendable {
    var isConfigured: Bool { get }
    func fetchHouseholdRoutines(householdID: UUID) async throws -> [HouseholdRoutine]
    func fetchHouseholdRoutineCompletions(
        householdID: UUID,
        from occurrenceDate: String,
        through endOccurrenceDate: String
    ) async throws -> [HouseholdRoutineCompletion]
    func fetchHouseholdRoutineCompletionHistory(
        routineID: UUID,
        householdID: UUID
    ) async throws -> [HouseholdRoutineCompletion]
    func createHouseholdRoutine(_ routine: NewHouseholdRoutine) async throws -> HouseholdRoutine
    func updateHouseholdRoutine(
        _ routine: HouseholdRoutine,
        with update: HouseholdRoutineUpdate
    ) async throws -> HouseholdRoutine
    func setHouseholdRoutineStatus(
        _ routine: HouseholdRoutine,
        status: HouseholdRoutineStatus
    ) async throws -> HouseholdRoutine
    func completeHouseholdRoutine(
        _ routine: HouseholdRoutine,
        occurrenceDate: String
    ) async throws -> HouseholdRoutineCompletion
    func reopenHouseholdRoutine(_ routine: HouseholdRoutine, occurrenceDate: String) async throws
    func archiveHouseholdRoutine(_ routine: HouseholdRoutine) async throws
}

struct UnconfiguredHouseholdRoutineService: HouseholdRoutineService {
    let isConfigured = false

    func fetchHouseholdRoutines(householdID: UUID) async throws -> [HouseholdRoutine] { [] }
    func fetchHouseholdRoutineCompletions(
        householdID: UUID,
        from occurrenceDate: String,
        through endOccurrenceDate: String
    ) async throws -> [HouseholdRoutineCompletion] { [] }
    func fetchHouseholdRoutineCompletionHistory(
        routineID: UUID,
        householdID: UUID
    ) async throws -> [HouseholdRoutineCompletion] { [] }
    func createHouseholdRoutine(_ routine: NewHouseholdRoutine) async throws -> HouseholdRoutine {
        throw HouseholdRoutineServiceError.notConfigured
    }
    func updateHouseholdRoutine(
        _ routine: HouseholdRoutine,
        with update: HouseholdRoutineUpdate
    ) async throws -> HouseholdRoutine {
        throw HouseholdRoutineServiceError.notConfigured
    }
    func setHouseholdRoutineStatus(
        _ routine: HouseholdRoutine,
        status: HouseholdRoutineStatus
    ) async throws -> HouseholdRoutine {
        throw HouseholdRoutineServiceError.notConfigured
    }
    func completeHouseholdRoutine(
        _ routine: HouseholdRoutine,
        occurrenceDate: String
    ) async throws -> HouseholdRoutineCompletion {
        throw HouseholdRoutineServiceError.notConfigured
    }
    func reopenHouseholdRoutine(_ routine: HouseholdRoutine, occurrenceDate: String) async throws {
        throw HouseholdRoutineServiceError.notConfigured
    }
    func archiveHouseholdRoutine(_ routine: HouseholdRoutine) async throws {
        throw HouseholdRoutineServiceError.notConfigured
    }
}
