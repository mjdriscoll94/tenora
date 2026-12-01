import XCTest
@testable import Tenora

final class WidgetSnapshotTests: XCTestCase {
    func testCachedScheduleReturnsOnTimeButNeverShowsCompletedWork() {
        let calendar = Calendar.current
        let now = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: Date())!
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        let returnAt = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow)!
        let task = TenoraTask(title: "Idea", createdAt: now, status: .scheduled, scheduledDate: returnAt, nextSurfaceAt: returnAt)
        var done = task
        done.complete(at: now)
        let snapshot = WidgetSnapshot(updatedAt: now, tasks: [task], events: [], calendarKnown: true, startHour: 8, endHour: 18)
        let completed = WidgetSnapshot(updatedAt: now, tasks: [done], events: [], calendarKnown: false, startHour: 8, endHour: 18)

        XCTAssertFalse(snapshot.isFresh(at: returnAt))
        XCTAssertNil(snapshot.recommendation(at: returnAt.addingTimeInterval(-1)))
        XCTAssertEqual(snapshot.recommendation(at: returnAt)?.id, task.id)
        XCTAssertTrue(snapshot.visibilityTransitionDates(after: now).contains(returnAt))
        XCTAssertFalse(completed.visibilityTransitionDates(after: now).contains(returnAt))
        XCTAssertNil(snapshot.recommendation(at: now.addingTimeInterval(48 * 3600)))
        XCTAssertNil(completed.recommendation(at: returnAt))
    }

    func testChosenDateReturnAppearsWhenDueWithoutCalendarAvailability() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        let returnAt = calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 9))!
        let task = TenoraTask(
            title: "Renew library card",
            createdAt: calendar.date(byAdding: .day, value: -7, to: returnAt)!,
            status: .scheduled,
            scheduledDate: returnAt,
            nextSurfaceAt: returnAt
        )
        let snapshot = WidgetSnapshot(
            updatedAt: returnAt.addingTimeInterval(-3600),
            tasks: [task],
            events: [],
            calendarKnown: false,
            startHour: 8,
            endHour: 18
        )

        XCTAssertNil(snapshot.recommendation(at: returnAt.addingTimeInterval(-1)))
        XCTAssertEqual(snapshot.recommendation(at: returnAt)?.id, task.id)
    }

    func testSevenDayReturnSurvivesBaseSnapshotUntilBoundedReturnWindow() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        let capturedAt = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 8))!
        let returnAt = calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 9))!
        let task = TenoraTask(
            title: "Renew library card",
            createdAt: capturedAt,
            status: .scheduled,
            scheduledDate: returnAt,
            nextSurfaceAt: returnAt
        )
        let snapshot = WidgetSnapshot(
            updatedAt: capturedAt,
            tasks: [task],
            events: [],
            calendarKnown: true,
            startHour: 8,
            endHour: 18
        )

        XCTAssertNil(snapshot.recommendation(at: returnAt.addingTimeInterval(-1)))
        XCTAssertTrue(snapshot.visibilityTransitionDates(after: capturedAt).contains(returnAt))
        XCTAssertEqual(snapshot.recommendation(at: returnAt)?.id, task.id)
        XCTAssertNil(snapshot.recommendation(at: returnAt.addingTimeInterval(24 * 3600)))
    }

    func testStaleSnapshotDoesNotReviveCalendarPinsOrOrdinaryTasks() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        let capturedAt = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 8))!
        let aWeekLater = calendar.date(byAdding: .day, value: 7, to: capturedAt)!
        let pin = TenoraTask(
            title: "Old pin",
            createdAt: capturedAt,
            keepInFrontUntil: calendar.date(byAdding: .day, value: 8, to: capturedAt)
        )
        let ordinary = TenoraTask(
            title: "Old recommendation",
            createdAt: capturedAt,
            dueDate: aWeekLater,
            priority: .critical
        )
        let event = CalendarEvent(
            externalIdentifier: "stale-event",
            title: "Old calendar data",
            startDate: aWeekLater.addingTimeInterval(-600),
            endDate: aWeekLater.addingTimeInterval(1800),
            isAllDay: false,
            calendarName: "Private"
        )
        let snapshot = WidgetSnapshot(
            updatedAt: capturedAt,
            tasks: [pin, ordinary],
            events: [event],
            calendarKnown: true,
            startHour: 8,
            endHour: 18
        )

        XCTAssertFalse(snapshot.isFresh(at: aWeekLater))
        XCTAssertNil(snapshot.recommendation(at: aWeekLater))
    }

    func testUpdatedOrDeletedReturnReplacesRetainedEligibility() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        let capturedAt = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 8))!
        let originalReturn = calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 9))!
        let movedReturn = calendar.date(byAdding: .day, value: 1, to: originalReturn)!
        var task = TenoraTask(
            title: "Renew library card",
            createdAt: capturedAt,
            status: .scheduled,
            scheduledDate: originalReturn,
            nextSurfaceAt: originalReturn
        )
        let original = WidgetSnapshot(
            updatedAt: capturedAt,
            tasks: [task],
            events: [],
            calendarKnown: false,
            startHour: 8,
            endHour: 18
        )
        XCTAssertEqual(original.recommendation(at: originalReturn)?.id, task.id)

        task.scheduledDate = movedReturn
        task.nextSurfaceAt = movedReturn
        let moved = WidgetSnapshot(
            updatedAt: capturedAt.addingTimeInterval(3600),
            tasks: [task],
            events: [],
            calendarKnown: false,
            startHour: 8,
            endHour: 18
        )
        XCTAssertNil(moved.recommendation(at: originalReturn))
        XCTAssertFalse(moved.visibilityTransitionDates(after: capturedAt).contains(originalReturn))
        XCTAssertTrue(moved.visibilityTransitionDates(after: capturedAt).contains(movedReturn))

        let deleted = WidgetSnapshot(
            updatedAt: capturedAt.addingTimeInterval(7200),
            tasks: [],
            events: [],
            calendarKnown: false,
            startHour: 8,
            endHour: 18
        )
        XCTAssertNil(deleted.recommendation(at: movedReturn))
        XCTAssertFalse(deleted.visibilityTransitionDates(after: capturedAt).contains(movedReturn))
    }

    func testVisibilityTransitionDatesRemainBounded() {
        let capturedAt = Date(timeIntervalSince1970: 2_000_000_000)
        let tasks = (1...30).map { offset in
            let returnAt = capturedAt.addingTimeInterval(Double(offset) * 24 * 3600)
            return TenoraTask(
                title: "Return \(offset)",
                createdAt: capturedAt,
                status: .scheduled,
                scheduledDate: returnAt,
                nextSurfaceAt: returnAt
            )
        }
        let snapshot = WidgetSnapshot(
            updatedAt: capturedAt,
            tasks: tasks,
            events: [],
            calendarKnown: false,
            startHour: 8,
            endHour: 18
        )

        XCTAssertLessThanOrEqual(snapshot.visibilityTransitionDates(after: capturedAt).count, 16)
    }

    func testStaleWidgetKeepsSameDayPinButNotTomorrow() {
        let calendar = Calendar.current
        let now = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: Date())!
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        let task = TenoraTask(title: "Important", createdAt: now, keepInFrontUntil: tomorrow)
        let snapshot = WidgetSnapshot(updatedAt: now, tasks: [task], events: [], calendarKnown: true, startHour: 8, endHour: 18)

        XCTAssertEqual(snapshot.recommendation(at: now.addingTimeInterval(10 * 3600))?.id, task.id)
        XCTAssertNil(snapshot.recommendation(at: tomorrow))
    }

    func testRoundTripAndStaleSnapshotDoNotOfferOldTask() throws {
        let now = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let task = TenoraTask(title: "Call", createdAt: now)
        let snapshot = WidgetSnapshot(updatedAt: now, tasks: [task], events: [], calendarKnown: false, startHour: 8, endHour: 18)
        let decoded = try JSONDecoder().decode(WidgetSnapshot.self, from: JSONEncoder().encode(snapshot))
        XCTAssertEqual(decoded.recommendation(at: now)?.id, task.id)
        XCTAssertNil(decoded.recommendation(at: now.addingTimeInterval(86400)))
    }

    func testKeptTaskRemainsVisibleDuringCalendarEvent() {
        let now = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now))!
        let task = TenoraTask(title: "Bring paperwork", createdAt: now, keepInFrontUntil: tomorrow)
        let event = CalendarEvent(externalIdentifier: "busy", title: "Meeting",
                                  startDate: now.addingTimeInterval(-600), endDate: now.addingTimeInterval(1800),
                                  isAllDay: false, calendarName: "Work")
        let snapshot = WidgetSnapshot(updatedAt: now, tasks: [task], events: [event], calendarKnown: true, startHour: 8, endHour: 18)

        XCTAssertEqual(snapshot.recommendation(at: now)?.id, task.id)
    }

    func testCurrentDayCapacityModeShapesWidgetRecommendation() {
        let now = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let quick = TenoraTask(title: "Quick", createdAt: now, estimatedDurationMinutes: 10)
        let important = TenoraTask(title: "Important", createdAt: now, estimatedDurationMinutes: 60, priority: .critical)
        let snapshot = WidgetSnapshot(
            updatedAt: now, tasks: [important, quick], events: [], calendarKnown: false,
            startHour: 8, endHour: 18, capacityModeRaw: TaskCapacityMode.quick.rawValue,
            capacitySelectedAt: now.timeIntervalSince1970
        )

        XCTAssertEqual(snapshot.recommendation(at: now)?.id, quick.id)
    }

}
