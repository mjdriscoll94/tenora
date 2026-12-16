import AppIntents
import Foundation

struct AddTenoraTaskIntent: AppIntent {
    static var title: LocalizedStringResource = "Add task to Tenora"
    static var description = IntentDescription("Capture something you want Tenora to remember.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Task title", requestValueDialog: "What do you need to remember?")
    var title: String

    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$title) to Tenora") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        await AppRuntime.shared.tasks.load()
        let saved = await AppRuntime.shared.tasks.createTask(title: title, source: .shortcut)
        guard saved else { throw CaptureError.couldNotSave }
        if let current = AppRuntime.shared.tasks.currentTask {
            return .result(dialog: "Saved. Back to: \(current.title).")
        }
        return .result(dialog: "Saved to Tenora.")
    }

    enum CaptureError: LocalizedError {
        case couldNotSave
        var errorDescription: String? { "Tenora couldn't save this task. Check the title and try again." }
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
