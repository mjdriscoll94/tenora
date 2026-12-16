import SwiftUI

struct SavedView: View {
    @EnvironmentObject private var saved: SavedStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var query = ""
    @State private var filter: SavedFilter = .all
    @State private var topic: String?
    @State private var showingCapture = false
    @State private var pinnedExpanded = false
    @State private var suggestionsExpanded = true
    @ObservedObject private var reminders = ReminderService.shared

    private var visible: [SavedCapture] {
        saved.captures.filter { (filter == .all || $0.kind == filter) && (topic == nil || $0.topics.contains(topic!)) && $0.matches(query) }
    }
    private var browsing: Bool { query.isEmpty && filter == .all && topic == nil }
    private var groups: [SavedDayGroup] {
        Dictionary(grouping: visible, by: { Calendar.current.startOfDay(for: $0.createdAt) })
            .map { SavedDayGroup(day: $0.key, captures: $0.value) }.sorted { $0.day > $1.day }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Private to you", systemImage: "lock").font(.caption)
                    if !dynamicTypeSize.isAccessibilitySize { Text("A place for anything on your mind.").font(.subheadline) }
                }.foregroundStyle(Color.tenoraSecondaryText)
                    .listRowBackground(Color.clear)
                filterRow.listRowBackground(Color.clear)
            }

            if !saved.ready {
                Section { Text(saved.errorMessage ?? "Saved couldn't be opened."); Button("Try again") { saved.load() } }
            } else if saved.captures.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label("Set it down here", systemImage: "bookmark")
                    } description: {
                        Text("A thought, a link, a photo, a voice note. Save it now and decide what to do with it later.")
                    } actions: {
                        Button("Capture a thought") { showingCapture = true }.buttonStyle(TenoraPrimaryButtonStyle())
                    }
                    .listRowBackground(Color.clear)
                }
            } else {
                if browsing, !saved.captures.filter(\.isPinned).isEmpty {
                    Section {
                        DisclosureGroup("Pinned", isExpanded: $pinnedExpanded) {
                            ForEach(saved.captures.filter(\.isPinned)) { capture in captureLink(capture) }
                        }
                        .tint(.tenoraForest)
                    }
                }
                if browsing, !saved.suggestions().isEmpty {
                    Section {
                        DisclosureGroup("Worth another look", isExpanded: $suggestionsExpanded) {
                            ForEach(saved.suggestions()) { suggestion in
                                VStack(alignment: .leading, spacing: 8) {
                                    NavigationLink { SavedDetailView(id: suggestion.id) } label: { SavedCaptureRow(capture: suggestion.capture) }
                                    Text(suggestion.reason).font(.caption).foregroundStyle(Color.tenoraSecondaryText)
                                    Button("Dismiss suggestion") {
                                        var capture = suggestion.capture
                                        capture.suggestionDismissed = true
                                        _ = saved.update(capture)
                                    }.font(.caption)
                                }.padding(.vertical, 4)
                            }
                        }
                    }
                }
                if visible.isEmpty {
                    if query.isEmpty {
                        ContentUnavailableView {
                            Label("Nothing in this view yet", systemImage: "line.3.horizontal.decrease.circle")
                        } description: { Text("Try another type or topic to find your saved captures.") }
                        actions: { Button("Show all") { filter = .all; topic = nil } }
                        .listRowBackground(Color.clear)
                    } else { ContentUnavailableView.search(text: query).listRowBackground(Color.clear) }
                }
                ForEach(groups) { group in
                    Section(dayLabel(group.day)) {
                        ForEach(group.captures) { capture in
                            captureLink(capture)
                        }
                    }
                }
            }
            if let error = saved.errorMessage, saved.ready { Section { Text(error).font(.footnote).foregroundStyle(Color.tenoraSecondaryText) } }
            if let warning = reminders.captureReminderWarning { Section { Text(warning).font(.footnote).foregroundStyle(Color.tenoraSecondaryText) } }
        }
        .tenoraAdaptiveScrollContent(maxWidth: 820)
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(TenoraScreenBackground())
        .tint(.tenoraForest)
        .navigationTitle("Saved")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search your saved thoughts")
        .onSubmit(of: .search) { saved.rememberSearch(query) }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showingCapture = true } label: { Label("Capture a thought", systemImage: "square.and.pencil") }
                    .accessibilityIdentifier("saved.capture")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    NavigationLink("Recently Deleted", destination: SavedDeletedView())
                    NavigationLink("Saved settings", destination: SavedSettingsView())
                } label: { Label("Saved options", systemImage: "ellipsis.circle") }
            }
        }
        .sheet(isPresented: $showingCapture, onDismiss: { Task { await saved.processPhotoText() } }) { SavedComposerView() }
        .task { saved.importIncoming(); await saved.processPhotoText() }
    }

    private var filterRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Content type", selection: $filter) {
                ForEach(SavedFilter.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            if !saved.topics.isEmpty {
                Menu {
                    Button("All topics") { topic = nil }
                    ForEach(saved.topics, id: \.self) { value in Button("#" + value) { topic = value } }
                } label: {
                    Label(topic.map { "#" + $0 } ?? "Topics", systemImage: "number")
                        .font(.subheadline).frame(minHeight: 32)
                }
            }
        }
    }

    private func captureLink(_ capture: SavedCapture) -> some View {
        NavigationLink { SavedDetailView(id: capture.id) } label: { SavedCaptureRow(capture: capture, query: query) }
            .listRowBackground(Color.tenoraCard)
            .swipeActions(edge: .leading) {
                Button {
                    var updated = capture; updated.isPinned.toggle(); _ = saved.update(updated)
                } label: { Label(capture.isPinned ? "Unpin" : "Pin", systemImage: capture.isPinned ? "pin.slash" : "pin") }
                .tint(.tenoraCopper)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(role: .destructive) {
                    if saved.delete(capture.id) { Task { await ReminderService.shared.synchronizeCaptures(saved.captures, profileID: saved.repository.profileID) } }
                } label: { Label("Delete", systemImage: "trash") }
            }
            .contextMenu {
                Button {
                    var updated = capture
                    updated.isPinned.toggle()
                    _ = saved.update(updated)
                } label: {
                    Label(capture.isPinned ? "Unpin" : "Pin", systemImage: capture.isPinned ? "pin.slash" : "pin")
                }

                Button(role: .destructive) {
                    if saved.delete(capture.id) {
                        Task {
                            await ReminderService.shared.synchronizeCaptures(
                                saved.captures,
                                profileID: saved.repository.profileID
                            )
                        }
                    }
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
    }

    private func dayLabel(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

private struct SavedDayGroup: Identifiable {
    let day: Date
    let captures: [SavedCapture]
    var id: Date { day }
}

struct SavedCaptureRow: View {
    let capture: SavedCapture
    var query = ""
    @EnvironmentObject private var saved: SavedStore
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let photo = capture.attachments.first(where: { $0.kind == .photo }), let url = saved.repository.mediaURL(photo) {
                SavedPhotoView(url: url).frame(maxHeight: 160).clipped().accessibilityLabel("Saved photo")
            }
            if !capture.body.isEmpty { Text(capture.body).font(.body).lineLimit(4).foregroundStyle(.primary) }
            if !query.isEmpty, let match = capture.attachments.first(where: { $0.extractedText.localizedCaseInsensitiveContains(query) }) {
                Text(match.extractedText).font(.subheadline).foregroundStyle(Color.tenoraSecondaryText).lineLimit(3)
            }
            if let url = capture.firstURL {
                Label(url.host ?? "Saved link", systemImage: "link").font(.subheadline).foregroundStyle(Color.tenoraForest).lineLimit(1)
            }
            if let audio = capture.attachments.first(where: { $0.kind == .audio }) {
                Label(audio.duration.map { "Voice · \(Int($0) / 60):\(String(format: "%02d", Int($0) % 60))" } ?? "Voice recording", systemImage: "waveform")
                    .font(.subheadline).foregroundStyle(Color.tenoraCopper)
                if !audio.extractedText.isEmpty { Text(audio.extractedText).font(.subheadline).foregroundStyle(Color.tenoraSecondaryText).lineLimit(2) }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(capture.createdAt, style: .time)
                if capture.isPinned { Image(systemName: "pin.fill").accessibilityLabel("Pinned") }
                if capture.reminder?.nextDate(after: Date()) != nil { Image(systemName: "bell").accessibilityLabel("Has a reminder") }
                if !capture.topics.isEmpty { Text(capture.topics.prefix(3).map { "#" + $0 }.joined(separator: " ")).lineLimit(1) }
            }.font(.caption).foregroundStyle(Color.tenoraSecondaryText)
        }.padding(.vertical, 8)
    }
}

struct SavedPhotoView: View {
    let url: URL
    @State private var image: UIImage?
    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFit() }
            else { Label("Photo", systemImage: "photo").foregroundStyle(Color.tenoraSecondaryText).frame(maxWidth: .infinity, minHeight: 60) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .task(id: url) { image = await SavedMediaService.thumbnail(at: url) }
    }
}

