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
        let service = FakeHouseholdTaskService(tasks: [sampleTask])
        let store = HouseholdTaskStore(service: service)
        await store.refresh(household: household)

        await store.refresh(household: nil)

        XCTAssertTrue(store.tasks.isEmpty)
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

    private let memberID = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
    private let householdID = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")!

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

    init(
        tasks: [HouseholdTask],
        events: [HouseholdTaskEvent] = [],
        comments: [HouseholdTaskComment] = []
    ) {
        self.tasks = tasks
        self.events = events
        self.comments = comments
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
}
