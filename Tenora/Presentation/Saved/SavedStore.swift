import Foundation

struct SavedSuggestion: Identifiable {
    let capture: SavedCapture
    let reason: String
    var id: UUID { capture.id }
}

@MainActor
final class SavedStore: ObservableObject {
    @Published private(set) var library = SavedLibrary()
    @Published private(set) var ready = false
    @Published var errorMessage: String?
    @Published var draft = SavedDraft()
    let repository: SavedCaptureRepository
    private var draftSave: Task<Void, Never>?
    private var processingPhotos = false

    init(repository: SavedCaptureRepository) {
        self.repository = repository
        load()
    }

    var captures: [SavedCapture] { library.captures.filter { $0.deletedAt == nil }.sorted { $0.createdAt > $1.createdAt } }
    var deleted: [SavedCapture] { library.captures.filter { $0.deletedAt != nil }.sorted { $0.deletedAt! > $1.deletedAt! } }
    var topics: [String] { Array(Set(captures.flatMap(\.topics))).sorted() }

    func load() {
        do {
            library = try repository.load()
            draft = library.draft
            ready = true
            errorMessage = nil
        } catch {
            ready = false
            errorMessage = "Saved couldn't be opened. Nothing was overwritten. Try opening Tenora again."
            return
        }
        do { try recoverRecordings() }
        catch { errorMessage = "An interrupted recording is still kept on this device. Open Tenora again to retry recovering it." }
        purgeExpired()
    }

    func purgeExpired(now: Date = Date()) {
        guard ready else { return }
        var next = library
        let cutoff = now.addingTimeInterval(-30 * 86_400)
        next.captures.removeAll { ($0.deletedAt ?? .distantFuture) < cutoff }
        guard next != library else { return }
        do { try commit(next); repository.removeUnreferencedMedia(library: library) }
        catch { errorMessage = "Some expired deleted captures couldn't be removed. Tenora will retry when you reopen it." }
    }

    private func recoverRecordings() throws {
        for url in repository.interruptedRecordings() {
            let known = library.captures.flatMap(\.attachments) + draft.attachments
            if !known.contains(where: { $0.filename == url.lastPathComponent }) {
                let data = try Data(contentsOf: url)
                guard !data.isEmpty else { continue }
                let attachment = try repository.addMedia(data, kind: .audio, extension: "m4a", id: UUID(uuidString: url.deletingPathExtension().lastPathComponent) ?? UUID())
                draft.attachments.append(attachment)
                try commit(library)
            }
            try FileManager.default.removeItem(at: url)
        }
    }

    func processPhotoText() async {
        guard ready, !processingPhotos else { return }
        processingPhotos = true
        defer { processingPhotos = false }
        for value in captures.filter({ $0.attachments.contains { $0.kind == .photo && !$0.textProcessed } }).prefix(12) {
            for attachment in value.attachments where attachment.kind == .photo && !attachment.textProcessed {
                guard !Task.isCancelled, let url = repository.mediaURL(attachment) else { return }
                do {
                    let text = try await SavedMediaService.imageText(at: url)
                    guard var latest = capture(value.id), latest.deletedAt == nil,
                          let index = latest.attachments.firstIndex(where: { $0.id == attachment.id }),
                          !latest.attachments[index].textProcessed else { continue }
                    latest.attachments[index].extractedText = text
                    latest.attachments[index].textProcessed = true
                    _ = update(latest)
                } catch { /* Original media remains available; another foreground pass can retry. */ }
            }
        }
    }

    func suggestedTopics(for capture: SavedCapture) -> [String] {
        Array(topics.filter { topic in
            !capture.topics.contains(topic) && capture.searchableText.range(
                of: "(?<![\\p{L}\\p{N}_])" + NSRegularExpression.escapedPattern(for: topic) + "(?![\\p{L}\\p{N}_])",
                options: [.regularExpression, .caseInsensitive]
            ) != nil
        }.prefix(3))
    }

