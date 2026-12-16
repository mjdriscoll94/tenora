import SwiftUI
import UserNotifications

struct CaptureReminderView: View {
    let id: UUID
    var suggestion: CaptureReminder?
    @EnvironmentObject private var saved: SavedStore
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date().addingTimeInterval(3_600)
    @State private var frequency: CaptureReminder.Frequency = .once
    @State private var saving = false
    @State private var message: String?

    private var selected: CaptureReminder {
        if frequency == .once { return CaptureReminder(date: date) }
        var parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        if frequency == .weekly { parts.weekday = Calendar.current.component(.weekday, from: date) }
        if frequency == .monthly { parts.day = Calendar.current.component(.day, from: date) }
        let next = Calendar.current.nextDate(after: Date(), matching: parts, matchingPolicy: .nextTime) ?? date
        return CaptureReminder(date: next, frequency: frequency)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Repeat", selection: $frequency) { ForEach(CaptureReminder.Frequency.allCases, id: \.self) { Text($0.title).tag($0) } }
                    if frequency == .daily { DatePicker("Time", selection: $date, displayedComponents: .hourAndMinute) }
                    else { DatePicker(frequency == .once ? "Remind me" : "Choose a day and time", selection: $date, in: Date()..., displayedComponents: [.date, .hourAndMinute]) }
                } footer: { Text("Your thought stays in Saved. This doesn't create a task.") }
                Section("Confirm next reminder") { Text(selected.date.formatted(date: .complete, time: .shortened)) }
                if let message { Text(message).font(.footnote).foregroundStyle(Color.tenoraSecondaryText) }
                if saved.capture(id)?.reminder != nil {
                    Button("Remove reminder", role: .destructive) {
                        guard var capture = saved.capture(id) else { return }
                        capture.reminder = nil
                        if saved.update(capture) { Task { await sync(); dismiss() } }
                    }
                }
            }
            .tenoraAdaptiveScrollContent(maxWidth: 720)
            .scrollContentBackground(.hidden).background(TenoraScreenBackground()).navigationTitle("Remind me").tint(.tenoraForest)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) { Button("Confirm") { Task { await confirm() } }.disabled(saving || selected.date <= Date()) }
            }
            .onAppear { if let reminder = saved.capture(id)?.reminder ?? suggestion { date = reminder.nextDate(after: Date()) ?? date; frequency = reminder.frequency } }
        }.interactiveDismissDisabled(saving)
    }

    private func sync() async { await ReminderService.shared.synchronizeCaptures(saved.captures, profileID: saved.repository.profileID) }
    private func confirm() async {
        guard var capture = saved.capture(id), capture.deletedAt == nil else { return }
        saving = true
        defer { saving = false }
        capture.reminder = selected
        guard saved.update(capture) else { message = saved.errorMessage; return }
        await ReminderService.shared.requestAccess()
        await sync()
        if let warning = ReminderService.shared.captureReminderWarning { message = warning + " Your reminder choice is saved." }
        else { dismiss() }
    }
}

struct SavedTaskView: View {
    let id: UUID
    @EnvironmentObject private var saved: SavedStore
    @EnvironmentObject private var tasks: TaskStore
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var step = ""
    @State private var saving = false
    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("Task", text: $title); TextField("Smallest next step, optional", text: $step, axis: .vertical) }
                Section { Text("Your original thought stays in Saved, with a link to this task. The task is private to you.").font(.footnote).foregroundStyle(Color.tenoraSecondaryText) }
                if let error = saved.errorMessage { Text(error).foregroundStyle(Color.tenoraSecondaryText) }
            }
            .tenoraAdaptiveScrollContent(maxWidth: 720)
            .scrollContentBackground(.hidden).background(TenoraScreenBackground()).navigationTitle("Make a task").tint(.tenoraForest)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) { Button("Create") {
                    saving = true
                    Task { if await saved.createLinkedTask(from: id, title: title, nextStep: step, tasks: tasks) { dismiss() }; saving = false }
                }.disabled(saving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
            }.onAppear { title = saved.capture(id)?.title ?? "" }
        }.interactiveDismissDisabled(saving)
    }
}

