import XCTest
@testable import Tenora

final class ResurfacingEngineTests: XCTestCase {
    func testCaptureVisibilityPinsUntilMidnightAndPreservesDefaultInbox() {
        let createdAt = date(year: 2024, month: 9, day: 1, hour: 10)
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: createdAt))!
        var inbox = TenoraTask(title: "Default", createdAt: createdAt)
        var today = TenoraTask(title: "Today", createdAt: createdAt)
        engine.applyCaptureVisibility(.inbox, to: &inbox, calendar: calendar)
        engine.applyCaptureVisibility(.today, to: &today, calendar: calendar)

        XCTAssertEqual(inbox.status, .inbox)
        XCTAssertNil(inbox.keepInFrontUntil)
        XCTAssertEqual(inbox.nextSurfaceAt, date(year: 2024, month: 9, day: 1, hour: 14))
        XCTAssertTrue(today.isKeptInFront(at: midnight.addingTimeInterval(-1), calendar: calendar))
        XCTAssertFalse(today.isKeptInFront(at: midnight, calendar: calendar))
    }

    func testTomorrowUsesLocalNineAfterDaylightSavingChange() {
        var chicago = calendar
        chicago.timeZone = TimeZone(identifier: "America/Chicago")!
        let createdAt = chicago.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 12))!
        let tomorrow = chicago.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 9))!
        var idea = TenoraTask(title: "New idea", createdAt: createdAt)
        engine.applyCaptureVisibility(.tomorrow, to: &idea, calendar: chicago)

        XCTAssertEqual(idea.scheduledDate, tomorrow)
        XCTAssertEqual(idea.nextSurfaceAt, tomorrow)
        XCTAssertNil(idea.dueDate)
        XCTAssertFalse(idea.isScheduledReturnReady(at: tomorrow.addingTimeInterval(-1)))
        XCTAssertTrue(idea.isScheduledReturnReady(at: tomorrow))
    }

    func testNextWeekMeansSevenCalendarDaysAtLocalNineAcrossDaylightSaving() {
        var chicago = calendar
        chicago.timeZone = TimeZone(identifier: "America/Chicago")!
        let captured = chicago.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 18))!
        let expected = chicago.date(from: DateComponents(year: 2026, month: 3, day: 14, hour: 9))!

        XCTAssertEqual(engine.nextWeekReturnDate(after: captured, calendar: chicago), expected)
        XCTAssertEqual(chicago.dateComponents([.day], from: chicago.startOfDay(for: captured), to: chicago.startOfDay(for: expected)).day, 7)
    }

    func testChosenReturnDateUsesLocalNineAndRejectsTodayOrThePast() {
        var chicago = calendar
        chicago.timeZone = TimeZone(identifier: "America/Chicago")!
        let captured = chicago.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 22))!
        let chosen = chicago.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 17))!
        let expected = chicago.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 9))!
        var task = TenoraTask(title: "After DST", createdAt: captured)

        XCTAssertFalse(engine.schedule(&task, on: captured, after: captured, calendar: chicago))
        XCTAssertTrue(engine.schedule(&task, on: chosen, after: captured, calendar: chicago))
        XCTAssertEqual(task.scheduledDate, expected)
        XCTAssertEqual(task.nextSurfaceAt, expected)
        XCTAssertNil(task.dueDate)
    }

    func testChooseTomorrowClearsOldReturnConditionWithoutMovingDeadline() {
        let now = date(year: 2024, month: 9, day: 1, hour: 11)
        let due = date(year: 2024, month: 9, day: 3, hour: 12)
        let tomorrow = date(year: 2024, month: 9, day: 2, hour: 9)
        var task = TenoraTask(
            title: "Idea", createdAt: now, status: .waiting, dueDate: due,
            returnTrigger: .taskCompleted(taskID: UUID(), title: "Previous task"),
            keepInFrontUntil: tomorrow
        )

        engine.scheduleForTomorrow(&task, at: now, calendar: calendar)

        XCTAssertNil(task.returnTrigger)
        XCTAssertNil(task.keepInFrontUntil)
        XCTAssertEqual(task.dueDate, due)
        XCTAssertEqual(task.scheduledDate, tomorrow)
        XCTAssertTrue(task.isScheduledReturnReady(at: tomorrow))
    }

    func testDeliberateReturnStaysVisibleWhenBusyAndRespectsDismissal() {
        let now = date(year: 2024, month: 9, day: 1, hour: 14)
        let past = now.addingTimeInterval(-60)
        let suggestion = TenoraTask(title: "Unscheduled suggestion", createdAt: past, nextSurfaceAt: past)
        let ready = TenoraTask(title: "Return on time", createdAt: past, status: .scheduled, scheduledDate: past, nextSurfaceAt: past)
        let later = engine.postpone(ready, at: now, calendar: calendar)
        let context = TaskPriorityEngine.Context(now: now, availableMinutes: 0, calendar: calendar)

        XCTAssertEqual(engine.tasksForReview(from: [suggestion, ready], excluding: nil, context: context).map(\.id), [ready.id])
        XCTAssertTrue(engine.tasksForReview(from: [suggestion, ready], excluding: ready.id, context: context).isEmpty)
        XCTAssertTrue(engine.tasksForReview(from: [suggestion, later], excluding: nil, context: context).isEmpty)
    }

    private let engine = ResurfacingEngine()
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    func testNewUndatedTaskInitiallyReturnsFourHoursLater() {
        let createdAt = date(year: 2024, month: 9, day: 1, hour: 10)
        let task = TenoraTask(title: "Remember me", createdAt: createdAt)

        let result = engine.initialSurfaceDate(for: task, calendar: calendar)

        XCTAssertEqual(result, date(year: 2024, month: 9, day: 1, hour: 14))
    }

    func testLateTaskInitiallyReturnsNextMorning() {
        let createdAt = date(year: 2024, month: 9, day: 1, hour: 18)
        let task = TenoraTask(title: "Remember me", createdAt: createdAt)

        let result = engine.initialSurfaceDate(for: task, calendar: calendar)

        XCTAssertEqual(result, date(year: 2024, month: 9, day: 2, hour: 9))
    }

    func testFirstPostponeReturnsInThreeHoursAndTracksDismissal() {
        let now = date(year: 2024, month: 9, day: 1, hour: 10)
        let task = TenoraTask(title: "Call insurance", createdAt: now)

        let result = engine.postpone(task, at: now, calendar: calendar)

        XCTAssertEqual(result.nextSurfaceAt, date(year: 2024, month: 9, day: 1, hour: 13))
        XCTAssertEqual(result.lastSurfacedAt, now)
        XCTAssertEqual(result.surfaceCount, 1)
        XCTAssertEqual(result.snoozeCount, 1)
    }

    func testSecondPostponeReturnsAtSevenPM() {
        let now = date(year: 2024, month: 9, day: 1, hour: 14)
        let task = TenoraTask(title: "Call insurance", createdAt: now, snoozeCount: 1)

        let result = engine.postpone(task, at: now, calendar: calendar)

        XCTAssertEqual(result.nextSurfaceAt, date(year: 2024, month: 9, day: 1, hour: 19))
    }

    func testOnlyDueUnresolvedTasksAreReturnedForResurfacing() {
        let now = date(year: 2024, month: 9, day: 1, hour: 14)
        let due = TenoraTask(title: "Due", createdAt: now, nextSurfaceAt: now.addingTimeInterval(-1))
        let later = TenoraTask(title: "Later", createdAt: now, nextSurfaceAt: now.addingTimeInterval(60))
        let complete = TenoraTask(title: "Complete", createdAt: now, status: .completed, nextSurfaceAt: now.addingTimeInterval(-1))

        let result = engine.tasksToSurface(from: [due, later, complete], at: now)

        XCTAssertEqual(result.map(\.id), [due.id])
    }

    private func date(year: Int, month: Int, day: Int, hour: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }
}
