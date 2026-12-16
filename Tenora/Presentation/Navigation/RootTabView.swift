import SwiftUI

struct RootTabView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @EnvironmentObject private var settings: AppSettingsStore
    @EnvironmentObject private var taskStore: TaskStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var transitionStore: TransitionStore
    @EnvironmentObject private var habitStore: HabitStore
    @EnvironmentObject private var savedStore: SavedStore
    @State private var isAddingTask = false
    @State private var isAddingThought = false
    @State private var isShowingSettings = false
    @State private var openedCapture: SavedCapture?
    @ObservedObject private var reminders = ReminderService.shared
    @State private var openedTask: TenoraTask?
    @State private var openedHabit: Habit?
    @State private var captureTitle = ""
    @State private var selectedSection: TenoraSection = .today
    @State private var splitViewVisibility: NavigationSplitViewVisibility = .all
    @State private var missingTask = false
    @State private var showingResume = false
    @State private var returnSince: Date?
    @State private var householdInvitation: HouseholdInvitationRoute?

    var body: some View {
        Group {
            if usesSidebarNavigation {
                regularWidthNavigation
            } else {
                compactNavigation
            }
        }
        .sheet(isPresented: $isAddingTask) {
            AddTaskView(initialTitle: captureTitle, onResume: { selectedSection = .today })
        }
        .sheet(isPresented: $isAddingThought, onDismiss: { Task { await savedStore.processPhotoText() } }) { SavedComposerView() }
        .sheet(isPresented: $isShowingSettings) {
            NavigationStack {
                SettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { isShowingSettings = false }
                        }
                    }
            }
        }
        .sheet(item: $openedCapture) { capture in NavigationStack { SavedDetailView(id: capture.id) } }
        .tint(.tenoraForest)
        .toolbarBackground(Color.tenoraCard, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
        .sheet(isPresented: $showingResume) {
            LostTrackRecoveryView(
                since: returnSince,
                availableMinutes: calendarStore.availability?.availableMinutes,
                capacityMode: currentCapacityMode,
                onRecover: { selectedSection = .today }
            )
        }
        .onOpenURL { url in
            guard let route = TenoraRoute(url: url) else { return }
            showingResume = false
            Task {
                await taskStore.load()
                switch route {
                case .capture(let title):
                    openedTask = nil
                    captureTitle = title
                    isAddingTask = true
                case .task(let id):
                    isAddingTask = false
                    openedTask = taskStore.tasks.first { $0.id == id }
                    missingTask = openedTask == nil
                case .today: selectedSection = .today
                case .saved(let id):
                    isAddingThought = false
                    selectedSection = .saved
                    if let id { openedCapture = savedStore.capture(id) }
                case .thought(let text):
                    var draft = savedStore.draft
                    if !text.isEmpty { draft.text += (draft.text.isEmpty ? "" : "\n\n") + text }
                    savedStore.updateDraft(draft)
                    isAddingThought = true
                case .habits: selectedSection = .habits
                case .habit(let id):
                    await habitStore.load()
                    selectedSection = .habits
                    openedHabit = habitStore.habits.first { $0.id == id }
                case .householdInvitation(let token):
                    householdInvitation = HouseholdInvitationRoute(token: token)
                }
            }
        }
        .alert("This task is no longer available", isPresented: $missingTask) { Button("OK", role: .cancel) {} }
        .sheet(item: $openedTask) { task in NavigationStack { TaskDetailView(task: task) } }
        .sheet(item: $openedHabit) { habit in NavigationStack { HabitDetailView(habit: habit) } }
        .sheet(item: $householdInvitation) { invitation in
            NavigationStack { HouseholdSettingsView(initialInvitationToken: invitation.token) }
        }
        .onChange(of: reminders.openedTaskID) { _, id in
            guard let id else { return }
            showingResume = false
            Task {
                await taskStore.load()
                openedTask = taskStore.tasks.first { $0.id == id }
                reminders.openedTaskID = nil
            }
        }
        .onChange(of: reminders.openedHabitID) { _, id in
            guard let id else { return }
            Task {
                await habitStore.load()
                selectedSection = .habits
                openedHabit = habitStore.habits.first { $0.id == id }
                reminders.openedHabitID = nil
            }
        }
        .onChange(of: reminders.openedCaptureID) { _, id in
            guard let id else { return }
            showingResume = false
            selectedSection = .saved
            openedCapture = savedStore.capture(id).flatMap { $0.deletedAt == nil ? $0 : nil }
            reminders.openedCaptureID = nil
        }
        .onChange(of: settings.legacyWorkStart) { _, _ in Task { await calendarStore.refresh() } }
        .onChange(of: settings.legacyWorkEnd) { _, _ in Task { await calendarStore.refresh() } }
        .onChange(of: settings.workingScheduleJSON) { _, _ in Task { await calendarStore.refresh(); await taskStore.load() } }
        .onReceive(NotificationCenter.default.publisher(for: TenoraCommand.newTask)) { _ in
            presentCapture()
        }
        .onReceive(NotificationCenter.default.publisher(for: TenoraCommand.newThought)) { _ in
            isAddingThought = true
        }
        .onReceive(NotificationCenter.default.publisher(for: TenoraCommand.showSettings)) { _ in
            isShowingSettings = true
        }
        .onReceive(NotificationCenter.default.publisher(for: TenoraCommand.selectSection)) { notification in
            guard let rawValue = notification.object as? String,
                  let section = TenoraSection(rawValue: rawValue) else { return }
            selectedSection = section
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { settings.lastLeft = Date().timeIntervalSince1970; _ = savedStore.flushDraft() }
        }
        .task(id: scenePhase) {
            await handleScenePhase()
        }
    }

    private var usesSidebarNavigation: Bool {
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-ui-testing-compact-navigation") {
            return false
        }
