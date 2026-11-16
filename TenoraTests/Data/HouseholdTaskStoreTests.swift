import XCTest
@testable import Tenora

@MainActor
final class HouseholdTaskStoreTests: XCTestCase {
    func testRefreshLoadsOnlyServiceHouseholdTasks() async {
        let service = FakeHouseholdTaskService(tasks: [sampleTask])
        let store = HouseholdTaskStore(service: service)

        await store.refresh(household: household)

        XCTAssertEqual(store.tasks, [sampleTask])
        XCTAssertEqual(service.fetchedHouseholdID, household.id)
    }

    func testSignedOutRefreshClearsSharedTasks() async {
        let service = FakeHouseholdTaskService(tasks: [sampleTask], preferences: [samplePreference])
        let store = HouseholdTaskStore(service: service)
        await store.refresh(household: household)

        await store.refresh(household: nil)

        XCTAssertTrue(store.tasks.isEmpty)
        XCTAssertTrue(store.attentionPreferencesByTaskID.isEmpty)
    }

    func testCreateTrimsTitleAndAddsReturnedTask() async {
        let service = FakeHouseholdTaskService(tasks: [])
        let store = HouseholdTaskStore(service: service)
        await store.refresh(household: household)

        let didCreate = await store.create(
            title: "  Empty dishwasher  ",
            notes: "After dinner",
            priority: .important,
            dueAt: nil,
            assignedTo: memberID
        )

        XCTAssertTrue(didCreate)
        XCTAssertEqual(service.createdTask?.title, "Empty dishwasher")
        XCTAssertEqual(store.tasks.first?.title, "Empty dishwasher")
        XCTAssertEqual(store.tasks.first?.assignedTo, memberID)
    }

    func testCompletionReplacesTaskWithServerVersion() async {
        let service = FakeHouseholdTaskService(tasks: [sampleTask])
        let store = HouseholdTaskStore(service: service)
        await store.refresh(household: household)

        await store.setCompleted(sampleTask, completed: true)

        XCTAssertEqual(store.tasks.first?.status, .completed)
        XCTAssertEqual(store.tasks.first?.version, sampleTask.version + 1)
    }

    func testArchiveRemovesTaskFromVisibleList() async {
        let service = FakeHouseholdTaskService(tasks: [sampleTask])
        let store = HouseholdTaskStore(service: service)
        await store.refresh(household: household)

        await store.archive(sampleTask)

        XCTAssertTrue(store.tasks.isEmpty)
        XCTAssertEqual(service.archivedTaskID, sampleTask.id)
    }

    func testUpdateReplacesDetailsAndAdvancesServerVersion() async {
        let service = FakeHouseholdTaskService(tasks: [sampleTask])
        let store = HouseholdTaskStore(service: service)
        await store.refresh(household: household)

        let didUpdate = await store.update(
            sampleTask,
            with: HouseholdTaskUpdate(
                title: "  Take bins to curb  ",
                notes: "Before 8 PM",
                priority: .critical,
                dueAt: Date(timeIntervalSince1970: 500),
                assignedTo: memberID
            )
        )

        XCTAssertTrue(didUpdate)
        XCTAssertEqual(store.tasks.first?.title, "Take bins to curb")
        XCTAssertEqual(store.tasks.first?.priority, .critical)
        XCTAssertEqual(store.tasks.first?.version, sampleTask.version + 1)
    }

    func testLoadActivityKeepsServerActorAndEventOrder() async {
        let event = sampleEvent
        let service = FakeHouseholdTaskService(tasks: [sampleTask], events: [event])
        let store = HouseholdTaskStore(service: service)
        await store.refresh(household: household)

        await store.loadActivity(for: sampleTask)

        XCTAssertEqual(store.events(for: sampleTask.id), [event])
        XCTAssertEqual(service.fetchedEventTaskID, sampleTask.id)
    }

    func testLoadActivityAlsoLoadsNamedComments() async {
        let comment = sampleComment
        let service = FakeHouseholdTaskService(tasks: [sampleTask], comments: [comment])
        let store = HouseholdTaskStore(service: service)
        await store.refresh(household: household)

        await store.loadActivity(for: sampleTask)

        XCTAssertEqual(store.comments(for: sampleTask.id), [comment])
        XCTAssertEqual(service.fetchedCommentTaskID, sampleTask.id)
    }

