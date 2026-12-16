import Foundation
import SwiftUI

enum TenoraCommand {
    static let newTask = Notification.Name("com.tenora.command.new-task")
    static let newThought = Notification.Name("com.tenora.command.new-thought")
    static let showSettings = Notification.Name("com.tenora.command.show-settings")
    static let selectSection = Notification.Name("com.tenora.command.select-section")
}

struct TenoraCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Task") {
                NotificationCenter.default.post(name: TenoraCommand.newTask, object: nil)
            }
            .keyboardShortcut("n", modifiers: .command)

            Button("Capture a Thought") {
                NotificationCenter.default.post(name: TenoraCommand.newThought, object: nil)
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                NotificationCenter.default.post(name: TenoraCommand.showSettings, object: nil)
            }
            .keyboardShortcut(",", modifiers: .command)
        }

        CommandMenu("Navigate") {
            navigationButton("Today", section: .today, key: "1")
            navigationButton("Inbox", section: .inbox, key: "2")
            navigationButton("Saved", section: .saved, key: "3")
            navigationButton("Calendar", section: .calendar, key: "4")
            navigationButton("Habits", section: .habits, key: "5")
        }
    }

    private func navigationButton(_ title: String, section: TenoraSection, key: KeyEquivalent) -> some View {
        Button(title) {
            NotificationCenter.default.post(name: TenoraCommand.selectSection, object: section.rawValue)
        }
        .keyboardShortcut(key, modifiers: .command)
    }
}