#endif
        return horizontalSizeClass == .regular
    }

    private var currentCapacityMode: TaskCapacityMode {
        settings.capacityMode(at: Date())
    }

    private var compactNavigation: some View {
        TabView(selection: $selectedSection) {
            ForEach(TenoraSection.allCases) { section in
                sectionNavigation(section)
                    .tabItem { Label(section.title, systemImage: section.systemImage) }
                    .tag(section)
            }
        }
        // Keep the tab presentation tied to the compact layout even when this
        // branch is exercised in an iPad test or a window is actively resizing.
        .environment(\.horizontalSizeClass, .compact)
        .toolbarBackground(Color.tenoraCard, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
    }

    private var regularWidthNavigation: some View {
        NavigationSplitView(columnVisibility: $splitViewVisibility) {
            List(TenoraSection.allCases, selection: sidebarSelection) { section in
                Label(section.title, systemImage: section.systemImage)
                    .tag(section)
                    .accessibilityIdentifier("tenora.section.\(section.rawValue)")
            }
            .listStyle(.sidebar)
            .navigationTitle("Tenora")
            .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 300)
            .accessibilityIdentifier("tenora.sidebar")
        } detail: {
            sectionNavigation(selectedSection)
        }
        .navigationSplitViewStyle(.balanced)
    }

    private var sidebarSelection: Binding<TenoraSection?> {
        Binding(
            get: { selectedSection },
            set: { selection in
                if let selection { selectedSection = selection }
            }
        )
    }

    @ViewBuilder
    private func sectionNavigation(_ section: TenoraSection) -> some View {
        NavigationStack {
            switch section {
            case .today:
                TodayView(onAddTask: presentCapture)
                    .toolbar { addButton }
            case .inbox:
                InboxView()
                    .toolbar { addButton }
            case .saved:
                SavedView()
                    .toolbar { settingsButton }
            case .calendar:
                CalendarView()
                    .toolbar { addButton }
            case .habits:
                HabitDashboardView()
                    .toolbar { settingsButton }
            }
        }
        .id(section)
    }

    private func presentCapture() {
        captureTitle = ""
        isAddingTask = true
    }

    private func handleScenePhase() async {
        guard scenePhase == .active else { return }
        if TenoraFeatures.agentBridgeEnabled { await AgentBridgeSyncService.shared.warmUp() }
        await taskStore.load()
        await habitStore.load()
        await habitStore.drainWidgetActions()
        savedStore.purgeExpired()
        savedStore.importIncoming()
        Task { await savedStore.processPhotoText() }
        await reminders.synchronizeCaptures(savedStore.captures, profileID: savedStore.repository.profileID)
        if let id = reminders.openedCaptureID {
            selectedSection = .saved
            openedCapture = savedStore.capture(id).flatMap { $0.deletedAt == nil ? $0 : nil }
            reminders.openedCaptureID = nil
        }
        if shouldOfferRecovery {
            returnSince = Date(timeIntervalSince1970: settings.lastLeft)
            showingResume = true
        }
        settings.lastLeft = 0
        repeat {
            await taskStore.load()
            await habitStore.load()
            await habitStore.drainWidgetActions()
            await calendarStore.refresh()
            await taskStore.resolveReturnTriggers(events: calendarStore.events, availability: calendarStore.availability)
            await transitionStore.synchronize(events: calendarStore.events)
            await reminders.drainActions()
            savedStore.importIncoming()
            Task { await savedStore.processPhotoText() }
            await reminders.synchronizeCaptures(savedStore.captures, profileID: savedStore.repository.profileID)
            if let id = reminders.openedTaskID {
                openedTask = taskStore.tasks.first { $0.id == id }
                reminders.openedTaskID = nil
            }
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
        } while !Task.isCancelled
    }

    private var shouldOfferRecovery: Bool {
        settings.shouldOfferRecovery(now: Date())
            && taskStore.resumeTask != nil
            && !isAddingTask
            && !isAddingThought
            && openedCapture == nil
            && openedTask == nil
            && reminders.openedTaskID == nil
    }

    @ToolbarContentBuilder
    private var addButton: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            NavigationLink { SettingsView() } label: { Label("Settings", systemImage: "gearshape") }
        }
        ToolbarItem(placement: .primaryAction) {
            Button(action: presentCapture) {
                Label("Add task", systemImage: "plus")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button { isAddingThought = true } label: { Label("Capture a thought", systemImage: "square.and.pencil") }
        }
    }

    @ToolbarContentBuilder
    private var settingsButton: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            NavigationLink { SettingsView() } label: { Label("Settings", systemImage: "gearshape") }
        }
        ToolbarItem(placement: .topBarTrailing) {
            if selectedSection != .saved {
                Button { isAddingThought = true } label: { Label("Capture a thought", systemImage: "square.and.pencil") }
            }
        }
    }
}

enum TenoraSection: String, CaseIterable, Identifiable {
    case today
    case inbox
    case saved
    case calendar
    case habits

    var id: Self { self }

    var title: String {
        switch self {
        case .today: "Today"
        case .inbox: "Inbox"
        case .saved: "Saved"
        case .calendar: "Calendar"
        case .habits: "Habits"
        }
    }

    var systemImage: String {
        switch self {
        case .today: "sun.max"
        case .inbox: "tray"
        case .saved: "bookmark"
        case .calendar: "calendar"
        case .habits: "checkmark.circle"
        }
    }
}

private struct HouseholdInvitationRoute: Identifiable {
    let token: String
    var id: String { token }
}