    func testAddCommentTrimsAndAppendsServerAuthoredComment() async {
        let service = FakeHouseholdTaskService(tasks: [sampleTask])
        let store = HouseholdTaskStore(service: service)
        await store.refresh(household: household)

        let didAdd = await store.addComment("  I can pick this up.  ", to: sampleTask)

        XCTAssertTrue(didAdd)
        XCTAssertEqual(service.addedCommentBody, "I can pick this up.")
        XCTAssertEqual(store.comments(for: sampleTask.id).first?.authorUserID, memberID)
    }

    func testRefreshLoadsOnlyTheCurrentAdultsAttentionPreferences() async {
        let service = FakeHouseholdTaskService(tasks: [sampleTask], preferences: [samplePreference])
        let store = HouseholdTaskStore(service: service, calendar: calendar)

        await store.refresh(household: household)

        XCTAssertTrue(store.isKeptInFront(sampleTask, at: referenceDate))
        XCTAssertEqual(service.fetchedPreferenceHouseholdID, householdID)
    }

    func testKeepInFrontUsesTheEndOfTheCurrentLocalDay() async {
        let service = FakeHouseholdTaskService(tasks: [sampleTask])
        let store = HouseholdTaskStore(service: service, calendar: calendar)
        await store.refresh(household: household)

        await store.setKeepInFront(true, for: sampleTask, at: referenceDate)

        XCTAssertEqual(service.setKeepInFrontUntil, nextDay)
        XCTAssertTrue(store.isKeptInFront(sampleTask, at: referenceDate))
    }

    func testStopKeepingInFrontRemovesOnlyTheCurrentAdultsPreference() async {
        let service = FakeHouseholdTaskService(tasks: [sampleTask], preferences: [samplePreference])
        let store = HouseholdTaskStore(service: service, calendar: calendar)
        await store.refresh(household: household)

        await store.setKeepInFront(false, for: sampleTask, at: referenceDate)

        XCTAssertEqual(service.setKeepInFrontCallCount, 1)
        XCTAssertNil(service.setKeepInFrontUntil)
        XCTAssertFalse(store.isKeptInFront(sampleTask, at: referenceDate))
    }

    private let memberID = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
    private let householdID = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")!

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private var referenceDate: Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 12))!
    }

    private var nextDay: Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 31))!
    }

    private var household: HouseholdSnapshot {
        HouseholdSnapshot(
            id: householdID,
            name: "Driscoll Home",
            currentUserID: memberID,
            memberships: [
                HouseholdMembership(
                    id: UUID(uuidString: "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC")!,
                    userID: memberID,
                    role: .owner,
                    status: .active,
                    joinedAt: Date(timeIntervalSince1970: 10),
                    displayName: "Mackenzie"
                )
            ],
            invitations: [],
            ownershipTransfer: nil
        )
    }

    private var sampleTask: HouseholdTask {
        HouseholdTask(
            id: UUID(uuidString: "DDDDDDDD-DDDD-DDDD-DDDD-DDDDDDDDDDDD")!,
            householdID: householdID,
            title: "Take recycling out",
            notes: "",
            status: .inbox,
            priority: .normal,
            dueAt: nil,
            scheduledAt: nil,
            estimatedDurationMinutes: nil,
            assignedTo: nil,
            createdBy: memberID,
            updatedBy: memberID,
            completedBy: nil,
            completedAt: nil,
            version: 1,
            createdAt: Date(timeIntervalSince1970: 100),
            updatedAt: Date(timeIntervalSince1970: 100),
            deletedAt: nil
        )
    }

    private var sampleEvent: HouseholdTaskEvent {
        HouseholdTaskEvent(
            id: 1,
            taskID: sampleTask.id,
            householdID: householdID,
            actorUserID: memberID,
            eventType: .created,
            taskVersion: 1,
            occurredAt: Date(timeIntervalSince1970: 101)
        )
    }

    private var sampleComment: HouseholdTaskComment {
        HouseholdTaskComment(
            id: UUID(uuidString: "EEEEEEEE-EEEE-EEEE-EEEE-EEEEEEEEEEEE")!,
            taskID: sampleTask.id,
            householdID: householdID,
            authorUserID: memberID,
            body: "I can pick this up.",
            createdAt: Date(timeIntervalSince1970: 102)
        )
    }

    private var samplePreference: HouseholdTaskAttentionPreference {
        HouseholdTaskAttentionPreference(
            taskID: sampleTask.id,
            householdID: householdID,
            userID: memberID,
            keepInFrontUntil: nextDay,
            createdAt: referenceDate,
            updatedAt: referenceDate
        )
    }
}

