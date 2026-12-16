import SwiftUI

struct SavedDetailView: View {
    let id: UUID
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var saved: SavedStore
    @EnvironmentObject private var tasks: TaskStore
    @StateObject private var player = SavedAudioPlayer()
    @StateObject private var transcriber = SavedTranscriber()
    @State private var showingReminder = false
    @State private var showingTask = false
    @State private var showingShare = false
    @State private var showingEdit = false
    @State private var showingOriginal = false
    @State private var deleting = false
    @State private var revisiting = false
    @State private var revisitDate = Date().addingTimeInterval(86_400)
    @State private var processing: UUID?
    @State private var mediaMessage: String?
    @State private var editingAttachment: SavedAttachment?

    private var capture: SavedCapture? { saved.capture(id).flatMap { $0.deletedAt == nil ? $0 : nil } }

    var body: some View {
        Group {
            if let capture {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        Label("Private to you", systemImage: "lock").font(.caption).foregroundStyle(Color.tenoraSecondaryText)
                        captureText(capture)
                        if let url = capture.firstURL { Link(destination: url) { Label(url.host ?? "Open link", systemImage: "arrow.up.right.square").lineLimit(2) } }
                        ForEach(capture.attachments) { attachment in attachmentView(attachment) }
                        if !capture.topics.isEmpty { Text(capture.topics.map { "#" + $0 }.joined(separator: "  ")).font(.subheadline).foregroundStyle(Color.tenoraForest) }
                        if !saved.suggestedTopics(for: capture).isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Suggested topics").font(.caption).foregroundStyle(Color.tenoraSecondaryText)
                                ForEach(saved.suggestedTopics(for: capture), id: \.self) { topic in
                                    Button("Add #" + topic) {
                                        var value = capture; value.topics.append(topic); value.topics.sort(); _ = saved.update(value)
                                    }.font(.subheadline)
                                }
                            }
                        }
                        if let reminder = capture.reminder, let next = reminder.nextDate(after: Date()) {
                            Button { showingReminder = true } label: {
                                Label("\(next.formatted(date: .abbreviated, time: .shortened))\(reminder.frequency == .once ? "" : " · " + reminder.frequency.title)", systemImage: "bell")
                            }.font(.subheadline)
                        }
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 12) { actionButtons(capture) }
                            VStack(alignment: .leading, spacing: 12) { actionButtons(capture) }
                        }
                        if !capture.linkedTaskIDs.isEmpty {
                            Divider()
                            Text("Linked tasks").font(.headline)
                            ForEach(capture.linkedTaskIDs, id: \.self) { taskID in
                                if let task = tasks.tasks.first(where: { $0.id == taskID }) {
                                    NavigationLink { TaskDetailView(task: task) } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(task.title)
                                            Text(task.status == .completed ? "Completed" : task.status == .archived ? "Archived" : "Open task").font(.caption).foregroundStyle(Color.tenoraSecondaryText)
                                        }
                                    }
                                } else { Text("A linked task is no longer available. Your original thought is still here.").font(.footnote).foregroundStyle(Color.tenoraSecondaryText) }
                            }
                        }
                        Text("Saved \(capture.createdAt.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(Color.tenoraSecondaryText)
                        if let message = mediaMessage ?? player.errorMessage ?? saved.errorMessage { Text(message).font(.footnote).foregroundStyle(Color.tenoraSecondaryText) }
                    }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
                }
                .tenoraAdaptiveScrollContent(maxWidth: 820)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Button("Edit thought", systemImage: "pencil") { showingEdit = true }
                            Button("Share a copy…", systemImage: "square.and.arrow.up") { showingShare = true }
                            Button("Revisit later…", systemImage: "clock.arrow.circlepath") { revisiting = true }
                            Button(capture.excludeFromSuggestions ? "Include in suggestions" : "Keep out of suggestions", systemImage: "sparkle.magnifyingglass") {
                                var value = capture; value.excludeFromSuggestions.toggle(); _ = saved.update(value)
                            }
                            if capture.body != capture.originalText { Button("View original text") { showingOriginal = true } }
                            Button("Delete capture", role: .destructive) { deleting = true }
                        } label: { Label("Capture options", systemImage: "ellipsis.circle") }
                    }
                }
                .task(id: capture.id) {
                    for attachment in capture.attachments where attachment.kind == .photo && !attachment.textProcessed {
                        await extractPhoto(attachment)
                    }
                }
            } else {
                ContentUnavailableView("This capture is no longer here", systemImage: "bookmark.slash", description: Text("Look in Recently Deleted to recover a deleted capture."))
            }
        }
        .background(TenoraScreenBackground()).tint(.tenoraForest)
        .navigationTitle("Saved thought").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingReminder) { CaptureReminderView(id: id) }
        .sheet(isPresented: $showingTask) { SavedTaskView(id: id) }
        .sheet(isPresented: $showingShare) { if let capture { SavedShareView(capture: capture) } }
        .sheet(isPresented: $showingEdit) { SavedEditView(id: id) }
        .sheet(item: $editingAttachment) { attachment in SavedExtractedTextEditor(captureID: id, attachment: attachment) }
        .sheet(isPresented: $showingOriginal) {
            NavigationStack {
                ScrollView { Text(capture?.originalText ?? "").textSelection(.enabled).padding(24).frame(maxWidth: .infinity, alignment: .leading) }
                    .tenoraAdaptiveScrollContent(maxWidth: 760)
                    .background(TenoraScreenBackground()).navigationTitle("Original text")
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showingOriginal = false } } }
            }
        }
        .sheet(isPresented: $revisiting) {
            NavigationStack {
                Form {
                    DatePicker("Revisit on", selection: $revisitDate, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    Text("This adds a quiet suggestion within Saved. It doesn't send a notification.").font(.footnote).foregroundStyle(Color.tenoraSecondaryText)
                }
                .tenoraAdaptiveScrollContent(maxWidth: 720)
                .scrollContentBackground(.hidden).background(TenoraScreenBackground()).navigationTitle("Revisit later")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { revisiting = false } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save") {
                        if var capture { capture.revisitAt = revisitDate; capture.suggestionDismissed = false; capture.excludeFromSuggestions = false; if saved.update(capture) { revisiting = false } }
                    } }
                }
            }.presentationDetents([.medium])
        }
        .confirmationDialog("Delete this capture?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Move to Recently Deleted", role: .destructive) {
                if saved.delete(id) {
                    Task { await ReminderService.shared.synchronizeCaptures(saved.captures, profileID: saved.repository.profileID) }
                    dismiss()
                }
            }
        } message: { Text("You can recover it for 30 days. Its reminders will stop.") }
        .onDisappear { player.stop() }
    }

    @ViewBuilder
    private func actionButtons(_ capture: SavedCapture) -> some View {
        Button { showingReminder = true } label: { Label("Remind me", systemImage: "bell") }.buttonStyle(TenoraSecondaryButtonStyle())
        Button { showingTask = true } label: { Label("Make a task", systemImage: "arrow.up.right") }.buttonStyle(TenoraSecondaryButtonStyle())
        Button {
            var value = capture; value.isPinned.toggle(); _ = saved.update(value)
        } label: { Label(capture.isPinned ? "Unpin" : "Pin", systemImage: capture.isPinned ? "pin.slash" : "pin") }.buttonStyle(TenoraSecondaryButtonStyle())
    }

    @ViewBuilder
    private func captureText(_ capture: SavedCapture) -> some View {
        let lines = capture.body.components(separatedBy: .newlines)
        if lines.contains(where: { $0.hasPrefix("- ") }) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    if line.hasPrefix("- ") {
                        let checked = line.lowercased().hasPrefix("- [x] ")
                        let text = line.hasPrefix("- [ ] ") || checked ? String(line.dropFirst(6)) : String(line.dropFirst(2))
                        Button {
                            var updated = capture
                            var content = lines
                            content[index] = (checked ? "- [ ] " : "- [x] ") + text
                            updated.body = content.joined(separator: "\n")
                            _ = saved.update(updated)
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: checked ? "checkmark.square.fill" : "square").foregroundStyle(Color.tenoraForest)
                                Text(text).foregroundStyle(.primary).strikethrough(checked)
                            }.frame(minHeight: 44, alignment: .leading)
                        }.buttonStyle(.plain).accessibilityLabel("\(checked ? "Uncheck" : "Check") \(text)")
                    } else if !line.isEmpty { Text(line).textSelection(.enabled) }
                }
            }
        } else if !capture.body.isEmpty { Text(capture.body).font(.body).textSelection(.enabled) }
    }

    @ViewBuilder
    private func attachmentView(_ attachment: SavedAttachment) -> some View {
        if let url = saved.repository.mediaURL(attachment) {
            VStack(alignment: .leading, spacing: 12) {
                if attachment.kind == .photo { SavedPhotoView(url: url).accessibilityLabel("Original saved photo") }
                else {
                    Button { player.toggle(url) } label: {
                        Label(player.playing == attachment.filename ? "Pause recording" : "Play recording", systemImage: player.playing == attachment.filename ? "pause.circle" : "play.circle")
                    }.buttonStyle(TenoraSecondaryButtonStyle())
                    if attachment.extractedText.isEmpty {
                        Button(transcriber.working ? "Transcribing on device…" : "Transcribe on this device") {
                            Task {
                                do { let text = try await transcriber.transcribe(url); saveExtracted(text, attachment: attachment) }
                                catch { mediaMessage = error.localizedDescription }
                            }
                        }.disabled(transcriber.working)
                    }
                }
                if !attachment.extractedText.isEmpty {
                    Text(attachment.kind == .audio ? "Transcript" : "Text from photo").font(.caption.bold()).foregroundStyle(Color.tenoraSecondaryText)
                    Text(attachment.extractedText).textSelection(.enabled)
                    Button("Correct text") { editingAttachment = attachment }.font(.footnote)
                }
                if processing == attachment.id { ProgressView("Reading text on device…") }
            }
        }
    }

    private func extractPhoto(_ attachment: SavedAttachment) async {
        guard let url = saved.repository.mediaURL(attachment) else { return }
        processing = attachment.id
        defer { processing = nil }
        do { let text = try await SavedMediaService.imageText(at: url); if !text.isEmpty { saveExtracted(text, attachment: attachment) } }
        catch { mediaMessage = "Text couldn't be read from this photo. The original is still saved." }
    }

    private func saveExtracted(_ text: String, attachment: SavedAttachment) {
        guard var capture, let index = capture.attachments.firstIndex(where: { $0.id == attachment.id }) else { return }
        if attachment.kind == .photo && capture.attachments[index].textProcessed { return }
        capture.attachments[index].extractedText = text
        capture.attachments[index].textProcessed = true
        _ = saved.update(capture)
    }
}

