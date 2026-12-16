import AppIntents
import SwiftData
import SwiftUI

@main
struct TenoraApp: App {
    @UIApplicationDelegateAdaptor(TenoraAppDelegate.self) private var appDelegate
    private let modelContainer: ModelContainer
    private let persistenceIssue: PersistenceIssue?
    @StateObject private var taskStore: TaskStore
    @StateObject private var calendarStore: CalendarStore
    @StateObject private var transitionStore: TransitionStore
    @StateObject private var habitStore: HabitStore
    @StateObject private var savedStore: SavedStore
    @StateObject private var appSettings: AppSettingsStore
    @StateObject private var accountStore: AccountStore
    @StateObject private var householdStore: HouseholdStore
    @StateObject private var householdTaskStore: HouseholdTaskStore
    @StateObject private var householdRoutineStore: HouseholdRoutineStore
    @StateObject private var personalSyncLifecycle: PersonalSyncLifecycleStore

    init() {
        let runtime = AppRuntime.shared
        modelContainer = runtime.container
        persistenceIssue = runtime.persistenceIssue
        _taskStore = StateObject(wrappedValue: runtime.tasks)
        _calendarStore = StateObject(wrappedValue: runtime.calendar)
        _transitionStore = StateObject(wrappedValue: runtime.transitions)
        _habitStore = StateObject(wrappedValue: runtime.habits)
        _savedStore = StateObject(wrappedValue: runtime.saved)
        _appSettings = StateObject(wrappedValue: runtime.appSettings)
        let accountProvider = AccountProviderFactory.make()
        _accountStore = StateObject(wrappedValue: AccountStore(provider: accountProvider))
        _householdStore = StateObject(wrappedValue: HouseholdStore(service: accountProvider.householdService))
        _householdTaskStore = StateObject(wrappedValue: HouseholdTaskStore(service: accountProvider.householdTaskService))
        _householdRoutineStore = StateObject(wrappedValue: HouseholdRoutineStore(service: accountProvider.householdRoutineService))
        _personalSyncLifecycle = StateObject(wrappedValue: PersonalSyncLifecycleStore(
            remote: accountProvider.personalSyncRemoteService,
            modelContext: runtime.container.mainContext,
            outbox: runtime.outbox,
            profileID: runtime.profileID,
            didApplyRemoteChanges: {
                await runtime.tasks.load()
                await runtime.habits.load()
            }
        ))
        TenoraShortcuts.updateAppShortcutParameters()
    }

    var body: some Scene {
        WindowGroup {
            TenoraRootView(persistenceIssue: persistenceIssue)
                .environmentObject(taskStore)
                .environmentObject(calendarStore)
                .environmentObject(transitionStore)
                .environmentObject(habitStore)
                .environmentObject(savedStore)
                .environmentObject(appSettings)
                .environmentObject(accountStore)
                .environmentObject(householdStore)
                .environmentObject(householdTaskStore)
                .environmentObject(householdRoutineStore)
                .environmentObject(personalSyncLifecycle)
                .task { await accountStore.restore() }
        }
        .modelContainer(modelContainer)
        .commands { TenoraCommands() }
    }
}

private struct TenoraRootView: View {
    let persistenceIssue: PersistenceIssue?
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var accountStore: AccountStore
    @EnvironmentObject private var personalSyncLifecycle: PersonalSyncLifecycleStore
    @State private var pendingPersonalSyncTask: Task<Void, Never>?

