import Foundation

/// Separate from the frozen task/habit SwiftData graph. Only this process edits the
/// index; the Share extension writes uniquely named, profile-bound incoming packets.
@MainActor
final class SavedCaptureRepository {
    let profileID: LocalProfileID
    let root: URL
    let groupURL: URL?
    private let manager = FileManager.default

    init(profileID: LocalProfileID, baseURL: URL? = nil, groupURL: URL? = SavedPaths.groupURL()) {
        self.profileID = profileID
        self.groupURL = groupURL
        let base = baseURL ?? manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Saved", isDirectory: true)
        root = base.appendingPathComponent(profileID.storageComponent, isDirectory: true)
    }

    func load() throws -> SavedLibrary {
        let url = root.appendingPathComponent("library.json")
        guard manager.fileExists(atPath: url.path) else { return SavedLibrary() }
        let library = try JSONDecoder().decode(SavedLibrary.self, from: Data(contentsOf: url))
        guard library.version == 1, Set(library.captures.map(\.id)).count == library.captures.count else { throw SavedError.unavailable }
        return library
    }

    func save(_ library: SavedLibrary) throws {
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(library).write(to: root.appendingPathComponent("library.json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func mediaURL(_ attachment: SavedAttachment) -> URL? {
        guard SavedPaths.validFilename(attachment.filename) else { return nil }
        return root.appendingPathComponent("Media", isDirectory: true).appendingPathComponent(attachment.filename)
    }

    func addMedia(_ data: Data, kind: SavedAttachment.Kind, extension suffix: String, duration: TimeInterval? = nil, id: UUID = UUID()) throws -> SavedAttachment {
        guard !data.isEmpty else { throw SavedError.unsupportedMedia }
        guard data.count <= 25_000_000 else { throw SavedError.tooLarge }
        let safeSuffix = String(suffix.lowercased().filter { $0.isLetter || $0.isNumber }.prefix(8))
        let filename = id.uuidString + "." + (safeSuffix.isEmpty ? "dat" : safeSuffix)
        let attachment = SavedAttachment(kind: kind, filename: filename, duration: duration)
        guard let url = mediaURL(attachment) else { throw SavedError.unsupportedMedia }
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return attachment
    }

    func recordingDirectory() throws -> URL {
        let directory = root.appendingPathComponent("Recordings", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    func interruptedRecordings() -> [URL] {
        ((try? manager.contentsOfDirectory(at: root.appendingPathComponent("Recordings"), includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "m4a" && SavedPaths.validFilename($0.lastPathComponent) }
    }

    func archive(_ library: SavedLibrary? = nil) throws -> SavedArchive {
        let library = try library ?? load()
        let attachments = library.captures.flatMap(\.attachments) + library.draft.attachments
        var files: [String: Data] = [:]
        for attachment in attachments {
            guard let url = mediaURL(attachment) else { throw SavedError.invalidBackup }
            files[attachment.filename] = try Data(contentsOf: url)
        }
        let archive = SavedArchive(library: library, files: files)
        try archive.validate()
        return archive
    }

    func restore(_ archive: SavedArchive) throws {
        try archive.validate()
        let parent = root.deletingLastPathComponent()
        let stage = parent.appendingPathComponent("stage-" + UUID().uuidString, isDirectory: true)
        let previous = parent.appendingPathComponent("previous-" + UUID().uuidString, isDirectory: true)
        defer { try? manager.removeItem(at: stage) }
        try manager.createDirectory(at: stage.appendingPathComponent("Media"), withIntermediateDirectories: true)
        for (name, data) in archive.files {
            try data.write(to: stage.appendingPathComponent("Media").appendingPathComponent(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        try JSONEncoder().encode(archive.library).write(to: stage.appendingPathComponent("library.json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        let hadExisting = manager.fileExists(atPath: root.path)
        if hadExisting { try manager.moveItem(at: root, to: previous) }
        do { try manager.moveItem(at: stage, to: root) }
        catch {
            if hadExisting { try? manager.moveItem(at: previous, to: root) }
            throw error
        }
        try? manager.removeItem(at: previous)
    }

    func removeUnreferencedMedia(library: SavedLibrary) {
        let retained = Set((library.captures.flatMap(\.attachments) + library.draft.attachments).map(\.filename))
        let media = root.appendingPathComponent("Media", isDirectory: true)
        for url in (try? manager.contentsOfDirectory(at: media, includingPropertiesForKeys: nil)) ?? [] where !retained.contains(url.lastPathComponent) {
            try? manager.removeItem(at: url)
        }
    }

    func removeAll() throws {
        if manager.fileExists(atPath: root.path) { try manager.removeItem(at: root) }
        if let groupURL {
            let inbox = SavedPaths.inbox(in: groupURL, profile: profileID.rawValue)
            if manager.fileExists(atPath: inbox.path) { try manager.removeItem(at: inbox) }
        }
    }

    func incoming() throws -> [(URL, SavedIncomingPacket)] {
        guard let groupURL else { return [] }
        let inbox = SavedPaths.inbox(in: groupURL, profile: profileID.rawValue)
        guard manager.fileExists(atPath: inbox.path) else { return [] }
        return try manager.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.map { url in
                let packet = try JSONDecoder().decode(SavedIncomingPacket.self, from: Data(contentsOf: url))
                guard packet.profile == profileID.rawValue else { throw SavedError.unavailable }
                return (url, packet)
            }.sorted { $0.1.createdAt < $1.1.createdAt }
    }
}
