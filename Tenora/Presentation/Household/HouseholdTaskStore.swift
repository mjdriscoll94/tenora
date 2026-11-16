import Foundation

@MainActor
final class HouseholdTaskStore: ObservableObject {
    @Published private(set) var tasks: [HouseholdTask] = []
    @Published private(set) var eventsByTaskID: [UUID: [HouseholdTaskEvent]] = [:]
    @Published private(set) var commentsByTaskID: [UUID: [HouseholdTaskComment]] = [:]
    @Published private(set) var attentionPreferencesByTaskID: [UUID: HouseholdTaskAttentionPreference] = [:]
    @Published private(set) var isWorking = false
    @Published var message: String?

    let isConfigured: Bool
    private let service: any HouseholdTaskService
    private let calendar: Calendar
    private var householdID: UUID?

    init(service: any HouseholdTaskService, calendar: Calendar = .current) {
        self.service = service
        self.calendar = calendar
        isConfigured = service.isConfigured
    }

    func refresh(household: HouseholdSnapshot?) async {
        if householdID != household?.id {
            eventsByTaskID = [:]
            commentsByTaskID = [:]
            attentionPreferencesByTaskID = [:]
        }
        householdID = household?.id
        guard let householdID else {
            tasks = []
            eventsByTaskID = [:]
            commentsByTaskID = [:]
            attentionPreferencesByTaskID = [:]
            message = nil
            return
        }
        await perform {
            async let loadedTasks = service.fetchHouseholdTasks(householdID: householdID)
            async let loadedPreferences = service.fetchHouseholdTaskAttentionPreferences(householdID: householdID)
            let (tasks, preferences) = try await (loadedTasks, loadedPreferences)
            self.tasks = tasks
            attentionPreferencesByTaskID = Dictionary(
                uniqueKeysWithValues: preferences.map { ($0.taskID, $0) }
            )
        }
    }

    func create(
        title: String,
        notes: String,
        priority: HouseholdTaskPriority,
        dueAt: Date?,
        assignedTo: UUID?
    ) async -> Bool {
        guard let householdID else {
            message = "Join or create a household before adding a shared task."
            return false
        }
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...200).contains(normalizedTitle.count) else {
            message = HouseholdTaskServiceError.invalidTitle.localizedDescription
            return false
        }

        var created = false
        await perform {
            let task = try await service.createHouseholdTask(NewHouseholdTask(
                householdID: householdID,
                title: normalizedTitle,
                notes: notes,
                priority: priority,
                dueAt: dueAt,
                assignedTo: assignedTo
            ))
            tasks.insert(task, at: 0)
            message = "Shared with your household."
            created = true
        }
        return created
    }

    func setCompleted(_ task: HouseholdTask, completed: Bool) async {
        await performMutation {
            let updated = try await service.setHouseholdTaskCompleted(task, completed: completed)
            replace(updated)
            eventsByTaskID[task.id] = try? await service.fetchHouseholdTaskEvents(
                taskID: task.id,
                householdID: task.householdID
            )
        }
    }

    func update(_ task: HouseholdTask, with update: HouseholdTaskUpdate) async -> Bool {
        let normalizedTitle = update.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...200).contains(normalizedTitle.count) else {
            message = HouseholdTaskServiceError.invalidTitle.localizedDescription
            return false
        }
        var didUpdate = false
        await performMutation {
            let updated = try await service.updateHouseholdTask(
                task,
                with: HouseholdTaskUpdate(
                    title: normalizedTitle,
                    notes: update.notes,
                    priority: update.priority,
                    dueAt: update.dueAt,
                    assignedTo: update.assignedTo
                )
            )
            replace(updated)
            eventsByTaskID[task.id] = try? await service.fetchHouseholdTaskEvents(
                taskID: task.id,
                householdID: task.householdID
            )
            message = "Household task updated."
            didUpdate = true
        }
        return didUpdate
    }

    func loadActivity(for task: HouseholdTask) async {
        await perform {
            async let events = service.fetchHouseholdTaskEvents(
                taskID: task.id,
                householdID: task.householdID
            )
            async let comments = service.fetchHouseholdTaskComments(
                taskID: task.id,
                householdID: task.householdID
            )
            eventsByTaskID[task.id] = try await events
            commentsByTaskID[task.id] = try await comments
        }
    }

    func events(for taskID: UUID) -> [HouseholdTaskEvent] {
        eventsByTaskID[taskID] ?? []
    }

    func comments(for taskID: UUID) -> [HouseholdTaskComment] {
        commentsByTaskID[taskID] ?? []
    }

    func isKeptInFront(_ task: HouseholdTask, at date: Date = Date()) -> Bool {
        attentionPreferencesByTaskID[task.id]?.isKeptInFront(at: date, calendar: calendar) == true
    }

    func setKeepInFront(_ keepInFront: Bool, for task: HouseholdTask, at date: Date = Date()) async {
        guard task.status != .completed else {
            message = "Reopen this task before keeping it in front."
            return
        }
        await perform {
            let until: Date?
            if keepInFront {
                let startOfDay = calendar.startOfDay(for: date)
                until = calendar.date(byAdding: .day, value: 1, to: startOfDay)
            } else {
                until = nil
            }
            guard !keepInFront || until != nil else {
                throw HouseholdTaskServiceError.service("Tenora couldn't determine the end of today.")
            }
            let preference = try await service.setHouseholdTaskKeepInFront(task, until: until)
            attentionPreferencesByTaskID[task.id] = preference
            message = keepInFront
                ? "Kept in front for you today."
                : "No longer kept in front for you."
        }
    }

    func addComment(_ body: String, to task: HouseholdTask) async -> Bool {
        let normalizedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...2_000).contains(normalizedBody.count) else {
            message = HouseholdTaskServiceError.invalidComment.localizedDescription
            return false
        }
        var didAdd = false
        await perform {
            let comment = try await service.addHouseholdTaskComment(
                taskID: task.id,
                householdID: task.householdID,
                body: normalizedBody
            )
            commentsByTaskID[task.id, default: []].append(comment)
            message = nil
            didAdd = true
        }
        return didAdd
    }

    func archive(_ task: HouseholdTask) async {
        await performMutation {
            try await service.archiveHouseholdTask(task)
            tasks.removeAll { $0.id == task.id }
            eventsByTaskID[task.id] = nil
            commentsByTaskID[task.id] = nil
            attentionPreferencesByTaskID[task.id] = nil
            message = "Household task removed."
        }
    }

    private func replace(_ task: HouseholdTask) {
        guard let index = tasks.firstIndex(where: { $0.id == task.id }) else {
            tasks.insert(task, at: 0)
            return
        }
        tasks[index] = task
    }

    private func perform(_ operation: () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        message = nil
        defer { isWorking = false }
        do {
            try await operation()
        } catch {
            message = error.localizedDescription
        }
    }

    private func performMutation(_ operation: () async throws -> Void) async {
        await perform(operation)
        guard message == HouseholdTaskServiceError.changedElsewhere.localizedDescription,
              let householdID
        else { return }
        tasks = (try? await service.fetchHouseholdTasks(householdID: householdID)) ?? tasks
    }
}

