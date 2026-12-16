import CryptoKit
import SwiftData
import UIKit
import XCTest
@testable import Tenora

@MainActor
final class SavedCaptureTests: XCTestCase {
    private var directories: [URL] = []
    override func tearDown() { directories.forEach { try? FileManager.default.removeItem(at: $0) }; directories = []; super.tearDown() }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        directories.append(url)
        return url
    }
    private func store(profile: LocalProfileID = .offline) throws -> SavedStore {
        SavedStore(repository: SavedCaptureRepository(profileID: profile, baseURL: try directory(), groupURL: nil))
    }

    func testDraftAndCaptureSurviveReopeningWithoutBecomingTasks() throws {
        let saved = try store()
        saved.updateDraft(SavedDraft(text: "A little #Garden idea", attachments: []))
        XCTAssertTrue(saved.flushDraft())
        let reopened = SavedStore(repository: saved.repository)
        XCTAssertEqual(reopened.draft.text, "A little #Garden idea")
        let capture = try XCTUnwrap(reopened.saveDraft())
        XCTAssertEqual(capture.originalText, "A little #Garden idea")
        XCTAssertEqual(capture.topics, ["garden"])
        XCTAssertTrue(capture.linkedTaskIDs.isEmpty)
        let again = SavedStore(repository: saved.repository)
        XCTAssertEqual(again.captures.count, 1)
        XCTAssertTrue(again.draft.isEmpty)
    }

    func testExpiredDeletedMediaIsPurgedWhileRecentDeletionRemainsRecoverable() throws {
        let saved = try store()
        let attachment = try saved.repository.addMedia(Data([1, 2, 3]), kind: .photo, extension: "jpg")
        saved.updateDraft(SavedDraft(text: "Old deleted thought", attachments: [attachment]))
        var old = try XCTUnwrap(saved.saveDraft())
        old.deletedAt = Date().addingTimeInterval(-31 * 86_400)
        XCTAssertTrue(saved.update(old))
        XCTAssertTrue(saved.add("Recently deleted thought"))
        let recentID = try XCTUnwrap(saved.captures.first?.id)
        XCTAssertTrue(saved.delete(recentID))
        saved.purgeExpired()
        XCTAssertNil(saved.capture(old.id))
        XCTAssertNotNil(saved.capture(recentID))
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(saved.repository.mediaURL(attachment)).path))
    }

    func testSuggestedTopicsDoNotApplyUntilChosen() throws {
        let saved = try store()
        XCTAssertTrue(saved.add("First idea #garden"))
        XCTAssertTrue(saved.add("More garden plans"))
        let capture = try XCTUnwrap(saved.captures.first)
        XCTAssertEqual(saved.suggestedTopics(for: capture), ["garden"])
        XCTAssertTrue(capture.topics.isEmpty)
        XCTAssertTrue(capture.linkedTaskIDs.isEmpty)
    }

    func testProfilesNeverReadEachOthersCapturesOrDrafts() throws {
        let base = try directory()
        let a = SavedStore(repository: SavedCaptureRepository(profileID: .init(rawValue: "adult/a"), baseURL: base, groupURL: nil))
        let b = SavedStore(repository: SavedCaptureRepository(profileID: .init(rawValue: "adult_a"), baseURL: base, groupURL: nil))
        XCTAssertTrue(a.add("Private to A"))
        a.updateDraft(SavedDraft(text: "A's unfinished thought")); XCTAssertTrue(a.flushDraft())
        b.load()
        XCTAssertTrue(b.captures.isEmpty)
        XCTAssertTrue(b.draft.isEmpty)
        XCTAssertNotEqual(a.repository.root, b.repository.root)
    }

    func testCorruptLibraryIsNotOverwrittenByCaptureOrDraft() throws {
        let saved = try store()
        XCTAssertTrue(saved.add("Keep me"))
        let url = saved.repository.root.appendingPathComponent("library.json")
        let corrupt = Data("incomplete original bytes".utf8)
        try corrupt.write(to: url)
        let reopened = SavedStore(repository: saved.repository)
        XCTAssertFalse(reopened.ready)
        XCTAssertFalse(reopened.add("Must not overwrite"))
        reopened.updateDraft(SavedDraft(text: "Still in memory"))
        XCTAssertFalse(reopened.flushDraft())
        XCTAssertEqual(try Data(contentsOf: url), corrupt)
    }

    func testMediaSurvivesSoftDeleteRestoreAndBackup() throws {
        let saved = try store()
        let bytes = Data([1, 2, 3, 4, 5])
        let media = try saved.repository.addMedia(bytes, kind: .photo, extension: "jpg")
        saved.updateDraft(SavedDraft(text: "Kitchen idea", attachments: [media]))
        let capture = try XCTUnwrap(saved.saveDraft())
        XCTAssertTrue(saved.delete(capture.id))
        XCTAssertTrue(saved.captures.isEmpty)
        let archive = try saved.repository.archive()
        let destination = try store()
        try destination.restore(archive)
        XCTAssertEqual(destination.deleted.count, 1)
        var restored = try XCTUnwrap(destination.capture(capture.id)); restored.deletedAt = nil
        XCTAssertTrue(destination.update(restored))
        let url = try XCTUnwrap(destination.repository.mediaURL(media))
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        XCTAssertTrue(destination.delete(capture.id, permanently: true))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testInvalidBackupCannotReplaceExistingLibraryOrEscapeMediaDirectory() throws {
        let saved = try store()
        XCTAssertTrue(saved.add("Original"))
        let bad = SavedAttachment(kind: .photo, filename: "../../outside.jpg")
        let archive = SavedArchive(library: SavedLibrary(captures: [SavedCapture(body: "Bad", attachments: [bad])]), files: [bad.filename: Data([1])])
        XCTAssertThrowsError(try saved.restore(archive))
        saved.load()
        XCTAssertEqual(saved.captures.first?.body, "Original")
    }

    func testSharedPacketIsIdempotentAndBoundToItsOriginalProfile() throws {
        let base = try directory(), group = try directory()
        let a = SavedStore(repository: SavedCaptureRepository(profileID: .init(rawValue: "a"), baseURL: base, groupURL: group))
        let b = SavedStore(repository: SavedCaptureRepository(profileID: .init(rawValue: "b"), baseURL: base, groupURL: group))
        let packet = SavedIncomingPacket(profile: "a", text: "Shared privately")
        try packet.enqueue(in: group)
        b.importIncoming()
        XCTAssertTrue(b.captures.isEmpty)
        a.importIncoming()
        XCTAssertEqual(a.captures.count, 1)
        try packet.enqueue(in: group)
        a.importIncoming()
        XCTAssertEqual(a.captures.count, 1)
        XCTAssertTrue(try a.repository.incoming().isEmpty)
    }

    func testInterruptedRecordingRecoversIntoDraftOnlyOnce() throws {
        let saved = try store()
        let recording = try saved.repository.recordingDirectory().appendingPathComponent(UUID().uuidString + ".m4a")
        let data = Data([4, 3, 2, 1])
        try data.write(to: recording)
        saved.load()
        XCTAssertEqual(saved.draft.attachments.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: recording.path))
        saved.load()
        XCTAssertEqual(saved.draft.attachments.count, 1)
        let recovered = try XCTUnwrap(saved.draft.attachments.first)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(saved.repository.mediaURL(recovered))), data)
    }

    func testResurfacingHasReasonAndRespectsDismissalExclusionAndDeletion() throws {
        let saved = try store()
        let now = Date()
        let old = SavedCapture(body: "Garden plans", now: now.addingTimeInterval(-3 * 86_400))
        let merelyOld = SavedCapture(body: "An unrelated thought", now: now.addingTimeInterval(-100 * 86_400))
        try saved.repository.save(SavedLibrary(captures: [old, merelyOld], searches: [SavedSearch(query: "garden", date: now)]))
        saved.load()
        XCTAssertEqual(saved.suggestions().map(\.id), [old.id])
        XCTAssertTrue(saved.suggestions()[0].reason.contains("garden"))
        var value = old; value.excludeFromSuggestions = true; XCTAssertTrue(saved.update(value))
        XCTAssertTrue(saved.suggestions().isEmpty)
        value.excludeFromSuggestions = false; value.suggestionDismissed = true; XCTAssertTrue(saved.update(value))
        XCTAssertTrue(saved.suggestions().isEmpty)
        value.suggestionDismissed = false; value.deletedAt = now; XCTAssertTrue(saved.update(value))
        XCTAssertTrue(saved.suggestions().isEmpty)
    }

    func testFailedTaskLinkCanBeRetriedWithoutDuplicateTaskAndOriginalIsRetained() async throws {
        let saved = try store()
        XCTAssertTrue(saved.add("An idea with context"))
        let id = try XCTUnwrap(saved.captures.first?.id)
        let repository = SavedTestTasks()
        let tasks = TaskStore(repository: repository)
        repository.failSave = true
        let failed = await saved.createLinkedTask(from: id, title: "Act on the idea", nextStep: "Open the document", tasks: tasks)
        XCTAssertFalse(failed)
        let reservedID = try XCTUnwrap(saved.capture(id)?.pendingTaskID)
        repository.failSave = false
        let succeeded = await saved.createLinkedTask(from: id, title: "Act on the idea", nextStep: "Open the document", tasks: tasks)
        XCTAssertTrue(succeeded)
        XCTAssertEqual(tasks.tasks.map(\.id), [reservedID])
        XCTAssertEqual(saved.capture(id)?.linkedTaskIDs, [reservedID])
        XCTAssertEqual(saved.capture(id)?.body, "An idea with context")
        let completed = await tasks.complete(tasks.tasks[0]); XCTAssertTrue(completed)
        XCTAssertNotNil(saved.capture(id))
    }

    func testSearchIncludesAccentsTopicsAndCorrectedExtractedText() throws {
        var capture = SavedCapture(body: "Café on the corner #Food")
        var audio = SavedAttachment(kind: .audio, filename: UUID().uuidString + ".m4a")
        audio.extractedText = "Sarah recommended this restaurant"
        capture.attachments = [audio]
        XCTAssertTrue(capture.matches("cafe Sarah"))
        XCTAssertTrue(capture.matches("food"))
        XCTAssertFalse(capture.matches("unrelated"))
    }

    func testRecurringReminderKeepsLocalClockTimeAcrossDaylightSaving() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Chicago"))
        let first = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 9)))
        let after = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 8)))
        let next = try XCTUnwrap(CaptureReminder(date: first, frequency: .daily).nextDate(after: after, calendar: calendar))
        XCTAssertEqual(calendar.component(.hour, from: next), 9)
        XCTAssertEqual(calendar.component(.day, from: next), 8)
        XCTAssertNil(CaptureReminder(date: first).nextDate(after: after, calendar: calendar))
    }

    func testTenoraBackupCoversSavedOriginalsAndAcceptsPreviousVersion() throws {
        let saved = try store()
        XCTAssertTrue(saved.add("Keep this original"))
        let container = try TenoraModelContainerFactory.makeInMemory()
        let data = try TenoraDataArchive.make(context: container.mainContext, transitionPlans: [], savedArchive: saved.repository.archive())
        let payload = try TenoraDataArchive.decode(data)
        XCTAssertEqual(payload.saved?.library.captures.first?.originalText, "Keep this original")
        let oldData = try TenoraDataArchive.make(context: container.mainContext, transitionPlans: [])
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: oldData) as? [String: Any]); json["version"] = 1
        let old = try TenoraDataArchive.decode(JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(old.saved)
    }

    func testPhotoTextRecognitionRunsLocallyAndBecomesSearchable() async throws {
        let saved = try store()
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 700, height: 150))
        let image = renderer.image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 700, height: 150))
            ("Garden Plans" as NSString).draw(at: CGPoint(x: 30, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 44), .foregroundColor: UIColor.black])
        }
        let media = try saved.repository.addMedia(XCTUnwrap(image.pngData()), kind: .photo, extension: "png")
        saved.updateDraft(SavedDraft(attachments: [media]))
        XCTAssertNotNil(saved.saveDraft())
        await saved.processPhotoText()
        XCTAssertTrue(try XCTUnwrap(saved.captures.first).matches("garden"))
    }
}

@MainActor
private final class SavedTestTasks: TaskRepository {
    var tasks: [TenoraTask] = []
    var failSave = false
    func fetchTasks() async throws -> [TenoraTask] { tasks }
    func save(_ task: TenoraTask) async throws {
        if failSave { throw SavedError.unavailable }
        tasks.removeAll { $0.id == task.id }; tasks.append(task)
    }
    func delete(id: UUID) async throws { tasks.removeAll { $0.id == id } }
    func deleteAll() async throws { tasks = [] }
}