private final class FakeHouseholdTaskService: HouseholdTaskService, @unchecked Sendable {
    let isConfigured = true
    var tasks: [HouseholdTask]
    var fetchedHouseholdID: UUID?
    var createdTask: NewHouseholdTask?
    var archivedTaskID: UUID?
    var events: [HouseholdTaskEvent]
    var fetchedEventTaskID: UUID?
    var comments: [HouseholdTaskComment]
    var fetchedCommentTaskID: UUID?
    var addedCommentBody: String?
    var preferences: [HouseholdTaskAttentionPreference]
    var fetchedPreferenceHouseholdID: UUID?
    var setKeepInFrontUntil: Date?
    var setKeepInFrontCallCount = 0

    init(
        tasks: [HouseholdTask],
        events: [HouseholdTaskEvent] = [],
        comments: [HouseholdTaskComment] = [],
        preferences: [HouseholdTaskAttentionPreference] = []
    ) {
        self.tasks = tasks
        self.events = events
        self.comments = comments
        self.preferences = preferences
    }

    func fetchHouseholdTasks(householdID: UUID) async throws -> [HouseholdTask] {
        fetchedHouseholdID = householdID
        return tasks
    }

    func createHouseholdTask(_ task: NewHouseholdTask) async throws -> HouseholdTask {
        createdTask = task
        let created = HouseholdTask(
            id: UUID(),
            householdID: task.householdID,
            title: task.title,
            notes: task.notes,
            status: .inbox,
            priority: task.priority,
            dueAt: task.dueAt,
            scheduledAt: nil,
            estimatedDurationMinutes: nil,
            assignedTo: task.assignedTo,
            createdBy: UUID(),
            updatedBy: UUID(),
            completedBy: nil,
            completedAt: nil,
            version: 1,
            createdAt: Date(),
            updatedAt: Date(),
            deletedAt: nil
        )
        tasks.insert(created, at: 0)
        return created
    }

    func setHouseholdTaskCompleted(_ task: HouseholdTask, completed: Bool) async throws -> HouseholdTask {
        var updated = task
        updated.status = completed ? .completed : .inbox
        updated.version += 1
        if let index = tasks.firstIndex(where: { $0.id == task.id }) { tasks[index] = updated }
        return updated
    }

    func updateHouseholdTask(_ task: HouseholdTask, with update: HouseholdTaskUpdate) async throws -> HouseholdTask {
        var updated = task
        updated.title = update.title.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.notes = update.notes
        updated.priority = update.priority
        updated.dueAt = update.dueAt
        updated.assignedTo = update.assignedTo
        updated.version += 1
        if let index = tasks.firstIndex(where: { $0.id == task.id }) { tasks[index] = updated }
        return updated
    }

    func archiveHouseholdTask(_ task: HouseholdTask) async throws {
        archivedTaskID = task.id
        tasks.removeAll { $0.id == task.id }
    }


    func fetchHouseholdTaskEvents(taskID: UUID, householdID: UUID) async throws -> [HouseholdTaskEvent] {
        fetchedEventTaskID = taskID
        return events
    }

    func fetchHouseholdTaskComments(taskID: UUID, householdID: UUID) async throws -> [HouseholdTaskComment] {
        fetchedCommentTaskID = taskID
        return comments
    }

    func addHouseholdTaskComment(taskID: UUID, householdID: UUID, body: String) async throws -> HouseholdTaskComment {
        addedCommentBody = body
        let comment = HouseholdTaskComment(
            id: UUID(),
            taskID: taskID,
            householdID: householdID,
            authorUserID: UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!,
            body: body,
            createdAt: Date()
        )
        comments.append(comment)
        return comment
    }

