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
