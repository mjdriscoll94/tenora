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
