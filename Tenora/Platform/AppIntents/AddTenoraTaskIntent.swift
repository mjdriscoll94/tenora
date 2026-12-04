import AppIntents
import Foundation

struct AddTenoraTaskIntent: AppIntent {
    static var title: LocalizedStringResource = "Add task to Tenora"
    static var description = IntentDescription("Capture something you want Tenora to remember.")
    static var openAppWhenRun: Bool = false

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Task title", requestValueDialog: "What do you need to remember?")
    var title: String

    @Parameter(title: "Notes")
    var notes: String?

    @Parameter(title: "Keep in front today")
    var keepInFrontToday: Bool?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$title) to Tenora") {
            \.$notes
            \.$keepInFrontToday
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let runtime = AppRuntime.shared
        guard runtime.persistenceIssue == nil else { throw CaptureError.storageUnavailable }
        return try await perform(using: runtime.tasks)
    }

    @MainActor
    func perform(using tasks: TaskStore) async throws -> some IntentResult & ProvidesDialog {
        let saved = await tasks.createTask(
            title: title,
            notes: notes ?? "",
            source: .shortcut,
            visibility: keepInFrontToday == true ? .today : .inbox
        )
        guard saved else { throw CaptureError.couldNotSave }
        return .result(dialog: "Added to Tenora")
    }

    enum CaptureError: LocalizedError {
        case couldNotSave
        case storageUnavailable

        var errorDescription: String? {
            switch self {
            case .couldNotSave:
                "Tenora couldn't save this task. Check the title and try again."
            case .storageUnavailable:
                "Tenora couldn't open your saved data. Open Tenora to check your data before trying again."
            }
        }
    }
}

struct TenoraShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddTenoraTaskIntent(), phrases: [
            "Add a task to \(.applicationName)",
            "Remember something in \(.applicationName)"
        ], shortTitle: "Remember something", systemImageName: "plus.circle")
        AppShortcut(intent: SaveTenoraThoughtIntent(), phrases: [
            "Save a thought in \(.applicationName)",
            "Capture a thought in \(.applicationName)"
        ], shortTitle: "Save a thought", systemImageName: "bookmark")
    }
}

struct SaveTenoraThoughtIntent: AppIntent {
    static var title: LocalizedStringResource = "Save a thought in Tenora"
    static var description = IntentDescription("Save a private thought without creating a task.")
    static var openAppWhenRun = true
    @Parameter(title: "Thought", requestValueDialog: "What's on your mind?") var text: String
    static var parameterSummary: some ParameterSummary { Summary("Save \(\.$text) in Tenora") }
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let runtime = AppRuntime.shared
        guard runtime.profileID == UserDefaultsProfileRepository().activeProfileID,
              UserDefaults(suiteName: SavedPaths.group)?.string(forKey: SavedPaths.activeProfileKey) == runtime.profileID.rawValue,
              runtime.saved.add(text) else { throw SavedIntentError.couldNotSave }
        return .result(dialog: "Saved privately in Tenora. Your place is held.")
    }
    enum SavedIntentError: LocalizedError {
        case couldNotSave
        var errorDescription: String? { "Tenora couldn't save this thought. Open Saved and try again." }
    }
}
