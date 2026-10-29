import Foundation

@MainActor
final class HouseholdTaskStore: ObservableObject {
    @Published private(set) var tasks: [HouseholdTask] = []
    @Published private(set) var eventsByTaskID: [UUID: [HouseholdTaskEvent]] = [:]
    @Published private(set) var commentsByTaskID: [UUID: [HouseholdTaskComment]] = [:]
    @Published private(set) var isWorking = false
    @Published var message: String?

    let isConfigured: Bool
    private let service: any HouseholdTaskService
    private var householdID: UUID?

    init(service: any HouseholdTaskService) {
        self.service = service
        isConfigured = service.isConfigured
    }

    func refresh(household: HouseholdSnapshot?) async {
        householdID = household?.id
        guard let householdID else {
            tasks = []
            eventsByTaskID = [:]
            commentsByTaskID = [:]
            message = nil
            return
        }
        await perform {
            tasks = try await service.fetchHouseholdTasks(householdID: householdID)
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
