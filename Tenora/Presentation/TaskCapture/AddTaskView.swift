import SwiftUI

struct AddTaskView: View {
    private enum ReturnChoice: Equatable {
        case none
        case tomorrow
        case nextWeek
        case pickedDate
    }

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var taskStore: TaskStore
    @State private var title = ""
    @State private var notes = ""
    @State private var visibility: CaptureVisibility = .inbox
    @State private var estimatedDurationMinutes: Int?
    @State private var returnChoice: ReturnChoice = .none
    @State private var pickedReturnDay = Calendar.current.date(
        byAdding: .day,
        value: 1,
        to: Calendar.current.startOfDay(for: Date())
    ) ?? Date()
    @State private var showingReturnChoices = false
    @FocusState private var isTitleFocused: Bool
    @State private var saving = false
    @State private var capturedReturnID: UUID?
    @State private var captured = false
    var onResume: () -> Void = {}

    init(initialTitle: String = "", onResume: @escaping () -> Void = {}) {
        _title = State(initialValue: initialTitle)
        self.onResume = onResume
    }

    var body: some View {
        NavigationStack {
            Form {
                if captured {
                    Section {
                        Text("Captured.").font(.title.bold())
                        if let task = taskStore.tasks.first(where: { $0.id == capturedReturnID && ![.completed, .archived].contains($0.status) }) {
                            Text("Back to: \(task.title)").font(.headline)
                            if let step = task.nextStep, !step.isEmpty { Text("Next: \(step)") }
                            Button("Resume") {
                                saving = true
                                Task {
                                    if await taskStore.start(task) { onResume(); dismiss() }
                                    saving = false
                                }
                            }.disabled(saving)
                        }
                        Button("Close") { dismiss() }.disabled(saving)
                    }
                } else {
                Section {
                    TextField("What do you need to remember?", text: $title)
                        .accessibilityIdentifier("capture-title")
                        .focused($isTitleFocused)
                        .submitLabel(.done)
                        .onSubmit(save)
                    Picker("Show in", selection: $visibility) {
                        ForEach([CaptureVisibility.inbox, .today]) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("capture-visibility")
                    .onChange(of: visibility) { _, newValue in
                        if newValue == .today { returnChoice = .none }
                    }
                }

                Section("Optional") {
                    DisclosureGroup(isExpanded: $showingReturnChoices) {
                        returnChoiceButton(
                            "Tomorrow",
                            date: tomorrowReturnDate,
                            choice: .tomorrow,
                            identifier: "bring-back-tomorrow"
                        )
                        returnChoiceButton(
                            "Next week",
                            date: nextWeekReturnDate,
                            choice: .nextWeek,
                            identifier: "bring-back-next-week"
                        )
                        returnChoiceButton(
                            "Pick a date",
                            date: returnChoice == .pickedDate ? pickedReturnDateAtNine : nil,
                            choice: .pickedDate,
                            identifier: "bring-back-pick-date"
                        )

                        if returnChoice == .pickedDate {
                            DatePicker(
                                "Return date",
                                selection: $pickedReturnDay,
                                in: earliestReturnDay...,
                                displayedComponents: .date
                            )
                            .accessibilityIdentifier("bring-back-date-picker")
                        }

                        if let date = scheduledReturnDay {
                            Text("Returns in Today \(returnDateLabel(date)). This is not a due date.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("bring-back-confirmation")
                            Button("No scheduled return") { returnChoice = .none }
                                .accessibilityIdentifier("bring-back-clear")
                        }

                        Text("Phone reminders stay off unless you have already enabled them.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } label: {
                        HStack {
                            Label("Bring back", systemImage: "calendar.badge.clock")
                            Spacer()
                            Text(scheduledReturnDay.map(returnDateLabel) ?? "Not scheduled")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityIdentifier("bring-back-disclosure")
                    }

                    TextField("Notes", text: $notes, axis: .vertical)
                        .lineLimit(2...5)

                    Picker("Duration", selection: $estimatedDurationMinutes) {
                        Text("None").tag(Int?.none)
                        ForEach([5, 15, 30, 45, 60, 120], id: \.self) { minutes in
                            Text(durationLabel(for: minutes)).tag(Optional(minutes))
                        }
                    }
                }
                }
                if let error = taskStore.errorMessage { Section { Text(error) } }
            }
            .tenoraAdaptiveScrollContent(maxWidth: 720)
            .scrollContentBackground(.hidden)
            .background(TenoraScreenBackground())
            .tint(.tenoraForest)
            .navigationTitle(captured ? "Your place is held" : "Hold this")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !captured { Button("Cancel") { dismiss() }.disabled(saving) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if !captured { Button("Add", action: save)
                        .disabled(saving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .task {
                // Let the sheet finish presenting before asking UIKit to bring up the
                // keyboard. Focusing during the presentation animation can make the
                // simulator's remote text-input session stall for several seconds.
                do { try await Task.sleep(for: .milliseconds(250)) }
                catch { return }
                guard !captured else { return }
                isTitleFocused = true
            }
            .interactiveDismissDisabled(saving)
        }
    }

    private func save() {
        guard !saving, !captured else { return }
        saving = true
        capturedReturnID = taskStore.currentTask?.id
        Task {
            if await taskStore.createTask(
                title: title,
                notes: notes,
                estimatedDurationMinutes: estimatedDurationMinutes,
                visibility: visibility,
                scheduledReturnDay: scheduledReturnDay
            ) {
                if capturedReturnID != nil { isTitleFocused = false; captured = true }
                else { dismiss() }
            }
            saving = false
        }
    }

    private var earliestReturnDay: Date {
        Calendar.current.date(
            byAdding: .day,
            value: 1,
            to: Calendar.current.startOfDay(for: Date())
        ) ?? Date()
    }

    private var tomorrowReturnDate: Date? {
        ResurfacingEngine().scheduledReturnDate(
            on: earliestReturnDay,
            after: Date(),
            calendar: .current
        )
    }

    private var nextWeekReturnDate: Date? {
        ResurfacingEngine().nextWeekReturnDate(after: Date(), calendar: .current)
    }

    private var pickedReturnDateAtNine: Date? {
        ResurfacingEngine().scheduledReturnDate(
            on: pickedReturnDay,
            after: Date(),
            calendar: .current
        )
    }

    private var scheduledReturnDay: Date? {
        switch returnChoice {
        case .none: nil
        case .tomorrow: tomorrowReturnDate
        case .nextWeek: nextWeekReturnDate
        case .pickedDate: pickedReturnDateAtNine
        }
    }

    private func returnChoiceButton(
        _ title: String,
        date: Date?,
        choice: ReturnChoice,
        identifier: String
    ) -> some View {
        Button {
            returnChoice = choice
            visibility = .inbox
            if choice == .pickedDate, pickedReturnDay < earliestReturnDay {
                pickedReturnDay = earliestReturnDay
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    if let date {
                        Text(returnDateLabel(date))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if returnChoice == choice { Image(systemName: "checkmark") }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    private func returnDateLabel(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().hour().minute())
    }

    private func durationLabel(for minutes: Int) -> String {
        switch minutes {
        case 60: return "1 hour"
        case 120: return "2 hours"
        default: return "\(minutes) min"
        }
    }
}