struct SavedDeletedView: View {
    @EnvironmentObject private var saved: SavedStore
    @State private var removing: SavedCapture?
    var body: some View {
        List {
            Section { Text("Deleted captures stay here for 30 days. Their reminders and suggestions are paused.").font(.footnote).foregroundStyle(Color.tenoraSecondaryText) }
            if saved.deleted.isEmpty { Text("Nothing recently deleted").foregroundStyle(Color.tenoraSecondaryText) }
            ForEach(saved.deleted) { capture in
                VStack(alignment: .leading, spacing: 8) {
                    Text(capture.title).lineLimit(3)
                    if let date = capture.deletedAt { Text("Deleted \(date.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(Color.tenoraSecondaryText) }
                    HStack {
                        Button("Restore") {
                            var restored = capture; restored.deletedAt = nil
                            if saved.update(restored) { Task { await ReminderService.shared.synchronizeCaptures(saved.captures, profileID: saved.repository.profileID) } }
                        }.buttonStyle(.borderless)
                        Spacer()
                        Button("Delete permanently", role: .destructive) { removing = capture }.buttonStyle(.borderless)
                    }
                }.padding(.vertical, 6).listRowBackground(Color.tenoraCard)
            }
            if let error = saved.errorMessage { Text(error).foregroundStyle(Color.tenoraSecondaryText) }
        }
        .tenoraAdaptiveScrollContent(maxWidth: 760)
        .scrollContentBackground(.hidden).background(TenoraScreenBackground()).tint(.tenoraForest)
        .navigationTitle("Recently Deleted")
        .confirmationDialog("Permanently delete this capture and its media?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("Delete permanently", role: .destructive) { if let removing { _ = saved.delete(removing.id, permanently: true) }; removing = nil }
            Button("Cancel", role: .cancel) { removing = nil }
        } message: { Text("This cannot be undone.") }
    }
}

struct SavedSettingsView: View {
    var body: some View {
        Form {
            Section("Private to you") {
                Label("Stored on this device", systemImage: "iphone")
                Text("Thoughts, photos, recordings, and searches in Saved stay on this device. They are not shared with your household.").font(.footnote).foregroundStyle(Color.tenoraSecondaryText)
                Text("Text recognition and supported voice transcription run on your device. Cloud assistance is not included in this build.").font(.footnote).foregroundStyle(Color.tenoraSecondaryText)
            }
            Section("Make it yours") {
                Text("Add #topics to a thought, pin something you want nearby, or set a reminder without creating a task.")
                Text("Worth another look uses only your activity in Saved. You can dismiss a suggestion or keep an individual capture out of suggestions.").font(.footnote).foregroundStyle(Color.tenoraSecondaryText)
            }
            Section {
                NavigationLink("Recently Deleted", destination: SavedDeletedView())
                NavigationLink("Backup & Restore", destination: DataPrivacySettingsView())
            } footer: { Text("Backups include Saved and its media. Keep exported backups somewhere private.") }
        }
        .tenoraAdaptiveScrollContent(maxWidth: 720)
        .scrollContentBackground(.hidden).background(TenoraScreenBackground()).navigationTitle("Saved settings").tint(.tenoraForest)
    }
}
