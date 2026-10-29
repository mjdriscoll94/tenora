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
}

private final class FakeHouseholdTaskService: HouseholdTaskService, @unchecked Sendable {
    let isConfigured = true
    var tasks: [HouseholdTask]
    var fetchedHouseholdID: UUID?
    var createdTask: NewHouseholdTask?
    var archivedTaskID: UUID?

    init(tasks: [HouseholdTask]) {
        self.tasks = tasks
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

    func archiveHouseholdTask(_ task: HouseholdTask) async throws {
        archivedTaskID = task.id
        tasks.removeAll { $0.id == task.id }
    }
}
