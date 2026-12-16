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
                if !keptInFrontTasks.isEmpty {
                    Section("Kept in Front for Me") {
                        ForEach(keptInFrontTasks) { task in
                            taskRow(task, household: household)
                        }
                    }
                }

                if !openTasks.isEmpty {
                    Section("Open") {
                        ForEach(openTasks) { task in
                            taskRow(task, household: household)
                        }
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
        .tenoraAdaptiveScrollContent(maxWidth: 820)
        .scrollContentBackground(.hidden)
        .overlay {
            if taskStore.isWorking && taskStore.tasks.isEmpty {
                ProgressView("Loading household tasks…")
                    .padding(18)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    private var keptInFrontTasks: [HouseholdTask] {
        taskStore.tasks.filter {
            $0.status != .completed && taskStore.isKeptInFront($0)
        }
    }

    private var openTasks: [HouseholdTask] {
        taskStore.tasks.filter {
            $0.status != .completed && !taskStore.isKeptInFront($0)
        }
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
                    HStack(spacing: 6) {
                        Text(task.title)
                            .strikethrough(task.status == .completed)
                            .foregroundStyle(task.status == .completed ? .secondary : .primary)
                        if taskStore.isKeptInFront(task) && task.status != .completed {
                            Image(systemName: "pin.fill")
                                .font(.caption)
                                .foregroundStyle(Color.tenoraForest)
                                .accessibilityLabel("Kept in front for me")
                        }
                    }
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
            if task.status != .completed {
                Button {
                    Task {
                        await taskStore.setKeepInFront(
                            !taskStore.isKeptInFront(task),
                            for: task
                        )
                    }
                } label: {
                    Label(
                        taskStore.isKeptInFront(task) ? "Unpin" : "Keep Today",
                        systemImage: taskStore.isKeptInFront(task) ? "pin.slash" : "pin"
                    )
                }
                .tint(.tenoraForest)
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
                Section("My Attention") {
                    Button {
                        Task {
                            await store.setKeepInFront(
                                !store.isKeptInFront(task),
                                for: task
                            )
                        }
                    } label: {
                        Label(
                            store.isKeptInFront(task) ? "Stop Keeping in Front" : "Keep in Front Today",
                            systemImage: store.isKeptInFront(task) ? "pin.slash" : "pin"
                        )
                    }
                    .disabled(store.isWorking || task.status == .completed)

                    Text("This is private to your account. Other household members cannot see or change it.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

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
        .tenoraAdaptiveScrollContent(maxWidth: 760)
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
            .tenoraAdaptiveScrollContent(maxWidth: 760)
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

struct HouseholdRoutinesView: View {
    @EnvironmentObject private var householdStore: HouseholdStore
    @EnvironmentObject private var routineStore: HouseholdRoutineStore
    @State private var isAddingRoutine = false

    var body: some View {
        Group {
            if let household = householdStore.household {
                routineList(household)
            } else {
                ContentUnavailableView(
                    "No Household",
                    systemImage: "person.2.slash",
                    description: Text("Create or join a household before adding shared routines.")
                )
            }
        }
        .background(TenoraScreenBackground())
        .navigationTitle("Household Routines")
        .toolbar {
            if householdStore.household != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        isAddingRoutine = true
                    } label: {
                        Label("Add household routine", systemImage: "plus")
                    }
                    .disabled(routineStore.isWorking)
                }
            }
        }
        .sheet(isPresented: $isAddingRoutine) {
            if let household = householdStore.household {
                AddHouseholdRoutineView(household: household, isPresented: $isAddingRoutine)
                    .environmentObject(routineStore)
            }
        }
        .task(id: householdStore.household?.id) {
            await routineStore.refresh(household: householdStore.household)
        }
        .refreshable {
            await routineStore.refresh(household: householdStore.household)
        }
    }

    private func routineList(_ household: HouseholdSnapshot) -> some View {
        List {
            Section {
                Label("Recurring responsibilities for \(household.name)", systemImage: "repeat.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.tenoraForest)
                Text("Only routines created here are shared. Your personal habits and their history remain private.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Due Today") {
                if routineStore.dueRoutines.isEmpty && !routineStore.isWorking {
                    Text("Nothing is scheduled for today.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(routineStore.dueRoutines) { routine in
                        routineRow(routine, household: household, allowsCompletion: true)
                    }
                }
            }

            if !routineStore.otherActiveRoutines.isEmpty {
                Section("Other Active Routines") {
                    ForEach(routineStore.otherActiveRoutines) { routine in
                        routineRow(routine, household: household, allowsCompletion: false)
                    }
                }
            }

            if !routineStore.pausedRoutines.isEmpty {
                Section("Paused") {
                    ForEach(routineStore.pausedRoutines) { routine in
                        routineRow(routine, household: household, allowsCompletion: false)
                    }
                }
            }

            let recent = Array(routineStore.recentCompletions.prefix(10))
            if !recent.isEmpty {
                Section("Recent Completions") {
                    ForEach(recent) { completion in
                        if let routine = routineStore.routine(for: completion) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(routine.title)
                                    .font(.subheadline.weight(.semibold))
                                HStack(spacing: 5) {
                                    Text(household.memberName(for: completion.completedBy))
                                    if let date = routineStore.date(for: completion) {
                                        Text("•")
                                        Text(date.formatted(date: .abbreviated, time: .omitted))
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }

            if let message = routineStore.message {
                Section {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("household-routine-message")
                }
            }
        }
        .tenoraAdaptiveScrollContent(maxWidth: 820)
        .scrollContentBackground(.hidden)
        .overlay {
            if routineStore.isWorking && routineStore.routines.isEmpty {
                ProgressView("Loading household routines…")
                    .padding(18)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    private func routineRow(
        _ routine: HouseholdRoutine,
        household: HouseholdSnapshot,
        allowsCompletion: Bool
    ) -> some View {
        let completion = routineStore.completion(for: routine)
        return HStack(alignment: .top, spacing: 12) {
            if allowsCompletion {
                Button {
                    Task { await routineStore.toggleCompletion(for: routine) }
                } label: {
                    Image(systemName: completion == nil ? "circle" : "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(completion == nil ? Color.tenoraForest : Color.tenoraSage)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(completion == nil ? "Mark complete" : "Reopen for today")
            } else {
                Image(systemName: routine.status == .paused ? "pause.circle" : "calendar.badge.clock")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }

            NavigationLink {
                HouseholdRoutineDetailView(initialRoutine: routine, household: household)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(routine.title)
                        .strikethrough(completion != nil)
                        .foregroundStyle(completion == nil ? .primary : .secondary)
                    if !routine.notes.isEmpty {
                        Text(routine.notes)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    HStack(spacing: 10) {
                        Label(routine.scheduleDescription(), systemImage: "calendar")
                        if let assignedTo = routine.assignedTo {
                            Label(household.memberName(for: assignedTo), systemImage: "person.fill")
                        } else {
                            Label("Anyone", systemImage: "person.2")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    if let completion {
                        Text("Completed by \(household.memberName(for: completion.completedBy))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.tenoraSage)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 3)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                Task { await routineStore.archive(routine) }
            } label: {
                Label("Archive", systemImage: "archivebox")
            }
        }
        .swipeActions(edge: .leading) {
            Button {
                Task { await routineStore.setPaused(routine, paused: routine.status == .active) }
            } label: {
                Label(routine.status == .active ? "Pause" : "Resume", systemImage: routine.status == .active ? "pause" : "play")
            }
            .tint(.tenoraSage)
        }
    }
}

private struct HouseholdRoutineDetailView: View {
    let initialRoutine: HouseholdRoutine
    let household: HouseholdSnapshot
    @EnvironmentObject private var store: HouseholdRoutineStore
    @State private var title: String
    @State private var notes: String
    @State private var assignedTo: UUID?
    @State private var weekdays: Set<Int>
    private let calendar = Calendar.current

    init(initialRoutine: HouseholdRoutine, household: HouseholdSnapshot) {
        self.initialRoutine = initialRoutine
        self.household = household
        _title = State(initialValue: initialRoutine.title)
        _notes = State(initialValue: initialRoutine.notes)
        _assignedTo = State(initialValue: initialRoutine.assignedTo)
        _weekdays = State(initialValue: Set(initialRoutine.weekdays))
    }

    var body: some View {
        Form {
            Section {
                Label("Shared with everyone in \(household.name)", systemImage: "person.2.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.tenoraForest)
                Text("Editing this routine does not change or share anyone's personal habits.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Routine") {
                TextField("Routine name", text: $title)
                    .accessibilityIdentifier("household-routine-detail-title")
                TextField("Notes (optional)", text: $notes, axis: .vertical)
                    .lineLimit(2...6)
                if notes.count > 4_000 {
                    Text("Keep notes under 4,000 characters.")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            Section("Schedule") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 8) {
                    ForEach(weekdayChoices, id: \.weekday) { choice in
                        Button {
                            if weekdays.contains(choice.weekday) {
                                weekdays.remove(choice.weekday)
                            } else {
                                weekdays.insert(choice.weekday)
                            }
                        } label: {
                            Text(choice.symbol)
                                .font(.caption.weight(.semibold))
                                .frame(width: 34, height: 34)
                                .background(
                                    weekdays.contains(choice.weekday) ? Color.tenoraForest : Color.tenoraSage.opacity(0.14),
                                    in: Circle()
                                )
                                .foregroundStyle(weekdays.contains(choice.weekday) ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(choice.name)
                        .accessibilityValue(weekdays.contains(choice.weekday) ? "Selected" : "Not selected")
                    }
                }
                if weekdays.isEmpty {
                    Text("Choose at least one day.")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            Section("Responsibility") {
                Picker("Assigned to", selection: $assignedTo) {
                    Text("Anyone").tag(nil as UUID?)
                    ForEach(household.activeMembers) { membership in
                        Text(membership.displayName ?? "Name needed").tag(membership.userID as UUID?)
                    }
                }
            }

            if let routine = currentRoutine {
                Section("Status") {
                    Button {
                        Task { await store.setPaused(routine, paused: routine.status == .active) }
                    } label: {
                        Label(
                            routine.status == .active ? "Pause Routine" : "Resume Routine",
                            systemImage: routine.status == .active ? "pause.circle" : "play.circle"
                        )
                    }
                    .disabled(store.isWorking)

                    if routine.isDue(on: store.referenceDate, calendar: calendar) {
                        let isComplete = store.completion(for: routine) != nil
                        Button {
                            Task { await store.toggleCompletion(for: routine) }
                        } label: {
                            Label(
                                isComplete ? "Reopen for Today" : "Mark Complete Today",
                                systemImage: isComplete ? "arrow.uturn.backward.circle" : "checkmark.circle"
                            )
                        }
                        .disabled(store.isWorking)
                    }
                }
            }

            Section("Completion History") {
                if history.isEmpty {
                    Text(store.isWorking ? "Loading history…" : "No completions yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(history) { completion in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(household.memberName(for: completion.completedBy))
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                if let date = store.date(for: completion) {
                                    Text(date.formatted(date: .abbreviated, time: .omitted))
                                        .font(.subheadline)
                                }
                            }
                            Text("Checked off \(completion.completedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            if let message = store.message {
                Section { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .tenoraAdaptiveScrollContent(maxWidth: 760)
        .scrollContentBackground(.hidden)
        .background(TenoraScreenBackground())
        .navigationTitle("Routine Details")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    guard let routine = currentRoutine else { return }
                    Task {
                        _ = await store.update(
                            routine,
                            with: HouseholdRoutineUpdate(
                                title: title,
                                notes: notes,
                                weekdays: Array(weekdays),
                                assignedTo: assignedTo
                            )
                        )
                    }
                }
                .disabled(
                    store.isWorking
                    || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || title.trimmingCharacters(in: .whitespacesAndNewlines).count > 200
                    || notes.trimmingCharacters(in: .whitespacesAndNewlines).count > 4_000
                    || weekdays.isEmpty
                    || !hasChanges
                )
            }
        }
        .task(id: initialRoutine.id) {
            await store.loadHistory(for: currentRoutine ?? initialRoutine)
        }
    }

    private var currentRoutine: HouseholdRoutine? {
        store.routines.first { $0.id == initialRoutine.id }
    }

    private var history: [HouseholdRoutineCompletion] {
        store.history(for: initialRoutine.id)
    }

    private var hasChanges: Bool {
        guard let routine = currentRoutine else { return false }
        return title.trimmingCharacters(in: .whitespacesAndNewlines) != routine.title
            || notes.trimmingCharacters(in: .whitespacesAndNewlines) != routine.notes
            || weekdays != Set(routine.weekdays)
            || assignedTo != routine.assignedTo
    }

    private var weekdayChoices: [(weekday: Int, symbol: String, name: String)] {
        (0..<7).map { offset in
            let weekday = (calendar.firstWeekday - 1 + offset) % 7 + 1
            return (
                weekday,
                calendar.veryShortWeekdaySymbols[weekday - 1],
                calendar.weekdaySymbols[weekday - 1]
            )
        }
    }
}

private struct AddHouseholdRoutineView: View {
    let household: HouseholdSnapshot
    @Binding var isPresented: Bool
    @EnvironmentObject private var store: HouseholdRoutineStore
    @State private var title = ""
    @State private var notes = ""
    @State private var assignedTo: UUID?
    @State private var weekdays = Set(1...7)
    private let calendar = Calendar.current

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("This routine will be shared with everyone in \(household.name).", systemImage: "person.2.fill")
                        .font(.footnote)
                        .foregroundStyle(Color.tenoraForest)
                }

                Section("Routine") {
                    TextField("What repeats?", text: $title)
                        .accessibilityIdentifier("household-routine-title")
                    TextField("Notes (optional)", text: $notes, axis: .vertical)
                        .lineLimit(2...5)
                    if notes.count > 4_000 {
                        Text("Keep notes under 4,000 characters.")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                Section("Schedule") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 8) {
                        ForEach(weekdayChoices, id: \.weekday) { choice in
                            Button {
                                if weekdays.contains(choice.weekday) {
                                    weekdays.remove(choice.weekday)
                                } else {
                                    weekdays.insert(choice.weekday)
                                }
                            } label: {
                                Text(choice.symbol)
                                    .font(.caption.weight(.semibold))
                                    .frame(width: 34, height: 34)
                                    .background(
                                        weekdays.contains(choice.weekday) ? Color.tenoraForest : Color.tenoraSage.opacity(0.14),
                                        in: Circle()
                                    )
                                    .foregroundStyle(weekdays.contains(choice.weekday) ? .white : .primary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(choice.name)
                            .accessibilityValue(weekdays.contains(choice.weekday) ? "Selected" : "Not selected")
                        }
                    }
                    if weekdays.isEmpty {
                        Text("Choose at least one day.")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                Section("Responsibility") {
                    Picker("Assigned to", selection: $assignedTo) {
                        Text("Anyone").tag(nil as UUID?)
                        ForEach(household.activeMembers) { membership in
                            Text(membership.displayName ?? "Name needed").tag(membership.userID as UUID?)
                        }
                    }
                }

                if let message = store.message {
                    Section { Text(message).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            .tenoraAdaptiveScrollContent(maxWidth: 760)
            .navigationTitle("New Household Routine")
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
                                weekdays: weekdays,
                                assignedTo: assignedTo
                            )
                            if didCreate { isPresented = false }
                        }
                    }
                    .disabled(
                        store.isWorking
                        || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || title.trimmingCharacters(in: .whitespacesAndNewlines).count > 200
                        || notes.trimmingCharacters(in: .whitespacesAndNewlines).count > 4_000
                        || weekdays.isEmpty
                    )
                }
            }
        }
    }

    private var weekdayChoices: [(weekday: Int, symbol: String, name: String)] {
        (0..<7).map { offset in
            let weekday = (calendar.firstWeekday - 1 + offset) % 7 + 1
            return (
                weekday,
                calendar.veryShortWeekdaySymbols[weekday - 1],
                calendar.weekdaySymbols[weekday - 1]
            )
        }
    }
}