    func fetchHouseholdTaskAttentionPreferences(householdID: UUID) async throws -> [HouseholdTaskAttentionPreference] {
        fetchedPreferenceHouseholdID = householdID
        return preferences
    }

    func setHouseholdTaskKeepInFront(
        _ task: HouseholdTask,
        until: Date?
    ) async throws -> HouseholdTaskAttentionPreference? {
        setKeepInFrontCallCount += 1
        setKeepInFrontUntil = until
        guard let until else {
            preferences.removeAll { $0.taskID == task.id }
            return nil
        }
        let preference = HouseholdTaskAttentionPreference(
            taskID: task.id,
            householdID: task.householdID,
            userID: UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!,
            keepInFrontUntil: until,
            createdAt: Date(timeIntervalSince1970: 100),
            updatedAt: Date(timeIntervalSince1970: 100)
        )
        preferences.removeAll { $0.taskID == task.id }
        preferences.append(preference)
        return preference
    }
}

@MainActor
final class HouseholdRoutineStoreTests: XCTestCase {
    func testRefreshSeparatesDueActiveAndPausedRoutines() async {
        let service = FakeHouseholdRoutineService(routines: [dueRoutine, otherRoutine, pausedRoutine])
        let store = HouseholdRoutineStore(service: service, calendar: calendar)

        await store.refresh(household: household, on: referenceDate)

        XCTAssertEqual(store.dueRoutines.map(\.id), [dueRoutine.id])
        XCTAssertEqual(store.otherActiveRoutines.map(\.id), [otherRoutine.id])
        XCTAssertEqual(store.pausedRoutines.map(\.id), [pausedRoutine.id])
        XCTAssertEqual(service.fetchedHouseholdID, householdID)
    }

    func testCreateNormalizesTitleAndWeekdays() async {
        let service = FakeHouseholdRoutineService(routines: [])
        let store = HouseholdRoutineStore(service: service, calendar: calendar)
        await store.refresh(household: household, on: referenceDate)

        let didCreate = await store.create(
            title: "  Empty dishwasher  ",
            notes: "After dinner",
            weekdays: [5, 2, 5],
            assignedTo: memberID
        )

        XCTAssertTrue(didCreate)
        XCTAssertEqual(service.createdRoutine?.title, "Empty dishwasher")
        XCTAssertEqual(service.createdRoutine?.weekdays, [2, 5])
        XCTAssertEqual(store.routines.first?.assignedTo, memberID)
    }

    func testCompletionAndReopenUseTheSelectedLocalDay() async {
        let service = FakeHouseholdRoutineService(routines: [dueRoutine])
        let store = HouseholdRoutineStore(service: service, calendar: calendar)
        await store.refresh(household: household, on: referenceDate)

        await store.toggleCompletion(for: dueRoutine)

        XCTAssertEqual(service.completedOccurrenceDate, "2026-10-29")
        XCTAssertNotNil(store.completion(for: dueRoutine))

        await store.toggleCompletion(for: dueRoutine)

        XCTAssertEqual(service.reopenedOccurrenceDate, "2026-10-29")
        XCTAssertNil(store.completion(for: dueRoutine))
    }

    func testPauseReplacesRoutineWithServerVersion() async {
        let service = FakeHouseholdRoutineService(routines: [dueRoutine])
        let store = HouseholdRoutineStore(service: service, calendar: calendar)
        await store.refresh(household: household, on: referenceDate)

        await store.setPaused(dueRoutine, paused: true)

        XCTAssertEqual(store.routines.first?.status, .paused)
        XCTAssertEqual(store.routines.first?.version, dueRoutine.version + 1)
    }

    func testUpdateNormalizesFieldsAndReplacesServerVersion() async {
        let service = FakeHouseholdRoutineService(routines: [dueRoutine])
        let store = HouseholdRoutineStore(service: service, calendar: calendar)
        await store.refresh(household: household, on: referenceDate)

        let didUpdate = await store.update(
            dueRoutine,
            with: HouseholdRoutineUpdate(
                title: "  Unload dishwasher  ",
                notes: "  Before breakfast  ",
                weekdays: [5, 2, 5],
                assignedTo: memberID
            )
        )

        XCTAssertTrue(didUpdate)
        XCTAssertEqual(service.updatedRoutine?.title, "Unload dishwasher")
        XCTAssertEqual(service.updatedRoutine?.notes, "Before breakfast")
        XCTAssertEqual(service.updatedRoutine?.weekdays, [2, 5])
        XCTAssertEqual(store.routines.first?.version, dueRoutine.version + 1)
    }