@MainActor
final class HouseholdRoutineStore: ObservableObject {
    @Published private(set) var routines: [HouseholdRoutine] = []
    @Published private(set) var completions: [HouseholdRoutineCompletion] = []
    @Published private(set) var completionHistoryByRoutineID: [UUID: [HouseholdRoutineCompletion]] = [:]
    @Published private(set) var referenceDate = Date()
    @Published private(set) var isWorking = false
    @Published var message: String?

    let isConfigured: Bool
    private let service: any HouseholdRoutineService
    private let calendar: Calendar
    private var householdID: UUID?

    init(service: any HouseholdRoutineService, calendar: Calendar = .current) {
        self.service = service
        self.calendar = calendar
        isConfigured = service.isConfigured
    }

    func refresh(household: HouseholdSnapshot?, on date: Date = Date()) async {
        if householdID != household?.id {
            completionHistoryByRoutineID = [:]
        }
        householdID = household?.id
        referenceDate = date
        guard let householdID else {
            routines = []
            completions = []
            completionHistoryByRoutineID = [:]
            message = nil
            return
        }
        let startDate = calendar.date(byAdding: .day, value: -13, to: date) ?? date
        let startKey = HouseholdRoutineDay.key(for: startDate, calendar: calendar)
        let endKey = HouseholdRoutineDay.key(for: date, calendar: calendar)
        await perform {
            async let loadedRoutines = service.fetchHouseholdRoutines(householdID: householdID)
            async let loadedCompletions = service.fetchHouseholdRoutineCompletions(
                householdID: householdID,
                from: startKey,
                through: endKey
            )
            routines = try await loadedRoutines
            completions = try await loadedCompletions
        }
    }

