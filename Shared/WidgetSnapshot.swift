import Foundation

struct WidgetSnapshot: Codable {
    static let groupID = "group.com.tenora.app"
    static let key = "tenora.widget.snapshot.v1"
    static let activeProfileKey = "tenora.widget.active-profile.v1"
    let updatedAt: Date
    let tasks: [TenoraTask]
    let events: [CalendarEvent]
    let calendarKnown: Bool
    let startHour: Int
    let endHour: Int
    var focusedTaskID: UUID? = nil
    var schedule: WorkingSchedule? = nil
    var capacityModeRaw: String? = nil
    var capacitySelectedAt: Double = 0

    static func read() -> WidgetSnapshot? {
        let defaults = UserDefaults(suiteName: groupID)
        let profileID = defaults?.string(forKey: activeProfileKey) ?? "offline"
        let profileKey = key + "." + profileID
        let data = defaults?.data(forKey: profileKey)
            ?? (profileID == "offline" ? defaults?.data(forKey: key) : nil)
        guard let data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    static func storageKey(profileID: String) -> String { key + "." + profileID }

    func isFresh(at date: Date) -> Bool {
        date.timeIntervalSince(updatedAt) < 6 * 3600
    }

    func visibilityTransitionDates(after date: Date) -> [Date] {
        let expires = updatedAt.addingTimeInterval(48 * 3600)
        let changes = tasks.compactMap { task -> Date? in
            guard task.status == .scheduled, task.returnTrigger == nil,
                  let scheduled = task.scheduledDate, let resurfaces = task.nextSurfaceAt else { return nil }
            return max(scheduled, resurfaces)
        }.filter { $0 > date && $0 < expires }
        let boundaries = [
            updatedAt.addingTimeInterval(6 * 3600),
            expires,
            Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: date))
        ].compactMap { $0 }.filter { $0 > date && $0 <= expires }
        return Array(Set(changes).sorted().prefix(16)) + boundaries
    }

    // Cached calendar data can't tell us what fits now after expiry. A user's deliberate
    // return can still be shown for a bounded time, without claiming there's a free slot.
    func cachedVisibilityTask(at date: Date) -> TenoraTask? {
        guard date.timeIntervalSince(updatedAt) < 48 * 3600 else { return nil }
        return tasks.first { $0.isVisiblePin(at: date) } ?? scheduledReturn(at: date)
    }

    private func scheduledReturn(at date: Date) -> TenoraTask? {
        tasks.filter { $0.isScheduledReturnReady(at: date) }.min { lhs, rhs in
            (lhs.nextSurfaceAt ?? .distantFuture) < (rhs.nextSurfaceAt ?? .distantFuture)
        }
    }

    func recommendation(at date: Date) -> TenoraTask? {
        guard isFresh(at: date) else { return cachedVisibilityTask(at: date) }
        let snapshot = AvailabilityEngine().snapshot(at: date, events: events,
            workingHours: WorkingHours(startHour: startHour, endHour: endHour), schedule: schedule)
        let capacityMode: TaskCapacityMode = {
            guard capacitySelectedAt > 0,
                  Calendar.current.isDate(Date(timeIntervalSince1970: capacitySelectedAt), inSameDayAs: date),
                  let raw = capacityModeRaw,
                  let mode = TaskCapacityMode(rawValue: raw) else { return .balanced }
            return mode
        }()
        let context = TaskPriorityEngine.Context(now: date, availableMinutes: calendarKnown ? snapshot.availableMinutes : nil,
            workingHours: WorkingHours(startHour: startHour, endHour: endHour), schedule: schedule, capacityMode: capacityMode)
        let engine = TaskPriorityEngine()
        if let focused = tasks.first(where: { $0.id == focusedTaskID }), engine.isEligible(focused, context: context) { return focused }
        if let kept = tasks
            .filter({ $0.isVisiblePin(at: date) })
            .max(by: { lhs, rhs in
                let lhsScore = engine.score(for: lhs, context: context)
                let rhsScore = engine.score(for: rhs, context: context)
                return lhsScore == rhsScore ? lhs.createdAt > rhs.createdAt : lhsScore < rhsScore
            }) {
            return kept
        }
        if let ready = scheduledReturn(at: date) { return ready }
        guard snapshot.currentEvent == nil, snapshot.availableMinutes != nil else { return nil }
        return engine.recommendation(from: tasks, context: context)
    }
}