    func testLoadHistoryStoresAllReturnedCompletionsForRoutine() async {
        let completion = sampleCompletion
        let service = FakeHouseholdRoutineService(routines: [dueRoutine], completions: [completion])
        let store = HouseholdRoutineStore(service: service, calendar: calendar)
        await store.refresh(household: household, on: referenceDate)

        await store.loadHistory(for: dueRoutine)

        XCTAssertEqual(store.history(for: dueRoutine.id), [completion])
        XCTAssertEqual(service.historyRoutineID, dueRoutine.id)
        XCTAssertEqual(service.historyHouseholdID, householdID)
    }

    func testStaleUpdateRefreshesTheServerRoutine() async {
        let service = FakeHouseholdRoutineService(routines: [dueRoutine])
        let store = HouseholdRoutineStore(service: service, calendar: calendar)
        await store.refresh(household: household, on: referenceDate)

        var serverRoutine = dueRoutine
        serverRoutine.title = "Changed elsewhere"
        serverRoutine.version = 2
        service.routines = [serverRoutine]
        service.updateError = HouseholdRoutineServiceError.changedElsewhere

        let didUpdate = await store.update(
            dueRoutine,
            with: HouseholdRoutineUpdate(
                title: "My stale change",
                notes: "",
                weekdays: [5],
                assignedTo: nil
            )
        )

        XCTAssertFalse(didUpdate)
        XCTAssertEqual(store.routines.first?.title, "Changed elsewhere")
        XCTAssertEqual(store.routines.first?.version, 2)
    }

    func testSignedOutRefreshClearsRoutineData() async {
        let completion = sampleCompletion
        let service = FakeHouseholdRoutineService(routines: [dueRoutine], completions: [completion])
        let store = HouseholdRoutineStore(service: service, calendar: calendar)
        await store.refresh(household: household, on: referenceDate)
        await store.loadHistory(for: dueRoutine)

        await store.refresh(household: nil, on: referenceDate)

        XCTAssertTrue(store.routines.isEmpty)
        XCTAssertTrue(store.completions.isEmpty)
        XCTAssertTrue(store.completionHistoryByRoutineID.isEmpty)
    }

    private let memberID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    private let householdID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.firstWeekday = 1
        return calendar
    }

    private var referenceDate: Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 12))!
    }

    private var household: HouseholdSnapshot {
        HouseholdSnapshot(
            id: householdID,
            name: "Driscoll Home",
            currentUserID: memberID,
            memberships: [
                HouseholdMembership(
                    id: UUID(),
                    userID: memberID,
                    role: .owner,
                    status: .active,
                    joinedAt: Date(timeIntervalSince1970: 10),
                    displayName: "Mackenzie"
                )
            ],
            invitations: [],
            ownershipTransfer: nil
        )
    }

    private var dueRoutine: HouseholdRoutine {
        routine(id: "33333333-3333-3333-3333-333333333333", title: "Empty dishwasher", status: .active, weekdays: [5])
    }

    private var otherRoutine: HouseholdRoutine {
        routine(id: "44444444-4444-4444-4444-444444444444", title: "Water plants", status: .active, weekdays: [6])
    }

    private var pausedRoutine: HouseholdRoutine {
        routine(id: "55555555-5555-5555-5555-555555555555", title: "Take bins out", status: .paused, weekdays: [5])
    }

    private func routine(
        id: String,
        title: String,
        status: HouseholdRoutineStatus,
        weekdays: [Int]
    ) -> HouseholdRoutine {
        HouseholdRoutine(
            id: UUID(uuidString: id)!,
            householdID: householdID,
            title: title,
            notes: "",
            status: status,
            weekdays: weekdays,
            assignedTo: nil,
            createdBy: memberID,
            updatedBy: memberID,
            version: 1,
            createdAt: Date(timeIntervalSince1970: 100),
            updatedAt: Date(timeIntervalSince1970: 100),
            archivedAt: nil
        )
    }

    private var sampleCompletion: HouseholdRoutineCompletion {
        HouseholdRoutineCompletion(
            id: UUID(),
            routineID: dueRoutine.id,
            householdID: householdID,
            occurrenceDate: "2026-10-29",
            completedBy: memberID,
            completedAt: referenceDate
        )
    }
}

