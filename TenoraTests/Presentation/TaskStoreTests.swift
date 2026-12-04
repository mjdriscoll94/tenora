import XCTest
@testable import Tenora

@MainActor
final class TaskStoreTests: XCTestCase {
    func testShortcutCaptureSavesOptionalNotesAndTodayPin() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 12))!
        let midnight = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4))!
        let repository = MemoryTasks(tasks: [])
        let store = TaskStore(repository: repository, clock: FixedClock(now: now), calendar: calendar)

        let quickCapture = AddTenoraTaskIntent()
        quickCapture.title = "Quick thought"
        _ = try await quickCapture.perform(using: store)

        let detailedCapture = AddTenoraTaskIntent()
        detailedCapture.title = "Call the library"
        detailedCapture.notes = "Ask about renewals\nHave the card ready"
        detailedCapture.keepInFrontToday = true
        _ = try await detailedCapture.perform(using: store)

        let inboxCapture = AddTenoraTaskIntent()
        inboxCapture.title = "Find a book"
        inboxCapture.notes = "Check the reading list"
        inboxCapture.keepInFrontToday = false
        _ = try await inboxCapture.perform(using: store)

        XCTAssertEqual(repository.tasks.count, 3)
        XCTAssertTrue(repository.tasks.allSatisfy { $0.status == .inbox && $0.source == .shortcut })

        let quick = try XCTUnwrap(repository.tasks.first { $0.title == quickCapture.title })
        XCTAssertEqual(quick.notes, "")
        XCTAssertNil(quick.keepInFrontUntil)

        let detailed = try XCTUnwrap(repository.tasks.first { $0.title == detailedCapture.title })
        XCTAssertEqual(detailed.notes, detailedCapture.notes)
        XCTAssertEqual(detailed.keepInFrontUntil, midnight)
        XCTAssertTrue(detailed.isKeptInFront(at: now))
        XCTAssertFalse(detailed.isKeptInFront(at: midnight))
        XCTAssertNil(detailed.dueDate)
        XCTAssertNil(detailed.scheduledDate)

        let inbox = try XCTUnwrap(repository.tasks.first { $0.title == inboxCapture.title })
        XCTAssertEqual(inbox.notes, inboxCapture.notes)
        XCTAssertNil(inbox.keepInFrontUntil)
    }

    func testCaptureVisibilityPersistsAcrossReloadAndShortcutsKeepTheirDefault() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 12))!
        let tomorrow = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 9))!
        let pickedDay = calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 16))!
        let pickedReturn = calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 9))!
        let repository = MemoryTasks(tasks: [])
        let store = TaskStore(repository: repository, clock: FixedClock(now: now), calendar: calendar)

        let ideaSaved = await store.createTask(title: "  Family project idea ", visibility: .tomorrow)
        let shortcutSaved = await store.createTask(title: "Quick thought", source: .shortcut)
        let datedSaved = await store.createTask(title: "Renew library card", scheduledReturnDay: pickedDay)
        XCTAssertTrue(ideaSaved)
        XCTAssertTrue(shortcutSaved)
        XCTAssertTrue(datedSaved)

        let reopened = TaskStore(repository: repository, clock: FixedClock(now: pickedReturn), calendar: calendar)
        await reopened.load()
        let scheduled = try XCTUnwrap(reopened.tasks.first { $0.title == "Family project idea" })
        XCTAssertEqual(reopened.resurfacedTasks.map(\.id).contains(scheduled.id), true)
        XCTAssertEqual(scheduled.nextSurfaceAt, tomorrow)
        let shortcut = try XCTUnwrap(reopened.tasks.first { $0.source == .shortcut })
        XCTAssertNil(shortcut.scheduledDate)
        XCTAssertEqual(shortcut.status, .inbox)
        let dated = try XCTUnwrap(reopened.tasks.first { $0.title == "Renew library card" })
        XCTAssertEqual(dated.scheduledDate, pickedReturn)
        XCTAssertEqual(dated.nextSurfaceAt, pickedReturn)
        XCTAssertNil(dated.dueDate)
        XCTAssertTrue(reopened.resurfacedTasks.contains { $0.id == dated.id })
    }

    func testShortcutCaptureThrowsWhenTheTaskCannotBeSaved() async {
        let repository = MemoryTasks(tasks: [])
        repository.failSave = true
        let store = TaskStore(repository: repository)
        let capture = AddTenoraTaskIntent()
        capture.title = "Capture should fail"

        do {
            _ = try await capture.perform(using: store)
            XCTFail("A failed save must not return a shortcut confirmation.")
        } catch AddTenoraTaskIntent.CaptureError.couldNotSave {
            XCTAssertTrue(repository.tasks.isEmpty)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testCaptureRejectsChosenTodayWithoutSaving() async {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 12))!
        let repository = MemoryTasks(tasks: [])
        let store = TaskStore(repository: repository, clock: FixedClock(now: now), calendar: calendar)

        let saved = await store.createTask(title: "Too soon", scheduledReturnDay: now)

        XCTAssertFalse(saved)
        XCTAssertTrue(repository.tasks.isEmpty)
        XCTAssertEqual(store.errorMessage, "Choose tomorrow or a later date to bring this task back.")
    }

    func testCompletingTaskImmediatelyReleasesDependentTask() async {
        let previous = UserDefaults.standard.string(forKey: "focusedTask")
        defer { UserDefaults.standard.set(previous, forKey: "focusedTask") }
        let first = TenoraTask(title: "Draft")
        let second = TenoraTask(title: "Send", status: .waiting,
                                returnTrigger: .taskCompleted(taskID: first.id, title: first.title))
        let repository = MemoryTasks(tasks: [first, second])
        let store = TaskStore(repository: repository)
        await store.load()
        let completed = await store.complete(first)
        XCTAssertTrue(completed)
        let released = store.tasks.first { $0.id == second.id }
        XCTAssertEqual(released?.status, .inbox)
        XCTAssertNil(released?.returnTrigger)
        XCTAssertNotNil(released?.nextSurfaceAt)
    }

    func testJustStartPersistsAndDoneForNowReturnsWithoutPenalty() async {
        let previous = UserDefaults.standard.string(forKey: "focusedTask")
        defer { UserDefaults.standard.set(previous, forKey: "focusedTask") }
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let task = TenoraTask(title: "Taxes", dueDate: now.addingTimeInterval(86_400))
        let repository = MemoryTasks(tasks: [task])
        let store = TaskStore(repository: repository, clock: FixedClock(now: now))
        await store.load()
        let began = await store.beginJustStart(task.id, nextStep: "  Find the folder  ", durationSeconds: 180)
        XCTAssertTrue(began)
        XCTAssertEqual(store.activeJustStartTask?.nextStep, "Find the folder")
        XCTAssertEqual(store.activeJustStartTask?.justStartEndsAt, now.addingTimeInterval(180))

        let reopened = TaskStore(repository: repository, clock: FixedClock(now: now.addingTimeInterval(200)))
        await reopened.load()
        XCTAssertEqual(reopened.activeJustStartTask?.id, task.id)
        let stopped = await reopened.finishJustStart(task.id, keepGoing: false)
        XCTAssertTrue(stopped)
        XCTAssertNil(reopened.focusedTaskID)
        XCTAssertNil(reopened.tasks.first?.justStartEndsAt)
        XCTAssertEqual(reopened.tasks.first?.status, .inbox)
        XCTAssertEqual(reopened.tasks.first?.snoozeCount, 0)
        XCTAssertEqual(reopened.tasks.first?.nextSurfaceAt, now.addingTimeInterval(200 + 4 * 3600))
        XCTAssertEqual(reopened.tasks.first?.dueDate, task.dueDate)
    }

    func testKeepGoingRemovesTimerAndKeepsFocus() async {
        let previous = UserDefaults.standard.string(forKey: "focusedTask")
        defer { UserDefaults.standard.set(previous, forKey: "focusedTask") }
        let now = Date()
        let task = TenoraTask(title: "Draft")
        let repository = MemoryTasks(tasks: [task])
        let store = TaskStore(repository: repository, clock: FixedClock(now: now))
        await store.load()
        let began = await store.beginJustStart(task.id, nextStep: "Open the draft", durationSeconds: 1)
        XCTAssertTrue(began)
        let continued = await store.finishJustStart(task.id, keepGoing: true)
        XCTAssertTrue(continued)
        XCTAssertEqual(store.currentTask?.id, task.id)
        XCTAssertEqual(store.currentTask?.status, .active)
        XCTAssertNil(store.currentTask?.justStartEndsAt)
    }

    func testJustStartNotificationActionsUseTheSameSessionDecisions() async {
        let previous = UserDefaults.standard.string(forKey: "focusedTask")
        defer { UserDefaults.standard.set(previous, forKey: "focusedTask") }
        let task = TenoraTask(title: "Start", nextStep: "Open it", justStartBeganAt: Date(), justStartDurationSeconds: 180)
        let repository = MemoryTasks(tasks: [task])
        let store = TaskStore(repository: repository)
        let keptGoing = await store.notificationAction(id: task.id, action: "KEEP_GOING")
        XCTAssertTrue(keptGoing)
        XCTAssertEqual(store.currentTask?.id, task.id)
        XCTAssertNil(store.currentTask?.justStartEndsAt)

        let second = TenoraTask(title: "Stop", nextStep: "One line", justStartBeganAt: Date(), justStartDurationSeconds: 180)
        repository.tasks = [second]
        let stopped = await store.notificationAction(id: second.id, action: "DONE_FOR_NOW")
        XCTAssertTrue(stopped)
        XCTAssertNil(store.focusedTaskID)
        XCTAssertEqual(store.tasks.first?.status, .inbox)
        XCTAssertEqual(store.tasks.first?.snoozeCount, 0)
    }

    func testInvalidOrFailedJustStartDoesNotReplaceFocus() async {
        let previous = UserDefaults.standard.string(forKey: "focusedTask")
        defer { UserDefaults.standard.set(previous, forKey: "focusedTask") }
        let first = TenoraTask(title: "Current")
        let second = TenoraTask(title: "Next")
        let repository = MemoryTasks(tasks: [first, second])
        let store = TaskStore(repository: repository)
        await store.load()
        await store.start(first)
        let invalid = await store.beginJustStart(second.id, nextStep: "  ", durationSeconds: 180)
        XCTAssertFalse(invalid)
        repository.failSave = true
        let failed = await store.beginJustStart(second.id, nextStep: "Open it", durationSeconds: 180)
        XCTAssertFalse(failed)
        XCTAssertEqual(store.focusedTaskID, first.id)
        XCTAssertNil(repository.tasks.first(where: { $0.id == second.id })?.justStartEndsAt)
    }

    func testHoldSurvivesReloadAndResumeClearsReturnTime() async {
        let previous = UserDefaults.standard.string(forKey: "focusedTask")
        defer { UserDefaults.standard.set(previous, forKey: "focusedTask") }
        let task = TenoraTask(title: "Slides", dueDate: Date())
        let repository = MemoryTasks(tasks: [task])
        let store = TaskStore(repository: repository)
        await store.load()
        await store.start(task)
        let returnAt = Date().addingTimeInterval(3600)
        let held = await store.hold(task.id, nextStep: "  Find image  ", reason: "Meeting", returnAt: returnAt)
        XCTAssertTrue(held)
        XCTAssertNil(store.focusedTaskID)
        let reopened = TaskStore(repository: repository)
        await reopened.load()
        let resume = try! XCTUnwrap(reopened.resumeTask)
        XCTAssertEqual(resume.nextStep, "Find image")
        XCTAssertEqual(resume.holdReason, "Meeting")
        XCTAssertEqual(resume.nextSurfaceAt, returnAt)
        await reopened.start(resume)
        XCTAssertEqual(reopened.currentTask?.id, task.id)
        XCTAssertNil(reopened.currentTask?.scheduledDate)
        XCTAssertNil(reopened.currentTask?.nextSurfaceAt)
        XCTAssertEqual(reopened.currentTask?.dueDate, task.dueDate)
        await reopened.complete(resume)
        XCTAssertNil(reopened.resumeTask)
    }

    func testFailedHoldRetainsCurrentTask() async {
        let previous = UserDefaults.standard.string(forKey: "focusedTask")
        defer { UserDefaults.standard.set(previous, forKey: "focusedTask") }
        let task = TenoraTask(title: "Focus")
        let repository = MemoryTasks(tasks: [task])
        let store = TaskStore(repository: repository)
        await store.load()
        await store.start(task)
        repository.failSave = true
        let held = await store.hold(task.id, nextStep: "Next", reason: "", returnAt: nil)
        XCTAssertFalse(held)
        XCTAssertEqual(store.currentTask?.id, task.id)
        XCTAssertNil(store.currentTask?.heldAt)
    }
    func testStartPinsAndLaterReleasesPersistedTask() async {
        let defaults = UserDefaults.standard
        let previous = defaults.string(forKey: "focusedTask")
        defer { defaults.set(previous, forKey: "focusedTask") }
        let now = Date()
        let task = TenoraTask(title: "Focus", createdAt: now)
        let repository = MemoryTasks(tasks: [task])
        let store = TaskStore(repository: repository)
        await store.load()
        await store.start(task)
        XCTAssertEqual(store.focusedTaskID, task.id)
        XCTAssertEqual(repository.tasks.first?.status, .active)
        await store.postpone(task)
        XCTAssertNil(store.focusedTaskID)
        XCTAssertEqual(repository.tasks.first?.snoozeCount, 1)
        XCTAssertGreaterThan(repository.tasks.first!.nextSurfaceAt!, now)
    }

    func testNotificationCompletionPersistsAndCannotBeReopenedByLater() async {
        let task = TenoraTask(title: "Done", createdAt: Date())
        let repository = MemoryTasks(tasks: [task])
        let store = TaskStore(repository: repository)
        let done = await store.notificationAction(id: task.id, action: "DONE")
        XCTAssertTrue(done)
        let later = await store.notificationAction(id: task.id, action: "LATER")
        XCTAssertTrue(later)
        XCTAssertEqual(repository.tasks.first?.status, .completed)
        XCTAssertNil(repository.tasks.first?.nextSurfaceAt)
    }

    func testTomorrowNotificationStopsKeepingTaskInFrontToday() async {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let task = TenoraTask(title: "Tomorrow", createdAt: now, keepInFrontUntil: now.addingTimeInterval(86_400))
        let repository = MemoryTasks(tasks: [task])
        let store = TaskStore(repository: repository, clock: FixedClock(now: now))

        let saved = await store.notificationAction(id: task.id, action: "TOMORROW")

        XCTAssertTrue(saved)
        XCTAssertNil(store.tasks.first?.keepInFrontUntil)
        XCTAssertEqual(store.tasks.first?.status, .scheduled)
    }

    func testFailedStartDoesNotKeepFocus() async {
        let defaults = UserDefaults.standard
        let previous = defaults.string(forKey: "focusedTask")
        defaults.removeObject(forKey: "focusedTask")
        defer { defaults.set(previous, forKey: "focusedTask") }
        let task = TenoraTask(title: "Retry", createdAt: Date())
        let repository = MemoryTasks(tasks: [task])
        repository.failSave = true
        let store = TaskStore(repository: repository)
        await store.load()
        await store.start(task)
        XCTAssertNil(store.focusedTaskID)
        XCTAssertNotNil(store.errorMessage)
        XCTAssertEqual(repository.tasks.first?.status, .inbox)
    }

    func testKeepInFrontPersistsForTodayAndCanBeRemoved() async {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let task = TenoraTask(title: "Bring paperwork", createdAt: now)
        let repository = MemoryTasks(tasks: [task])
        let store = TaskStore(repository: repository, clock: FixedClock(now: now), calendar: calendar)
        await store.load()

        let kept = await store.setKeepInFrontToday(true, for: task.id)
        XCTAssertTrue(kept)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        XCTAssertEqual(store.tasks.first?.keepInFrontUntil, tomorrow)
        XCTAssertEqual(store.keptInFrontTasks.map(\.id), [task.id])

        let removed = await store.setKeepInFrontToday(false, for: task.id)
        XCTAssertTrue(removed)
        XCTAssertNil(store.tasks.first?.keepInFrontUntil)
        XCTAssertTrue(store.keptInFrontTasks.isEmpty)
    }

    func testRecoveryUsesCurrentFocusBeforeMoreRecentlyHeldTask() async {
        let previous = UserDefaults.standard.string(forKey: "focusedTask")
        defer { UserDefaults.standard.set(previous, forKey: "focusedTask") }
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let focused = TenoraTask(title: "Current", lastWorkedAt: now.addingTimeInterval(-300))
        let held = TenoraTask(title: "Recently held", heldAt: now)
        let repository = MemoryTasks(tasks: [focused, held])
        let store = TaskStore(repository: repository, clock: FixedClock(now: now))
        await store.load()

        let started = await store.start(focused)
        XCTAssertTrue(started)
        XCTAssertEqual(store.recoveryTask?.id, focused.id)
    }

    func testRecoveryUsesMostRecentIntentionalThreadWithoutFocus() async {
        let previous = UserDefaults.standard.string(forKey: "focusedTask")
        UserDefaults.standard.removeObject(forKey: "focusedTask")
        defer { UserDefaults.standard.set(previous, forKey: "focusedTask") }
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let older = TenoraTask(title: "Older", lastWorkedAt: now.addingTimeInterval(-600))
        let newer = TenoraTask(title: "Newer", heldAt: now.addingTimeInterval(-60))
        let store = TaskStore(repository: MemoryTasks(tasks: [older, newer]), clock: FixedClock(now: now))
        await store.load()

        XCTAssertEqual(store.recoveryTask?.id, newer.id)
    }

    func testRecoveryCountsItemsThatBecameRelevantWhileAwayOncePerTask() async {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let since = now.addingTimeInterval(-3600)
        let becameRelevant = TenoraTask(
            title: "Relevant",
            dueDate: now.addingTimeInterval(-120),
            nextSurfaceAt: now.addingTimeInterval(-60)
        )
        let future = TenoraTask(title: "Future", dueDate: now.addingTimeInterval(3600))
        let completed = TenoraTask(title: "Done", status: .completed, dueDate: now.addingTimeInterval(-120))
        let store = TaskStore(repository: MemoryTasks(tasks: [becameRelevant, future, completed]), clock: FixedClock(now: now))
        await store.load()

        XCTAssertEqual(store.relevantItemCount(since: since), 1)
    }

    func testDeleteAllClearsTasksAndFocus() async {
        let previous = UserDefaults.standard.string(forKey: "focusedTask")
        defer { UserDefaults.standard.set(previous, forKey: "focusedTask") }
        let task = TenoraTask(title: "Private task")
        let repository = MemoryTasks(tasks: [task])
        let store = TaskStore(repository: repository)
        await store.load()
        _ = await store.start(task)

        let deleted = await store.deleteAll()
        XCTAssertTrue(deleted)
        XCTAssertTrue(store.tasks.isEmpty)
        XCTAssertTrue(repository.tasks.isEmpty)
        XCTAssertNil(store.focusedTaskID)
    }
}

@MainActor
private final class MemoryTasks: TaskRepository {
    var tasks: [TenoraTask]
    var failSave = false
    init(tasks: [TenoraTask]) { self.tasks = tasks }
    func fetchTasks() async throws -> [TenoraTask] { tasks }
    func save(_ task: TenoraTask) async throws {
        if failSave { throw NSError(domain: "Test", code: 1) }
        tasks.removeAll { $0.id == task.id }
        tasks.append(task)
    }
    func delete(id: UUID) async throws { tasks.removeAll { $0.id == id } }
    func deleteAll() async throws { tasks = [] }
}

private struct FixedClock: TenoraClock {
    let now: Date
}
