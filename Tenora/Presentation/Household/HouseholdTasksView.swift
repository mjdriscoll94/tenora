import SwiftUI

struct HouseholdTasksView: View {
    @EnvironmentObject private var householdStore: HouseholdStore
    @EnvironmentObject private var taskStore: HouseholdTaskStore
    @State private var isAddingTask = false

    var body: some View {
        Group {
            if let household = householdStore.household {
                taskList(household)
            } else {
                ContentUnavailableView(
                    "No Household",
                    systemImage: "person.2.slash",
                    description: Text("Create or join a household before adding shared tasks.")
                )
            }
        }
        .background(TenoraScreenBackground())
        .navigationTitle("Household Tasks")
        .toolbar {
            if householdStore.household != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        isAddingTask = true
                    } label: {
                        Label("Add household task", systemImage: "plus")
                    }
                    .disabled(taskStore.isWorking)
                }
            }
        }
        .sheet(isPresented: $isAddingTask) {
            if let household = householdStore.household {
                AddHouseholdTaskView(household: household, isPresented: $isAddingTask)
                    .environmentObject(taskStore)
            }
        }
        .task(id: householdStore.household?.id) {
            await taskStore.refresh(household: householdStore.household)
        }
        .refreshable {
            await taskStore.refresh(household: householdStore.household)
        }
    }

    private func taskList(_ household: HouseholdSnapshot) -> some View {
        List {
            Section {
                Label("Shared with everyone in \(household.name)", systemImage: "person.2.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.tenoraForest)
                Text("Only tasks created here are shared. Your Today and Inbox tasks remain private.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if taskStore.tasks.isEmpty && !taskStore.isWorking {
                Section {
                    ContentUnavailableView(
                        "No Shared Tasks",
                        systemImage: "checklist",
                        description: Text("Add a task when the household needs one place to coordinate it.")
                    )
                }
            } else {
                Section("Open") {
                    ForEach(openTasks) { task in
                        taskRow(task, household: household)
                    }
                }

                if !completedTasks.isEmpty {
                    Section("Completed") {
                        ForEach(completedTasks) { task in
                            taskRow(task, household: household)
                        }
                    }
                }
            }

            if let message = taskStore.message {
                Section {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("household-task-message")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .overlay {
            if taskStore.isWorking && taskStore.tasks.isEmpty {
                ProgressView("Loading household tasks…")
                    .padding(18)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    private var openTasks: [HouseholdTask] {
        taskStore.tasks.filter { $0.status != .completed }
    }

    private var completedTasks: [HouseholdTask] {
        taskStore.tasks.filter { $0.status == .completed }
    }

    private func taskRow(_ task: HouseholdTask, household: HouseholdSnapshot) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Button {
                Task { await taskStore.setCompleted(task, completed: task.status != .completed) }
            } label: {
                Image(systemName: task.status == .completed ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(task.status == .completed ? Color.tenoraSage : Color.tenoraForest)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(task.status == .completed ? "Mark incomplete" : "Mark complete")

            NavigationLink {
                HouseholdTaskDetailView(initialTask: task, household: household)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(task.title)
                        .strikethrough(task.status == .completed)
                        .foregroundStyle(task.status == .completed ? .secondary : .primary)
                    if !task.notes.isEmpty {
                        Text(task.notes)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    HStack(spacing: 10) {
                        if let assignedTo = task.assignedTo {
                            Label(household.memberName(for: assignedTo), systemImage: "person.fill")
                        } else {
                            Label("Anyone", systemImage: "person.2")
                        }
                        if let dueAt = task.dueAt {
                            Label(dueAt.formatted(date: .abbreviated, time: .omitted), systemImage: "calendar")
                        }
                        if task.priority != .normal {
                            Label(task.priority.displayName, systemImage: "exclamationmark.circle.fill")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 3)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                Task { await taskStore.archive(task) }
            } label: {
                Label("Remove", systemImage: "archivebox")
            }
        }
        .swipeActions(edge: .leading) {
            Button {
                Task { await taskStore.setCompleted(task, completed: task.status != .completed) }
            } label: {
                Label(task.status == .completed ? "Reopen" : "Complete", systemImage: task.status == .completed ? "arrow.uturn.backward" : "checkmark")
            }
            .tint(.tenoraSage)
        }
    }
}

private struct HouseholdTaskDetailView: View {
    let initialTask: HouseholdTask
    let household: HouseholdSnapshot
    @EnvironmentObject private var store: HouseholdTaskStore
    @State private var title: String
    @State private var notes: String
    @State private var priority: HouseholdTaskPriority
    @State private var assignedTo: UUID?
    @State private var hasDueDate: Bool
    @State private var dueDate: Date
    @State private var commentDraft = ""

    init(initialTask: HouseholdTask, household: HouseholdSnapshot) {
        self.initialTask = initialTask
        self.household = household
        _title = State(initialValue: initialTask.title)
        _notes = State(initialValue: initialTask.notes)
        _priority = State(initialValue: initialTask.priority)
        _assignedTo = State(initialValue: initialTask.assignedTo)
        _hasDueDate = State(initialValue: initialTask.dueAt != nil)
        _dueDate = State(initialValue: initialTask.dueAt ?? Date())
    }

    var body: some View {
        Form {
            Section {
                Label("Shared with everyone in \(household.name)", systemImage: "person.2.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.tenoraForest)
            }

            Section("Task") {
                TextField("Task title", text: $title)
                TextField("Notes (optional)", text: $notes, axis: .vertical)
                    .lineLimit(2...6)
                Picker("Priority", selection: $priority) {
                    ForEach(HouseholdTaskPriority.allCases, id: \.self) { value in
                        Text(value.displayName).tag(value)
                    }
                }
            }

            Section("Responsibility") {
                Picker("Assigned to", selection: $assignedTo) {
                    Text("Anyone").tag(nil as UUID?)
                    ForEach(household.activeMembers) { membership in
                        Text(membership.displayName ?? "Name needed").tag(membership.userID as UUID?)
                    }
                }
                Toggle("Add due date", isOn: $hasDueDate)
                if hasDueDate {
                    DatePicker("Due", selection: $dueDate, displayedComponents: [.date])
                }
            }

            if let task = currentTask {
                Section("Status") {
                    Button {
                        Task { await store.setCompleted(task, completed: task.status != .completed) }
                    } label: {
                        Label(
                            task.status == .completed ? "Reopen Task" : "Mark Complete",
                            systemImage: task.status == .completed ? "arrow.uturn.backward" : "checkmark.circle"
                        )
                    }
                    .disabled(store.isWorking)
                }
            }

            Section("Comments") {
                if comments.isEmpty {
                    Text("No comments yet. Add context or an update for the household.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(comments) { comment in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(household.memberName(for: comment.authorUserID))
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(comment.createdAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Text(comment.body)
                                .font(.subheadline)
                        }
                        .padding(.vertical, 2)
                    }
                }

                HStack(alignment: .bottom, spacing: 10) {
                    TextField("Add a comment", text: $commentDraft, axis: .vertical)
                        .lineLimit(1...4)
                        .accessibilityIdentifier("household-task-comment")
                    Button {
                        guard let task = currentTask else { return }
                        Task {
                            if await store.addComment(commentDraft, to: task) {
                                commentDraft = ""
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.tenoraForest)
                    .disabled(
                        store.isWorking
                        || commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || commentDraft.count > 2_000
                    )
                    .accessibilityLabel("Send comment")
                }
            }

            Section("Activity") {
                if activity.isEmpty {
                    Text(store.isWorking ? "Loading activity…" : "No activity available yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(activity) { event in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: event.eventType.systemImage)
                                .foregroundStyle(Color.tenoraSage)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(household.memberName(for: event.actorUserID))
                                    .font(.subheadline.weight(.semibold))
                                Text(event.eventType.description)
                                    .font(.subheadline)
                                Text(event.occurredAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            if let message = store.message {
                Section { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(TenoraScreenBackground())
        .navigationTitle("Task Details")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    guard let task = currentTask else { return }
                    Task {
                        _ = await store.update(
                            task,
                            with: HouseholdTaskUpdate(
                                title: title,
                                notes: notes,
                                priority: priority,
                                dueAt: hasDueDate ? dueDate : nil,
                                assignedTo: assignedTo
                            )
                        )
                    }
                }
                .disabled(
                    store.isWorking
                    || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || !hasChanges
                )
            }
        }
        .task(id: initialTask.id) {
            await store.loadActivity(for: currentTask ?? initialTask)
        }
    }

    private var currentTask: HouseholdTask? {
        store.tasks.first { $0.id == initialTask.id }
    }

    private var activity: [HouseholdTaskEvent] {
        store.events(for: initialTask.id)
    }

    private var comments: [HouseholdTaskComment] {
        store.comments(for: initialTask.id)
    }

    private var hasChanges: Bool {
        guard let task = currentTask else { return false }
        return title.trimmingCharacters(in: .whitespacesAndNewlines) != task.title
            || notes.trimmingCharacters(in: .whitespacesAndNewlines) != task.notes
            || priority != task.priority
            || assignedTo != task.assignedTo
            || (hasDueDate ? dueDate : nil) != task.dueAt
    }
}

private struct AddHouseholdTaskView: View {
    let household: HouseholdSnapshot
    @Binding var isPresented: Bool
    @EnvironmentObject private var store: HouseholdTaskStore
    @State private var title = ""
    @State private var notes = ""
    @State private var priority: HouseholdTaskPriority = .normal
    @State private var assignedTo: UUID?
    @State private var hasDueDate = false
    @State private var dueDate = Date()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("This task will be shared with everyone in \(household.name).", systemImage: "person.2.fill")
                        .font(.footnote)
                        .foregroundStyle(Color.tenoraForest)
                }

                Section("Task") {
                    TextField("What needs to happen?", text: $title)
                        .accessibilityIdentifier("household-task-title")
                    TextField("Notes (optional)", text: $notes, axis: .vertical)
                        .lineLimit(2...5)
                    Picker("Priority", selection: $priority) {
                        ForEach(HouseholdTaskPriority.allCases, id: \.self) { value in
                            Text(value.displayName).tag(value)
                        }
                    }
                }

                Section("Responsibility") {
                    Picker("Assigned to", selection: $assignedTo) {
                        Text("Anyone").tag(nil as UUID?)
                        ForEach(household.activeMembers) { membership in
                            Text(membership.displayName ?? "Name needed").tag(membership.userID as UUID?)
                        }
                    }
                    Toggle("Add due date", isOn: $hasDueDate)
                    if hasDueDate {
                        DatePicker("Due", selection: $dueDate, displayedComponents: [.date])
                    }
                }

                if let message = store.message {
                    Section { Text(message).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("New Household Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { isPresented = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        Task {
                            let didCreate = await store.create(
                                title: title,
                                notes: notes,
                                priority: priority,
                                dueAt: hasDueDate ? dueDate : nil,
                                assignedTo: assignedTo
                            )
                            if didCreate { isPresented = false }
                        }
                    }
                    .disabled(store.isWorking || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