struct SavedEditView: View {
    let id: UUID
    @EnvironmentObject private var saved: SavedStore
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var topics = ""
    var body: some View {
        NavigationStack {
            Form {
                Section("Thought") { TextEditor(text: $text).frame(minHeight: 200) }
                Section("Topics, optional") { TextField("garden, ideas, recipes", text: $topics); Text("Separate topics with commas. Hashtags in your thought are included too.").font(.footnote).foregroundStyle(Color.tenoraSecondaryText) }
                if let error = saved.errorMessage { Text(error).foregroundStyle(Color.tenoraSecondaryText) }
            }
            .tenoraAdaptiveScrollContent(maxWidth: 720)
            .scrollContentBackground(.hidden).background(TenoraScreenBackground()).navigationTitle("Edit thought").tint(.tenoraForest)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") {
                    guard var capture = saved.capture(id), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !capture.attachments.isEmpty else { return }
                    capture.body = text
                    capture.topics = Array(Set(topics.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "#", with: "") }.filter { !$0.isEmpty } + SavedCapture.hashtags(in: text))).sorted()
                    if saved.update(capture) { dismiss() }
                } }
            }.onAppear { if let capture = saved.capture(id) { text = capture.body; topics = capture.topics.joined(separator: ", ") } }
        }
    }
}

struct SavedExtractedTextEditor: View {
    let captureID: UUID
    let attachment: SavedAttachment
    @EnvironmentObject private var saved: SavedStore
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    var body: some View {
        NavigationStack {
            Form { TextEditor(text: $text).frame(minHeight: 240); Text("The original photo or audio stays unchanged.").font(.footnote).foregroundStyle(Color.tenoraSecondaryText) }
                .tenoraAdaptiveScrollContent(maxWidth: 720)
                .scrollContentBackground(.hidden).background(TenoraScreenBackground()).navigationTitle("Correct text")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save") {
                        guard var capture = saved.capture(captureID), let index = capture.attachments.firstIndex(where: { $0.id == attachment.id }) else { return }
                        capture.attachments[index].extractedText = text
                        capture.attachments[index].textProcessed = true
                        if saved.update(capture) { dismiss() }
                    } }
                }.onAppear { text = attachment.extractedText }
        }.tint(.tenoraForest)
    }
}