    @ViewBuilder
    var body: some View {
        Group {
            #if DEBUG
            if requiresAccountPrivacyGate {
                AccountProfileGateView()
            } else if ProcessInfo.processInfo.arguments.contains("-habit-tracker-test") {
                NavigationStack { HabitDashboardView() }
                    .environmentObject(HabitStore.preview(.partial))
            } else if let persistenceIssue {
                PersistenceRecoveryView(issue: persistenceIssue)
            } else {
                standardRoot
            }
            #else
            if requiresAccountPrivacyGate {
                AccountProfileGateView()
            } else if let persistenceIssue {
                PersistenceRecoveryView(issue: persistenceIssue)
            } else {
                standardRoot
            }
            #endif
        }
        .task(id: lifecycleTaskID) {
            guard scenePhase == .active else { return }
            await personalSyncLifecycle.synchronize(accountUserID: accountStore.authenticatedAdult?.userID)
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(60))
                } catch {
                    return
                }
                guard !Task.isCancelled, scenePhase == .active else { return }
                await personalSyncLifecycle.synchronize(
                    accountUserID: accountStore.authenticatedAdult?.userID
                )
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .tenoraPersonalDataDidChange)) { _ in
            guard scenePhase == .active else { return }
            pendingPersonalSyncTask?.cancel()
            pendingPersonalSyncTask = Task {
                do {
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                await personalSyncLifecycle.synchronize(
                    accountUserID: accountStore.authenticatedAdult?.userID
                )
            }
        }
        .onChange(of: requiresAccountPrivacyGate, initial: true) { _, gated in
            let group = UserDefaults(suiteName: SavedPaths.group)
            if gated { group?.removeObject(forKey: SavedPaths.activeProfileKey) }
            else if AppRuntime.shared.saved.ready { group?.set(AppRuntime.shared.profileID.rawValue, forKey: SavedPaths.activeProfileKey) }
        }
        .preferredColorScheme(savedTestAppearance)
        .onDisappear {
            pendingPersonalSyncTask?.cancel()
            pendingPersonalSyncTask = nil
        }
    }

    private var savedTestAppearance: ColorScheme? {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-ui-testing"), ProcessInfo.processInfo.arguments.contains("-saved-dark-mode") { return .dark }
        #endif
        return nil
    }

    private var lifecycleTaskID: String {
        "\(scenePhase)-\(accountStore.authenticatedAdult?.userID.uuidString ?? "signed-out")"
    }

    private var requiresAccountPrivacyGate: Bool {
        switch accountStore.state {
        case .needsAssociation, .profileSwitchRequired:
            return true
        default:
            return false
        }
    }

    @ViewBuilder
    private var standardRoot: some View {
        if TenoraFeatures.agentBridgeEnabled {
            AgentAccountRootView()
        } else {
            RootTabView()
        }
    }
}

private struct PersistenceRecoveryView: View {
    let issue: PersistenceIssue
    @State private var showingDetails = false

    var body: some View {
        NavigationStack {
            ZStack {
                TenoraScreenBackground()
                VStack(spacing: 20) {
                    Image(systemName: "externaldrive.badge.exclamationmark")
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundStyle(Color.tenoraCopper)
                    Text(issue.title)
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                    Text(issue.message)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Text("Do not reinstall or delete the app. Restart once, then contact Tenora support if this screen returns.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Show technical details") { showingDetails = true }
                        .buttonStyle(TenoraSecondaryButtonStyle())
                }
                .padding(32)
            }
            .navigationTitle("Data Recovery")
            .alert("Technical details", isPresented: $showingDetails) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(issue.technicalDetails)
            }
        }
    }
}

private struct AgentAccountRootView: View {
    @ObservedObject private var bridge = AgentBridgeSyncService.shared
    @EnvironmentObject private var settings: AppSettingsStore

    var body: some View {
        Group {
            if bridge.configuration != nil, !bridge.isConnected, !settings.onboardingCompleted {
                AccountOnboardingView(onContinueOffline: { settings.onboardingCompleted = true })
            } else {
                RootTabView()
            }
        }
        .task { await bridge.warmUp() }
    }
}

private struct AccountOnboardingView: View {
    @EnvironmentObject private var taskStore: TaskStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @ObservedObject private var bridge = AgentBridgeSyncService.shared
    @EnvironmentObject private var settings: AppSettingsStore
    let onContinueOffline: () -> Void

    var body: some View {
        ZStack {
            TenoraScreenBackground()
            VStack(spacing: 24) {
                Spacer()
                Image("TenoraLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 132, height: 132)
                    .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 22, y: 12)
                    .accessibilityHidden(true)

                VStack(spacing: 10) {
                    Text("Welcome to Tenora")
                        .font(.largeTitle.bold())
                    Text("Keep your place, return to what matters, and securely connect your own ChatGPT account when you choose.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                VStack(spacing: 12) {
                    Button("Create Tenora account") { authorize(.signUp) }
                        .buttonStyle(TenoraPrimaryButtonStyle())
                        .disabled(bridge.isConnecting)
                    Button("Sign in") { authorize(.signIn) }
                        .buttonStyle(TenoraSecondaryButtonStyle())
                        .disabled(bridge.isConnecting)
                    Button("Continue without an account") { onContinueOffline() }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .disabled(bridge.isConnecting)
                }

                if bridge.isConnecting {
                    ProgressView("Opening secure sign-in…")
                } else if let error = bridge.errorMessage {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                Text("Your password is handled by Tenora's secure identity provider and is never stored in the app.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Spacer()
            }
            .padding(32)
        }
    }

    private func authorize(_ mode: AgentBridgeAuthorizationMode) {
        Task {
            guard await bridge.connect(mode: mode) else { return }
            await bridge.syncNow(tasks: taskStore.tasks, events: calendarStore.events, focusedTaskID: taskStore.focusedTaskID)
            settings.onboardingCompleted = true
        }
    }
}
