import SwiftData
import XCTest
@testable import Tenora

@MainActor
final class HabitStoreTests: XCTestCase {
    private var containers: [ModelContainer] = []

    private func makeStore() throws -> (ModelContainer, HabitStore) {
        let container = try ModelContainer(
            for: StoredTask.self, StoredHabit.self, StoredHabitCompletion.self, StoredPlayerProgress.self, StoredGameUnlock.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        containers.append(container)
        let repository = SwiftDataHabitRepository(modelContext: container.mainContext)
        return (container, HabitStore(
            habitRepository: repository,
            completionRepository: repository,
            progressRepository: repository,
            retainedRepository: repository
        ))
    }

    func testHabitAndCheckInPersistAcrossStoreReload() async throws {
        let (container, store) = try makeStore()
        let habit = Habit(name: "Read", difficulty: .standard)
        let saved = await store.save(habit)
        let completed = await store.toggleCompletion(habit)
        XCTAssertTrue(saved)
        XCTAssertTrue(completed)
        XCTAssertEqual(store.progress.totalCompletions, 1)

        let repository = SwiftDataHabitRepository(modelContext: container.mainContext)
        let reopened = HabitStore(
            habitRepository: repository,
            completionRepository: repository,
            progressRepository: repository,
            retainedRepository: repository
        )
        await reopened.load()
        XCTAssertEqual(reopened.habits.map(\.name), ["Read"])
        XCTAssertEqual(reopened.completions.count, 1)
        XCTAssertEqual(reopened.progress.totalCompletions, 1)
        XCTAssertTrue(reopened.isCompleted(habit))
    }

    func testUndoCompletionRecalculatesTrackingSummary() async throws {
        let (_, store) = try makeStore()
        let habit = Habit(name: "Walk", difficulty: .easy)
        let saved = await store.save(habit)
        let completed = await store.toggleCompletion(habit)
        XCTAssertTrue(saved)
        XCTAssertTrue(completed)
        let undone = await store.toggleCompletion(habit)
        XCTAssertTrue(undone)
        XCTAssertEqual(store.progress.totalCompletions, 0)
        XCTAssertFalse(store.isCompleted(habit))
    }

    func testDeletingHabitRemovesItsHistoryAndRefreshesWidgetWithoutAffectingOtherHabits() async throws {
        let (container, store) = try makeStore()
        let yesterday = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: Date()))
        let removed = Habit(name: "Read", createdAt: yesterday)
        let retained = Habit(name: "Walk", createdAt: yesterday)
        for habit in [removed, retained] {
            let saved = await store.save(habit)
            let completed = await store.toggleCompletion(habit)
            XCTAssertTrue(saved)
            XCTAssertTrue(completed)
        }
        let pastCheckIn = await store.toggleCompletion(removed, on: yesterday)
        XCTAssertTrue(pastCheckIn)
        var publishedSnapshot: HabitWidgetSnapshot?
        store.didChange = { publishedSnapshot = store.widgetSnapshot }

        let deleted = await store.delete(removed)

        XCTAssertTrue(deleted)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.habits.map(\.id), [retained.id])
        XCTAssertEqual(store.completions.map(\.habitID), [retained.id])
        XCTAssertEqual(store.progress.totalCompletions, 1)
        XCTAssertEqual(publishedSnapshot?.habits.map(\.id), [retained.id])
        let reopened = SwiftDataHabitRepository(modelContext: container.mainContext)
        XCTAssertEqual(try reopened.fetchHabits().map(\.id), [retained.id])
        XCTAssertEqual(try reopened.fetchHabitCompletions().map(\.habitID), [retained.id])
    }

    func testFailedHabitDeletionPreservesHabitAndCheckInHistory() async throws {
        let (container, store) = try makeStore()
        let habit = Habit(name: "Keep my history")
        let saved = await store.save(habit)
        let completed = await store.toggleCompletion(habit)
        XCTAssertTrue(saved)
        XCTAssertTrue(completed)
        let directory = FileManager.default.temporaryDirectory.appending(path: "HabitDeleteRollback-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        // File-backed outboxes cannot join a SwiftData transaction and must reject staging.
        let outbox = try FileMutationOutbox(directory: directory)
        let repository = SwiftDataHabitRepository(modelContext: container.mainContext, outbox: outbox)
        let failingStore = HabitStore(habitRepository: repository, completionRepository: repository, progressRepository: repository)

        let deleted = await failingStore.delete(habit)

        XCTAssertFalse(deleted)
        XCTAssertEqual(failingStore.errorMessage, "Tenora couldn't delete that habit.")
        XCTAssertEqual(try repository.fetchHabits().map(\.id), [habit.id])
        XCTAssertEqual(try repository.fetchHabitCompletions().map(\.habitID), [habit.id])
    }

    func testPreviousDayCheckInIsStoredOnSelectedDate() async throws {
        let (container, store) = try makeStore()
        let calendar = Calendar.autoupdatingCurrent
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: Date()))
        let createdAt = try XCTUnwrap(calendar.date(byAdding: .day, value: -3, to: Date()))
        let habit = Habit(name: "Stretch", createdAt: createdAt)

        let saved = await store.save(habit)
        let checkedIn = await store.toggleCompletion(habit, on: yesterday)
        XCTAssertTrue(saved)
        XCTAssertTrue(checkedIn)
        XCTAssertTrue(store.isCompleted(habit, on: yesterday))
        XCTAssertFalse(store.isCompleted(habit))

        let repository = SwiftDataHabitRepository(modelContext: container.mainContext)
        let reopened = HabitStore(
            habitRepository: repository,
            completionRepository: repository,
            progressRepository: repository,
            retainedRepository: repository
        )
        await reopened.load()
        XCTAssertTrue(reopened.isCompleted(habit, on: yesterday))
        XCTAssertFalse(reopened.isCompleted(habit))
    }

    func testBrowsingFutureDatesCannotRecordAnEarlyCheckIn() async throws {
        let (_, store) = try makeStore()
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: Date()))
        let habit = Habit(name: "Read")
        let saved = await store.save(habit)
        XCTAssertTrue(saved)
        XCTAssertEqual(store.scheduledHabits(on: tomorrow).map(\.id), [habit.id])

        let completed = await store.toggleCompletion(habit, on: tomorrow)

        XCTAssertFalse(completed)
        XCTAssertTrue(store.completions.isEmpty)
        XCTAssertEqual(store.errorMessage, "Check-ins are available for today and past days.")
    }

    func testLoadingPracticalTrackerPreservesRetiredGameProgress() async throws {
        let (container, store) = try makeStore()
        let legacy = PlayerProgress(
            totalXP: 3_200,
            level: 24,
            xpIntoLevel: 80,
            xpForNextLevel: 250,
            totalCompletions: 99,
            currentMomentum: 12,
            longestMomentum: 20,
            perfectDays: 30
        )
        container.mainContext.insert(StoredPlayerProgress(progress: legacy))
        try container.mainContext.save()

        await store.load()

        XCTAssertEqual(store.progress.totalXP, legacy.totalXP)
        XCTAssertEqual(store.progress.level, legacy.level)
        XCTAssertEqual(store.progress.xpIntoLevel, legacy.xpIntoLevel)
        XCTAssertEqual(store.progress.xpForNextLevel, legacy.xpForNextLevel)
        let persisted = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<StoredPlayerProgress>()).first)
        XCTAssertEqual(persisted.totalXP, legacy.totalXP)
        XCTAssertEqual(persisted.level, legacy.level)
    }
}
