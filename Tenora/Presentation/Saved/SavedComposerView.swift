import AVFoundation
import PhotosUI
import SwiftUI

struct SavedComposerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var saved: SavedStore
    @EnvironmentObject private var tasks: TaskStore
    @StateObject private var recorder = SavedVoiceRecorder()
    @State private var photos: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var savedCapture: SavedCapture?
    @State private var discarding = false
    @State private var showingReminder = false
    @State private var recordingTask: Task<Void, Never>?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let capture = savedCapture { confirmation(capture) }
                    else { editor }
                }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
            }
            .tenoraAdaptiveScrollContent(maxWidth: 760)
            .background(TenoraScreenBackground()).tint(.tenoraForest)
            .navigationTitle(savedCapture == nil ? "Hold this" : "Your place is held")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { finishRecording(); if saved.flushDraft() { dismiss() } } }
                if savedCapture == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            finishRecording()
                            if let capture = saved.saveDraft() { focused = false; savedCapture = capture }
                        }.disabled((saved.draft.isEmpty && !recorder.isRecording) || importing || !saved.ready)
                            .accessibilityIdentifier("saved.save")
                    }
                }
            }
            .confirmationDialog("Discard this draft and its attachments?", isPresented: $discarding, titleVisibility: .visible) {
                Button("Discard draft", role: .destructive) { finishRecording(); _ = saved.discardDraft() }
                Button("Keep draft", role: .cancel) {}
            }
            .sheet(isPresented: $showingReminder) {
                if let capture = savedCapture { CaptureReminderView(id: capture.id, suggestion: CaptureReminderParser.suggestion(in: capture.body)) }
            }
            .onChange(of: photos) { _, values in Task { await importPhotos(values) } }
            .onChange(of: scenePhase) { _, phase in if phase != .active { finishRecording(); _ = saved.flushDraft() } }
            .onChange(of: recorder.isRecording) { wasRecording, isRecording in if wasRecording && !isRecording { finishRecording() } }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in finishRecording() }
            .onDisappear { recordingTask?.cancel(); finishRecording(); _ = saved.flushDraft() }
            .interactiveDismissDisabled(importing || recorder.isRecording)
            .task { focused = true }
        }
    }

    private func confirmation(_ capture: SavedCapture) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Label("Saved", systemImage: "checkmark.circle.fill").font(.title2.bold()).foregroundStyle(Color.tenoraForest)
            if let current = tasks.currentTask {
                Text("Back to: \(current.title)").font(.headline)
                if let next = current.nextStep { Text(next).foregroundStyle(Color.tenoraSecondaryText) }
            } else { Text("Tenora is holding onto it.").foregroundStyle(Color.tenoraSecondaryText) }
            if let candidate = CaptureReminderParser.suggestion(in: capture.body) {
                Button { showingReminder = true } label: { Label("Set suggested reminder", systemImage: "bell.badge") }.buttonStyle(TenoraSecondaryButtonStyle())
                Text(candidate.date.formatted(date: .complete, time: .shortened)).font(.footnote).foregroundStyle(Color.tenoraSecondaryText)
            }
            Button(tasks.currentTask == nil ? "Done" : "Back to what I was doing") { dismiss() }.buttonStyle(TenoraPrimaryButtonStyle())
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("What's on your mind?").font(.title.bold())
            TextField("An idea, a link, a thing to remember…", text: Binding(get: { saved.draft.text }, set: {
                var draft = saved.draft; draft.text = $0; saved.updateDraft(draft)
            }), axis: .vertical)
            .lineLimit(7...20).focused($focused).font(.body).accessibilityIdentifier("saved.draft")
            draftAttachments
            mediaControls
            Text("No title or sorting needed. Private to you.").font(.footnote).foregroundStyle(Color.tenoraSecondaryText)
            if let error = recorder.errorMessage ?? saved.errorMessage { Text(error).font(.footnote).foregroundStyle(Color.tenoraSecondaryText) }
            if !saved.draft.isEmpty { Button("Discard draft", role: .destructive) { discarding = true }.font(.footnote) }
        }
    }

    private var draftAttachments: some View {
        ForEach(saved.draft.attachments) { attachment in
            HStack(alignment: .top) {
                if attachment.kind == .photo, let url = saved.repository.mediaURL(attachment) { SavedPhotoView(url: url).frame(maxHeight: 130) }
                else { Label("Voice recording", systemImage: "waveform").foregroundStyle(Color.tenoraCopper) }
                Spacer(minLength: 8)
                Button {
                    var draft = saved.draft; draft.attachments.removeAll { $0.id == attachment.id }; saved.updateDraft(draft)
                } label: { Label("Remove attachment", systemImage: "xmark.circle") }.labelStyle(.iconOnly)
            }
        }
    }

    private var mediaControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                PhotosPicker(selection: $photos, maxSelectionCount: 8, matching: .images) { Label("Photo", systemImage: "photo") }
                    .disabled(importing || recorder.isRecording || saved.draft.attachments.count >= 8)
                Button {
                    if recorder.isRecording { finishRecording() }
                    else {
                        focused = false
                        recordingTask = Task {
                            do { await recorder.start(in: try saved.repository.recordingDirectory()) }
                            catch { saved.errorMessage = "Tenora couldn't prepare a recording. Your draft is still here." }
                        }
                    }
                } label: { Label(recorder.isRecording ? "Stop recording" : "Voice", systemImage: recorder.isRecording ? "stop.circle.fill" : "mic") }
                    .disabled(importing || saved.draft.attachments.count >= 8)
            }.buttonStyle(.bordered).controlSize(.large)
            if recorder.isRecording { Label("Recording · up to 5 minutes", systemImage: "record.circle").foregroundStyle(Color.tenoraCopper) }
            if importing { ProgressView("Saving photo…") }
        }
    }

    private func importPhotos(_ values: [PhotosPickerItem]) async {
        guard !values.isEmpty else { return }
        importing = true
        defer { importing = false; photos = [] }
        do {
            for item in values.prefix(max(0, 8 - saved.draft.attachments.count)) {
                guard let data = try await item.loadTransferable(type: Data.self), UIImage(data: data) != nil else { throw SavedError.unsupportedMedia }
                let attachment = try saved.repository.addMedia(data, kind: .photo, extension: item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg")
                var draft = saved.draft; draft.attachments.append(attachment); saved.updateDraft(draft)
            }
            _ = saved.flushDraft()
        } catch { saved.errorMessage = error.localizedDescription }
    }

    private func finishRecording() {
        guard let (url, duration) = recorder.stop() else { return }
        do {
            let attachment = try saved.repository.addMedia(Data(contentsOf: url), kind: .audio, extension: "m4a", duration: duration, id: UUID(uuidString: url.deletingPathExtension().lastPathComponent) ?? UUID())
            var draft = saved.draft; draft.attachments.append(attachment); saved.updateDraft(draft)
            if saved.flushDraft() { try? FileManager.default.removeItem(at: url) }
        } catch { saved.errorMessage = "The recording is kept on this device. Reopen Tenora to retry adding it to your draft." }
    }
}

enum CaptureReminderParser {
    static func suggestion(in text: String, now: Date = Date()) -> CaptureReminder? {
        guard text.localizedCaseInsensitiveContains("remind me"),
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
              let date = detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.date).first,
              date > now else { return nil }
        let lower = text.lowercased()
        let frequency: CaptureReminder.Frequency = lower.contains("every day") ? .daily : lower.contains("every week") ? .weekly : lower.contains("every month") ? .monthly : .once
        return CaptureReminder(date: date, frequency: frequency)
    }
}