    var dueRoutines: [HouseholdRoutine] {
        routines
            .filter { $0.isDue(on: referenceDate, calendar: calendar) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    var otherActiveRoutines: [HouseholdRoutine] {
        routines
            .filter { $0.status == .active && !$0.isDue(on: referenceDate, calendar: calendar) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    var pausedRoutines: [HouseholdRoutine] {
        routines
            .filter { $0.status == .paused }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    var recentCompletions: [HouseholdRoutineCompletion] {
        completions.sorted { $0.completedAt > $1.completedAt }
    }

    func completion(for routine: HouseholdRoutine) -> HouseholdRoutineCompletion? {
        let day = HouseholdRoutineDay.key(for: referenceDate, calendar: calendar)
        return completions.first { $0.routineID == routine.id && $0.occurrenceDate == day }
    }

    func create(
        title: String,
        notes: String,
        weekdays: Set<Int>,
        assignedTo: UUID?
    ) async -> Bool {
        guard let householdID else {
            message = "Join or create a household before adding a shared routine."
            return false
        }
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...200).contains(normalizedTitle.count) else {
            message = HouseholdRoutineServiceError.invalidTitle.localizedDescription
            return false
        }
        guard normalizedNotes.count <= 4_000 else {
            message = HouseholdRoutineServiceError.invalidNotes.localizedDescription
            return false
        }
        let normalizedWeekdays = weekdays.filter { (1...7).contains($0) }.sorted()
        guard !normalizedWeekdays.isEmpty else {
            message = HouseholdRoutineServiceError.invalidSchedule.localizedDescription
            return false
        }

        var didCreate = false
        await perform {
            let routine = try await service.createHouseholdRoutine(NewHouseholdRoutine(
                householdID: householdID,
                title: normalizedTitle,
                notes: normalizedNotes,
                weekdays: normalizedWeekdays,
                assignedTo: assignedTo
            ))
            routines.insert(routine, at: 0)
            message = "Routine shared with your household."
            didCreate = true
        }
        return didCreate
    }

    func update(_ routine: HouseholdRoutine, with update: HouseholdRoutineUpdate) async -> Bool {
        let normalizedTitle = update.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedNotes = update.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedWeekdays = Array(Set(update.weekdays.filter { (1...7).contains($0) })).sorted()
        guard (1...200).contains(normalizedTitle.count) else {
            message = HouseholdRoutineServiceError.invalidTitle.localizedDescription
            return false
        }
        guard normalizedNotes.count <= 4_000 else {
            message = HouseholdRoutineServiceError.invalidNotes.localizedDescription
            return false
        }
        guard !normalizedWeekdays.isEmpty else {
            message = HouseholdRoutineServiceError.invalidSchedule.localizedDescription
            return false
        }

        var didUpdate = false
        await performMutation {
            let updated = try await service.updateHouseholdRoutine(
                routine,
                with: HouseholdRoutineUpdate(
                    title: normalizedTitle,
                    notes: normalizedNotes,
                    weekdays: normalizedWeekdays,
                    assignedTo: update.assignedTo
                )
            )
            replace(updated)
            message = "Household routine updated."
            didUpdate = true
        }
        return didUpdate
    }

    func loadHistory(for routine: HouseholdRoutine) async {
        await perform {
            completionHistoryByRoutineID[routine.id] = try await service
                .fetchHouseholdRoutineCompletionHistory(
                    routineID: routine.id,
                    householdID: routine.householdID
                )
        }
    }

    func history(for routineID: UUID) -> [HouseholdRoutineCompletion] {
        completionHistoryByRoutineID[routineID, default: []]
    }

    func toggleCompletion(for routine: HouseholdRoutine) async {
        let occurrenceDate = HouseholdRoutineDay.key(for: referenceDate, calendar: calendar)
        if let completion = completion(for: routine) {
            await perform {
                try await service.reopenHouseholdRoutine(routine, occurrenceDate: occurrenceDate)
                completions.removeAll { $0.id == completion.id }
                completionHistoryByRoutineID[routine.id]?.removeAll { $0.id == completion.id }
                message = "Routine reopened for today."
            }
        } else {
            await perform {
                let completion = try await service.completeHouseholdRoutine(
                    routine,
                    occurrenceDate: occurrenceDate
                )
                completions.append(completion)
                if completionHistoryByRoutineID[routine.id] != nil {
                    completionHistoryByRoutineID[routine.id, default: []].insert(completion, at: 0)
                }
                message = "Routine completed."
            }
        }
    }

    func setPaused(_ routine: HouseholdRoutine, paused: Bool) async {
        await performMutation {
            let updated = try await service.setHouseholdRoutineStatus(
                routine,
                status: paused ? .paused : .active
            )
            replace(updated)
            message = paused ? "Routine paused." : "Routine resumed."
        }
    }

    func archive(_ routine: HouseholdRoutine) async {
        await performMutation {
            try await service.archiveHouseholdRoutine(routine)
            routines.removeAll { $0.id == routine.id }
            completionHistoryByRoutineID[routine.id] = nil
            message = "Routine archived."
        }
    }

    func routine(for completion: HouseholdRoutineCompletion) -> HouseholdRoutine? {
        routines.first { $0.id == completion.routineID }
    }

    func date(for completion: HouseholdRoutineCompletion) -> Date? {
        HouseholdRoutineDay.date(from: completion.occurrenceDate, calendar: calendar)
    }

    private func replace(_ routine: HouseholdRoutine) {
        guard let index = routines.firstIndex(where: { $0.id == routine.id }) else {
            routines.insert(routine, at: 0)
            return
        }
        routines[index] = routine
    }

    private func perform(_ operation: () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        message = nil
        defer { isWorking = false }
        do {
            try await operation()
        } catch {
            message = error.localizedDescription
        }
    }

    private func performMutation(_ operation: () async throws -> Void) async {
        await perform(operation)
        guard message == HouseholdRoutineServiceError.changedElsewhere.localizedDescription,
              let householdID
        else { return }
        routines = (try? await service.fetchHouseholdRoutines(householdID: householdID)) ?? routines
    }
}