    func updateDraft(_ value: SavedDraft) {
        draft = value
        draftSave?.cancel()
        draftSave = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            self?.flushDraft()
        }
    }

    @discardableResult
    func flushDraft() -> Bool {
        draftSave?.cancel()
        guard ready else { return false }
        do { try commit(library); return true }
        catch { errorMessage = "Your draft couldn't be saved. Keep Tenora open and try again."; return false }
    }

    func discardDraft() -> Bool {
        let previous = draft
        draft = SavedDraft()
        guard flushDraft() else { draft = previous; return false }
        repository.removeUnreferencedMedia(library: library)
        return true
    }

    @discardableResult
    func saveDraft() -> SavedCapture? {
        guard !draft.isEmpty else { errorMessage = SavedError.empty.localizedDescription; return nil }
        let capture = SavedCapture(body: draft.text.trimmingCharacters(in: .whitespacesAndNewlines), attachments: draft.attachments)
        var next = library
        next.captures.append(capture)
        let previous = draft
        draft = SavedDraft()
        do { try commit(next); return capture }
        catch { draft = previous; errorMessage = "Tenora couldn't save this thought. Your draft is still here."; return nil }
    }

    @discardableResult
    func add(_ text: String) -> Bool {
        guard ready, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        var next = library
        next.captures.append(SavedCapture(body: text))
        do { try commit(next); return true }
        catch { errorMessage = "Tenora couldn't save this thought."; return false }
    }

    @discardableResult
    func update(_ capture: SavedCapture) -> Bool {
        guard ready, let index = library.captures.firstIndex(where: { $0.id == capture.id }) else { return false }
        var next = library
        next.captures[index] = capture
        next.captures[index].updatedAt = Date()
        do { try commit(next); return true }
        catch { errorMessage = "This change couldn't be saved. Try again."; return false }
    }

    func capture(_ id: UUID) -> SavedCapture? { library.captures.first { $0.id == id } }

    @discardableResult
    func delete(_ id: UUID, permanently: Bool = false) -> Bool {
        var next = library
        if permanently { next.captures.removeAll { $0.id == id } }
        else if let index = next.captures.firstIndex(where: { $0.id == id }) { next.captures[index].deletedAt = Date() }
        do {
            try commit(next)
            if permanently { repository.removeUnreferencedMedia(library: library) }
            return true
        } catch { errorMessage = "Tenora couldn't delete that capture."; return false }
    }

    func rememberSearch(_ value: String) {
        let query = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 3 else { return }
        var next = library
        next.searches.removeAll { $0.query.localizedCaseInsensitiveCompare(query) == .orderedSame }
        next.searches.insert(SavedSearch(query: String(query.prefix(200)), date: Date()), at: 0)
        next.searches = Array(next.searches.prefix(10))
        do { try commit(next) } catch { errorMessage = "Tenora couldn't remember that search." }
    }

    func suggestions(now: Date = Date()) -> [SavedSuggestion] {
        let searches = library.searches.filter { now.timeIntervalSince($0.date) < 14 * 86_400 }
        return Array(captures.compactMap { capture -> SavedSuggestion? in
            guard !capture.excludeFromSuggestions, !capture.suggestionDismissed else { return nil }
            if let date = capture.revisitAt, date <= now { return SavedSuggestion(capture: capture, reason: "You chose to revisit this") }
            guard now.timeIntervalSince(capture.createdAt) >= 86_400,
                  let search = searches.first(where: { capture.matches($0.query) }) else { return nil }
            return SavedSuggestion(capture: capture, reason: "Related to your search for “\(search.query)”")
        }.prefix(3))
    }

    func importIncoming() {
        guard ready else { return }
        do {
            for (url, packet) in try repository.incoming() {
                if !library.captures.contains(where: { $0.id == packet.id }) {
                    var attachments: [SavedAttachment] = []
                    for media in packet.media {
                        attachments.append(try repository.addMedia(media.data, kind: media.kind, extension: media.fileExtension))
                    }
                    var next = library
                    next.captures.append(SavedCapture(id: packet.id, body: packet.text, attachments: attachments, now: packet.createdAt))
                    try commit(next)
                }
                try FileManager.default.removeItem(at: url)
            }
        } catch { errorMessage = "Some shared items are still waiting. Open Saved again to retry; their originals are safe." }
    }

    func createLinkedTask(from id: UUID, title: String, nextStep: String, tasks: TaskStore) async -> Bool {
        guard var capture = capture(id), capture.deletedAt == nil else { return false }
        let taskID = capture.pendingTaskID ?? UUID()
        capture.pendingTaskID = taskID
        guard update(capture) else { return false }
        guard await tasks.createTask(title: title, notes: capture.body, id: taskID, nextStep: nextStep.isEmpty ? nil : nextStep) else {
            errorMessage = tasks.errorMessage
            return false
        }
        guard var latest = self.capture(id) else { return false }
        if !latest.linkedTaskIDs.contains(taskID) { latest.linkedTaskIDs.append(taskID) }
        latest.pendingTaskID = nil
        return update(latest)
    }

    func restore(_ archive: SavedArchive?) throws {
        try repository.restore(archive ?? SavedArchive(library: SavedLibrary(), files: [:]))
        load()
    }

    func deleteAll() throws {
        draftSave?.cancel()
        try repository.removeAll()
        library = SavedLibrary()
        draft = SavedDraft()
        ready = true
    }

    private func commit(_ value: SavedLibrary) throws {
        guard ready else { throw SavedError.unavailable }
        var next = value
        next.draft = draft
        try repository.save(next)
        library = next
        errorMessage = nil
    }
}