struct SavedShareView: View {
    let capture: SavedCapture
    @EnvironmentObject private var saved: SavedStore
    @EnvironmentObject private var household: HouseholdStore
    @EnvironmentObject private var account: AccountStore
    @Environment(\.dismiss) private var dismiss
    @State private var includeText = true
    @State private var includedMedia: Set<UUID> = []
    @State private var showingActivity = false
    @State private var showingHousehold = false

    private var items: [Any] {
        var values: [Any] = includeText && !capture.body.isEmpty ? [capture.body] : []
        values += capture.attachments.filter { includedMedia.contains($0.id) }.compactMap { saved.repository.mediaURL($0) }
        return values
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Choose what to share") {
                    if !capture.body.isEmpty {
                        Toggle("Include thought text", isOn: $includeText)
                        if includeText { Text(capture.body).textSelection(.enabled) }
                    }
                    ForEach(capture.attachments) { attachment in
                        Toggle(isOn: Binding(get: { includedMedia.contains(attachment.id) }, set: { if $0 { includedMedia.insert(attachment.id) } else { includedMedia.remove(attachment.id) } })) {
                            Label(attachment.kind == .photo ? "Photo" : "Voice recording", systemImage: attachment.kind == .photo ? "photo" : "waveform")
                        }
                        if includedMedia.contains(attachment.id), attachment.kind == .photo, let url = saved.repository.mediaURL(attachment) { SavedPhotoView(url: url).frame(maxHeight: 150) }
                    }
                }
                Section {
                    Button("Share selected copy…") { showingActivity = true }.disabled(items.isEmpty)
                    if household.household != nil {
                        Button("Create household task from selected text…") { showingHousehold = true }
                            .disabled(!includeText || capture.body.isEmpty || !includedMedia.isEmpty)
                    }
                } footer: { Text("Only the content selected above will be shared. Transcripts, topics, private links, and your Saved collection are not included. Household tasks support text only.") }
            }
            .tenoraAdaptiveScrollContent(maxWidth: 720)
            .scrollContentBackground(.hidden).background(TenoraScreenBackground()).navigationTitle("Share a copy").tint(.tenoraForest)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $showingActivity) { SavedActivitySheet(items: items) }
            .sheet(isPresented: $showingHousehold) { SavedHouseholdTaskView(text: capture.body) }
            .task { await household.refresh(for: account.authenticatedAdult) }
        }
    }
}

struct SavedActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct SavedHouseholdTaskView: View {
    let text: String
    @EnvironmentObject private var household: HouseholdStore
    @EnvironmentObject private var tasks: HouseholdTaskStore
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var notes = ""
    @State private var saving = false
    var body: some View {
        NavigationStack {
            Form {
                Section("Household-visible copy") { TextField("Title", text: $title); TextEditor(text: $notes).frame(minHeight: 140) }
                Section { Text("Everyone in your household can see this title and these notes. Your private capture and media stay private.").font(.footnote).foregroundStyle(Color.tenoraSecondaryText) }
                if let message = tasks.message { Text(message).foregroundStyle(Color.tenoraSecondaryText) }
            }
            .tenoraAdaptiveScrollContent(maxWidth: 720)
            .scrollContentBackground(.hidden).background(TenoraScreenBackground()).navigationTitle("Share household task").tint(.tenoraForest)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) { Button("Share task") {
                    saving = true
                    Task {
                        await tasks.refresh(household: household.household)
                        if await tasks.create(title: title, notes: notes, priority: .normal, dueAt: nil, assignedTo: nil) { dismiss() }
                        saving = false
                    }
                }.disabled(saving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || title.count > 200) }
            }.onAppear { title = String((text.components(separatedBy: .newlines).first ?? text).prefix(200)); notes = text }
        }.interactiveDismissDisabled(saving)
    }
}
