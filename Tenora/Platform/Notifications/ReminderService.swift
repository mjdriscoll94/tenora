import Foundation
import UserNotifications
import UIKit

@MainActor
final class ReminderService: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = ReminderService()
    @Published private(set) var status: UNAuthorizationStatus = .notDetermined
    @Published private(set) var errorMessage: String?
    @Published var openedTaskID: UUID?
    @Published var openedHabitID: UUID?
    @Published var openedCaptureID: UUID?
    @Published private(set) var captureReminderWarning: String?
    var handleAction: ((UUID, String) async -> Bool)?
    var handleHabitAction: ((UUID) async -> Bool)?
    private let center = UNUserNotificationCenter.current()
    private var synchronizing = false
    private var latestTasks: [TenoraTask] = []
    private var revision = 0
    private var lastSignature: Data?
    private var lastDay: Date?
    private var lastZone: String?
    private var lastStatus: UNAuthorizationStatus?
    private var settings: SettingsRepository?
    private var captureSynchronizing = false
    private var captureRevision = 0
    private var latestCaptures: [SavedCapture] = []
    private var latestCaptureProfile = LocalProfileID.offline

    func configure(settings: SettingsRepository? = nil) {
        if let settings { self.settings = settings }
        center.delegate = self
        let taskCategory = UNNotificationCategory(identifier: "TASK", actions: [
            UNNotificationAction(identifier: "DONE", title: "Done", options: []),
            UNNotificationAction(identifier: "LATER", title: "Later", options: []),
            UNNotificationAction(identifier: "TOMORROW", title: "Tomorrow", options: []),
            UNNotificationAction(identifier: "OPEN", title: "Open", options: [.foreground])
        ], intentIdentifiers: [], options: [])
        let justStartCategory = UNNotificationCategory(identifier: "JUST_START", actions: [
            UNNotificationAction(identifier: "KEEP_GOING", title: "Keep going", options: []),
            UNNotificationAction(identifier: "DONE_FOR_NOW", title: "Done for now", options: []),
            UNNotificationAction(identifier: "DONE", title: "Complete task", options: [])
        ], intentIdentifiers: [], options: [])
        let transitionCategory = UNNotificationCategory(identifier: "TRANSITION", actions: [
            UNNotificationAction(identifier: "OPEN", title: "Open Tenora", options: [.foreground])
        ], intentIdentifiers: [], options: [])
        let habitCategory = UNNotificationCategory(identifier: "HABIT", actions: [
            UNNotificationAction(identifier: "COMPLETE_HABIT", title: "Complete", options: []),
            UNNotificationAction(identifier: "OPEN_HABIT", title: "Open", options: [.foreground])
        ], intentIdentifiers: [], options: [])
        center.setNotificationCategories([taskCategory, justStartCategory, transitionCategory, habitCategory])
    }

    func requestAccess() async {
        do { _ = try await center.requestAuthorization(options: [.alert, .sound]) }
        catch { errorMessage = "Reminders couldn't be enabled. Try again in Settings." }
        await refreshStatus()
    }

    func refreshStatus() async { status = await center.notificationSettings().authorizationStatus }

    func synchronize(tasks: [TenoraTask]) async {
        latestTasks = tasks
        revision += 1
        guard !synchronizing else { return }
        synchronizing = true
        defer { synchronizing = false }
        repeat {
            let currentRevision = revision
            let snapshot = latestTasks
            await refreshStatus()
            guard taskRemindersEnabled,
                  [.authorized, .provisional, .ephemeral].contains(status) else {
                let pending = await center.pendingNotificationRequests()
                center.removePendingNotificationRequests(withIdentifiers: pending.filter { $0.identifier.hasPrefix("tenora.reminder.") }.map(\.identifier))
                lastSignature = nil
                return
            }
            let preferenceSignature = "\(reminderLevel.rawValue)|\(reminderStartMinute)|\(reminderEndMinute)"
            let signature = try? JSONEncoder().encode([String(data: (try? JSONEncoder().encode(snapshot)) ?? Data(), encoding: .utf8) ?? "", preferenceSignature])
            let day = Calendar.current.startOfDay(for: Date())
            let zone = TimeZone.current.identifier
            if signature == lastSignature && day == lastDay && zone == lastZone && status == lastStatus {
                if currentRevision != revision { continue }
                return
            }
            let pending = await center.pendingNotificationRequests()
            center.removePendingNotificationRequests(withIdentifiers: pending.filter { $0.identifier.hasPrefix("tenora.reminder.") }.map(\.identifier))
            let delivered = await center.deliveredNotifications()
            let unresolved = Set(snapshot.filter { ![.completed, .archived].contains($0.status) }.map { $0.id.uuidString })
            center.removeDeliveredNotifications(withIdentifiers: delivered.filter {
                guard let id = $0.request.content.userInfo["taskID"] as? String else { return false }
                return !unresolved.contains(id)
            }.map { $0.request.identifier })
            errorMessage = nil
            let now = Date()
            let oldSlots = settings?.object(for: .reminderReservations) as? [Date]
                ?? UserDefaults.standard.array(forKey: "reminderReservations") as? [Date] ?? []
            let used = oldSlots.filter { $0 <= now && $0 >= Calendar.current.startOfDay(for: now) }
            let plan = ReminderPlanner().plan(
                tasks: snapshot,
                now: now,
                usedSlots: used,
                dailyLimit: reminderLevel.dailyLimit,
                deliveryStartMinute: reminderStartMinute,
                deliveryEndMinute: reminderEndMinute
            )
            // Slots already due remain spent even when tasks change or a notification is dismissed.
            if let settings { settings.set(used + plan.map(\.date), for: .reminderReservations) }
            else { UserDefaults.standard.set(used + plan.map(\.date), forKey: "reminderReservations") }
            for (index, reminder) in plan.enumerated() {
                let content = UNMutableNotificationContent()
                content.title = reminder.title
                content.body = "Still on your mind? Choose Done, Later, or Tomorrow."
                content.sound = .default
                content.categoryIdentifier = "TASK"
                content.userInfo = ["taskID": reminder.taskID.uuidString]
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, reminder.date.timeIntervalSinceNow), repeats: false)
                do { try await center.add(UNNotificationRequest(identifier: "tenora.reminder.\(reminder.taskID).\(index)", content: content, trigger: trigger)) }
                catch { errorMessage = "Some reminders couldn't be scheduled. Open Tenora to try again." }
            }
            if errorMessage == nil { lastSignature = signature; lastDay = day; lastZone = zone; lastStatus = status }
            if currentRevision == revision { break }
        } while true
    }

    func synchronizeJustStart(tasks: [TenoraTask]) async {
        await refreshStatus()
        let sessions = tasks.filter { ![.completed, .archived].contains($0.status) && $0.justStartEndsAt != nil }
        let identifiers = Set(sessions.map { "tenora.juststart.\($0.id)" })
        let pending = await center.pendingNotificationRequests()
        let stale = pending.filter { $0.identifier.hasPrefix("tenora.juststart.") && !identifiers.contains($0.identifier) }.map(\.identifier)
        if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }
        let delivered = await center.deliveredNotifications()
        let obsoleteDelivered = delivered.filter { $0.request.identifier.hasPrefix("tenora.juststart.") && !identifiers.contains($0.request.identifier) }.map { $0.request.identifier }
        if !obsoleteDelivered.isEmpty { center.removeDeliveredNotifications(withIdentifiers: obsoleteDelivered) }
        guard [.authorized, .provisional, .ephemeral].contains(status) else { return }
        let existing = Set(pending.map(\.identifier))
        for task in sessions {
            let identifier = "tenora.juststart.\(task.id)"
            guard !existing.contains(identifier), let end = task.justStartEndsAt, end > Date() else { continue }
            let content = UNMutableNotificationContent()
            content.title = "Your short start is complete"
            content.body = "Keep going, stop here for now, or complete the task."
            content.sound = .default
            content.categoryIdentifier = "JUST_START"
            content.userInfo = ["taskID": task.id.uuidString]
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, end.timeIntervalSinceNow), repeats: false)
            do { try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)) }
            catch { errorMessage = "Tenora couldn't schedule the end of this short session." }
        }
    }

    func synchronizeTransitions(plans: [TransitionPlan]) async {
        await refreshStatus()
        let prefix = "tenora.transition."
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: pending.filter { $0.identifier.hasPrefix(prefix) }.map(\.identifier))
        guard [.authorized, .provisional, .ephemeral].contains(status) else { return }
        let now = Date()
        for plan in plans {
            let safeID = plan.eventID.data(using: .utf8)?.base64EncodedString() ?? plan.eventID
            if plan.wrapUpLeadMinutes > 0, plan.wrapUpAt > now {
                await addTransition(identifier: "\(prefix)\(safeID).wrap", date: plan.wrapUpAt,
                                    title: "Start wrapping up", body: "\(plan.eventTitle) is coming up. Tenora is holding what you were doing.")
            }
            if plan.leaveAt > now {
                await addTransition(identifier: "\(prefix)\(safeID).leave", date: plan.leaveAt,
                                    title: plan.leaveLeadMinutes == 0 ? "It’s time for \(plan.eventTitle)" : "Leave for \(plan.eventTitle)",
                                    body: "You planned this transition ahead of time.")
            }
        }
    }

    func synchronizeHabits(habits: [Habit], completions: [HabitCompletion]) async {
        await refreshStatus()
        let prefix = "tenora.habit."
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: pending.filter { $0.identifier.hasPrefix(prefix) }.map(\.identifier))
        guard [.authorized, .provisional, .ephemeral].contains(status) else { return }

        let calendar = Calendar.autoupdatingCurrent
        let calculator = HabitScheduleCalculator()
        let now = Date()
        var scheduledCount = 0
        for habit in habits where habit.reminderMinute != nil {
            guard let reminderMinute = habit.reminderMinute else { continue }
            for offset in 0..<14 where scheduledCount < 40 {
                guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)),
                      calculator.isScheduled(habit, on: day, completions: completions, calendar: calendar),
                      !completions.contains(where: { $0.habitID == habit.id && calendar.isDate($0.completionDate, inSameDayAs: day) }),
                      let delivery = calendar.date(bySettingHour: reminderMinute / 60, minute: reminderMinute % 60, second: 0, of: day),
                      delivery > now else { continue }
                let content = UNMutableNotificationContent()
                content.title = habit.name
                content.body = "A gentle reminder for today. Check it in whenever it fits."
                content.sound = .default
                content.categoryIdentifier = "HABIT"
                content.userInfo = ["habitID": habit.id.uuidString]
                let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: delivery)
                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                do {
                    let dayKey = calendar.dateComponents([.year, .month, .day], from: day)
                    try await center.add(UNNotificationRequest(
                        identifier: "\(prefix)\(habit.id).\(dayKey.year ?? 0)-\(dayKey.month ?? 0)-\(dayKey.day ?? 0)",
                        content: content,
                        trigger: trigger
                    ))
                    scheduledCount += 1
                } catch {
                    errorMessage = "Some habit reminders couldn't be scheduled."
                }
            }
        }
    }

    private func addTransition(identifier: String, date: Date, title: String, body: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = "TRANSITION"
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
        do { try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)) }
        catch { errorMessage = "Some transition reminders couldn't be scheduled." }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        if let value = response.notification.request.content.userInfo["captureID"] as? String,
           let profile = response.notification.request.content.userInfo["captureProfile"] as? String,
           let id = UUID(uuidString: value) {
            await openCapture(id, profile: profile)
            return
        }
        if let value = response.notification.request.content.userInfo["habitID"] as? String,
           let id = UUID(uuidString: value) {
            await processHabit(id: id, action: response.actionIdentifier)
            return
        }
        guard let value = response.notification.request.content.userInfo["taskID"] as? String, let id = UUID(uuidString: value) else { return }
        let action = response.actionIdentifier
        await process(id: id, action: action)
    }

    private func openCapture(_ id: UUID, profile: String) {
        guard UserDefaultsProfileRepository().activeProfileID.rawValue == profile else { return }
        openedCaptureID = id
    }

    func synchronizeCaptures(_ captures: [SavedCapture], profileID: LocalProfileID) async {
        latestCaptures = captures
        latestCaptureProfile = profileID
        captureRevision += 1
        guard !captureSynchronizing else { return }
        captureSynchronizing = true
        defer { captureSynchronizing = false }
        while true {
            let revision = captureRevision
            await scheduleCaptureSnapshot(latestCaptures, profileID: latestCaptureProfile)
            if revision == captureRevision { break }
        }
    }

    private func scheduleCaptureSnapshot(_ captures: [SavedCapture], profileID: LocalProfileID) async {
        await refreshStatus()
        let prefix = "tenora.saved."
        let pending = await center.pendingNotificationRequests()
        let now = Date()
        let eligible = captures.filter { $0.deletedAt == nil && $0.reminder?.nextDate(after: now) != nil }
        let currentIDs = Set(eligible.map { $0.id.uuidString })
        let delivered = await center.deliveredNotifications()
        center.removeDeliveredNotifications(withIdentifiers: delivered.filter {
            $0.request.identifier.hasPrefix(prefix) && ($0.request.content.userInfo["captureProfile"] as? String != profileID.rawValue || !currentIDs.contains($0.request.content.userInfo["captureID"] as? String ?? ""))
        }.map { $0.request.identifier })
        let ours = pending.filter { $0.identifier.hasPrefix(prefix) }
        guard [.authorized, .provisional, .ephemeral].contains(status) else {
            center.removePendingNotificationRequests(withIdentifiers: ours.map(\.identifier))
            captureReminderWarning = eligible.isEmpty ? nil : "Allow notifications in iOS Settings to receive your Saved reminders."
            return
        }
        let capacity = max(0, 64 - pending.filter { !$0.identifier.hasPrefix(prefix) }.count)
        let selected = eligible.sorted { $0.reminder!.nextDate(after: now)! < $1.reminder!.nextDate(after: now)! }.prefix(capacity)
        var keep = Set<String>()
        captureReminderWarning = eligible.count > capacity ? "Some Saved reminders could not fit in iOS's pending notification limit. Open Tenora again after earlier reminders arrive." : nil
        for capture in selected {
            guard let reminder = capture.reminder else { continue }
            let identifier = prefix + profileID.storageComponent + "." + capture.id.uuidString
            keep.insert(identifier)
            let content = UNMutableNotificationContent()
            content.title = "A thought you wanted to revisit"
            content.body = "Open your private Saved capture in Tenora."
            content.sound = .default
            content.userInfo = ["captureID": capture.id.uuidString, "captureProfile": profileID.rawValue]
            var parts: DateComponents
            if reminder.frequency == .once { parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.date) }
            else {
                parts = Calendar.current.dateComponents([.hour, .minute], from: reminder.date)
                if reminder.frequency == .weekly { parts.weekday = Calendar.current.component(.weekday, from: reminder.date) }
                if reminder.frequency == .monthly { parts.day = Calendar.current.component(.day, from: reminder.date) }
            }
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: reminder.frequency != .once)
            if let existing = ours.first(where: { $0.identifier == identifier }),
               let old = existing.trigger as? UNCalendarNotificationTrigger,
               old.dateComponents == parts, old.repeats == trigger.repeats { continue }
            do { try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)) }
            catch { captureReminderWarning = "A Saved reminder couldn't be scheduled. Open Tenora to retry." }
        }
        center.removePendingNotificationRequests(withIdentifiers: ours.filter { !keep.contains($0.identifier) }.map(\.identifier))
    }

    private func processHabit(id: UUID, action: String) async {
        if action == UNNotificationDefaultActionIdentifier || action == "OPEN_HABIT" {
            openedHabitID = id
            return
        }
        guard action == "COMPLETE_HABIT" else { return }
        if await handleHabitAction?(id) != true {
            HabitWidgetSnapshot.queueCompletion(id: id)
            errorMessage = "Open Tenora to finish saving your habit completion."
        }
    }

    private func process(id: UUID, action: String) async {
        if action == UNNotificationDefaultActionIdentifier || action == "OPEN" { openedTaskID = id; return }
        guard ["DONE", "LATER", "TOMORROW", "KEEP_GOING", "DONE_FOR_NOW"].contains(action) else { return }
        if await handleAction?(id, action) != true {
            // Keep the requested decision across a failed save or cold launch.
            var queued = settings?.object(for: .pendingReminderActions) as? [[String: String]]
                ?? UserDefaults.standard.array(forKey: "pendingReminderActions") as? [[String: String]] ?? []
            queued.append(["id": id.uuidString, "action": action])
            if let settings { settings.set(queued, for: .pendingReminderActions) }
            else { UserDefaults.standard.set(queued, forKey: "pendingReminderActions") }
            errorMessage = "Open Tenora to finish saving your reminder decision."
        }
    }

    func drainActions() async {
        let queued = settings?.object(for: .pendingReminderActions) as? [[String: String]]
            ?? UserDefaults.standard.array(forKey: "pendingReminderActions") as? [[String: String]] ?? []
        if let settings { settings.remove(.pendingReminderActions) }
        else { UserDefaults.standard.removeObject(forKey: "pendingReminderActions") }
        for entry in queued {
            if let value = entry["id"], let id = UUID(uuidString: value), let action = entry["action"] { await process(id: id, action: action) }
        }
    }

    func removeAllTenoraNotifications() async {
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: pending.filter { $0.identifier.hasPrefix("tenora.") }.map(\.identifier))
        let delivered = await center.deliveredNotifications()
        center.removeDeliveredNotifications(withIdentifiers: delivered.filter { $0.request.identifier.hasPrefix("tenora.") }.map { $0.request.identifier })
        if let settings { settings.remove(.reminderReservations) }
        else { UserDefaults.standard.removeObject(forKey: "reminderReservations") }
        lastSignature = nil
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }

    private var taskRemindersEnabled: Bool {
        settings?.bool(for: .taskRemindersEnabled, default: true) ?? AttentionPreferences.taskRemindersEnabled
    }

    private var reminderLevel: ReminderLevel {
        ReminderLevel(rawValue: settings?.string(for: .reminderLevel) ?? "") ?? AttentionPreferences.reminderLevel
    }

    private var reminderStartMinute: Int {
        settings?.integer(for: .reminderStartMinute, default: 9 * 60) ?? AttentionPreferences.reminderStartMinute
    }

    private var reminderEndMinute: Int {
        settings?.integer(for: .reminderEndMinute, default: 20 * 60) ?? AttentionPreferences.reminderEndMinute
    }
}

final class TenoraAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        ReminderService.shared.configure()
        return true
    }
}