private final class FakeHouseholdRoutineService: HouseholdRoutineService, @unchecked Sendable {
    let isConfigured = true
    var routines: [HouseholdRoutine]
    var completions: [HouseholdRoutineCompletion]
    var fetchedHouseholdID: UUID?
    var createdRoutine: NewHouseholdRoutine?
    var updatedRoutine: HouseholdRoutineUpdate?
    var updateError: HouseholdRoutineServiceError?
    var completedOccurrenceDate: String?
    var reopenedOccurrenceDate: String?
    var historyRoutineID: UUID?
    var historyHouseholdID: UUID?

    init(
        routines: [HouseholdRoutine],
        completions: [HouseholdRoutineCompletion] = []
    ) {
        self.routines = routines
        self.completions = completions
    }

    func fetchHouseholdRoutines(householdID: UUID) async throws -> [HouseholdRoutine] {
        fetchedHouseholdID = householdID
        return routines
    }

    func fetchHouseholdRoutineCompletions(
        householdID: UUID,
        from occurrenceDate: String,
        through endOccurrenceDate: String
    ) async throws -> [HouseholdRoutineCompletion] {
        completions
    }

    func fetchHouseholdRoutineCompletionHistory(
        routineID: UUID,
        householdID: UUID
    ) async throws -> [HouseholdRoutineCompletion] {
        historyRoutineID = routineID
        historyHouseholdID = householdID
        return completions.filter { $0.routineID == routineID && $0.householdID == householdID }
    }

    func createHouseholdRoutine(_ routine: NewHouseholdRoutine) async throws -> HouseholdRoutine {
        createdRoutine = routine
        let created = HouseholdRoutine(
            id: UUID(),
            householdID: routine.householdID,
            title: routine.title,
            notes: routine.notes,
            status: .active,
            weekdays: routine.weekdays,
            assignedTo: routine.assignedTo,
            createdBy: UUID(),
            updatedBy: UUID(),
            version: 1,
            createdAt: Date(),
            updatedAt: Date(),
            archivedAt: nil
        )
        routines.insert(created, at: 0)
        return created
    }

    func updateHouseholdRoutine(
        _ routine: HouseholdRoutine,
        with update: HouseholdRoutineUpdate
    ) async throws -> HouseholdRoutine {
        if let updateError { throw updateError }
        updatedRoutine = update
        var updated = routine
        updated.title = update.title
        updated.notes = update.notes
        updated.weekdays = update.weekdays
        updated.assignedTo = update.assignedTo
        updated.version += 1
        if let index = routines.firstIndex(where: { $0.id == routine.id }) { routines[index] = updated }
        return updated
    }

    func setHouseholdRoutineStatus(
        _ routine: HouseholdRoutine,
        status: HouseholdRoutineStatus
    ) async throws -> HouseholdRoutine {
        var updated = routine
        updated.status = status
        updated.version += 1
        if let index = routines.firstIndex(where: { $0.id == routine.id }) { routines[index] = updated }
        return updated
    }

    func completeHouseholdRoutine(
        _ routine: HouseholdRoutine,
        occurrenceDate: String
    ) async throws -> HouseholdRoutineCompletion {
        completedOccurrenceDate = occurrenceDate
        let completion = HouseholdRoutineCompletion(
            id: UUID(),
            routineID: routine.id,
            householdID: routine.householdID,
            occurrenceDate: occurrenceDate,
            completedBy: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
            completedAt: Date()
        )
        completions.append(completion)
        return completion
    }

    func reopenHouseholdRoutine(_ routine: HouseholdRoutine, occurrenceDate: String) async throws {
        reopenedOccurrenceDate = occurrenceDate
        completions.removeAll { $0.routineID == routine.id && $0.occurrenceDate == occurrenceDate }
    }

    func archiveHouseholdRoutine(_ routine: HouseholdRoutine) async throws {
        routines.removeAll { $0.id == routine.id }
    }
}
