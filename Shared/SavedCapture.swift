import Foundation

struct SavedAttachment: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case photo, audio }
    var id = UUID()
    var kind: Kind
    var filename: String
    var duration: TimeInterval?
    var extractedText = ""
    var textProcessed = false
}

struct CaptureReminder: Codable, Equatable, Sendable {
    enum Frequency: String, Codable, CaseIterable, Sendable {
        case once, daily, weekly, monthly
        var title: String { rawValue.capitalized }
    }
    var date: Date
    var frequency: Frequency = .once

    func nextDate(after now: Date, calendar: Calendar = .autoupdatingCurrent) -> Date? {
        if date > now { return date }
        guard frequency != .once else { return nil }
        var parts = calendar.dateComponents([.hour, .minute], from: date)
        if frequency == .weekly { parts.weekday = calendar.component(.weekday, from: date) }
        if frequency == .monthly { parts.day = calendar.component(.day, from: date) }
        return calendar.nextDate(after: now, matching: parts, matchingPolicy: .nextTime)
    }
}

struct SavedCapture: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var body: String
    var originalText: String
    var createdAt = Date()
    var updatedAt = Date()
    var attachments: [SavedAttachment] = []
    var topics: [String] = []
    var isPinned = false
    var deletedAt: Date?
    var reminder: CaptureReminder?
    var linkedTaskIDs: [UUID] = []
    var pendingTaskID: UUID?
    var revisitAt: Date?
    var suggestionDismissed = false
    var excludeFromSuggestions = false

    init(id: UUID = UUID(), body: String, attachments: [SavedAttachment] = [], now: Date = Date()) {
        self.id = id
        self.body = body
        originalText = body
        self.attachments = attachments
        createdAt = now
        updatedAt = now
        topics = Self.hashtags(in: body)
    }

    var searchableText: String { ([body, originalText] + topics + attachments.map(\.extractedText)).joined(separator: "\n") }
    var title: String {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { return String((text.components(separatedBy: .newlines).first ?? text).prefix(120)) }
        if attachments.contains(where: { $0.kind == .photo }) { return "Saved photo" }
        return "Voice thought"
    }
    var firstURL: URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let range = NSRange(body.startIndex..., in: body)
        return detector.matches(in: body, range: range).compactMap(\.url).first { ["http", "https"].contains($0.scheme?.lowercased() ?? "") }
    }
    var kind: SavedFilter { !attachments.isEmpty ? .media : firstURL != nil ? .links : .thoughts }
    func matches(_ query: String) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy {
            searchableText.range(of: String($0), options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
    static func hashtags(in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}_])#([\\p{L}\\p{N}_-]+)") else { return [] }
        return Array(Set(regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range(at: 1), in: text).map { String(text[$0]).lowercased() }
        })).sorted()
    }
}

enum SavedFilter: String, CaseIterable, Identifiable {
    case all = "All", thoughts = "Thoughts", links = "Links", media = "Media"
    var id: String { rawValue }
}

struct SavedDraft: Codable, Equatable, Sendable {
    var text = ""
    var attachments: [SavedAttachment] = []
    var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments.isEmpty }
}

struct SavedSearch: Codable, Equatable, Sendable {
    var query: String
    var date: Date
}

struct SavedLibrary: Codable, Equatable, Sendable {
    var version = 1
    var captures: [SavedCapture] = []
    var draft = SavedDraft()
    var searches: [SavedSearch] = []
}

struct SavedArchive: Codable, Equatable, Sendable {
    var library: SavedLibrary
    var files: [String: Data]

    func validate() throws {
        guard library.version == 1,
              Set(library.captures.map(\.id)).count == library.captures.count,
              files.values.reduce(0, { $0 + $1.count }) <= 250_000_000 else { throw SavedError.invalidBackup }
        let attachments = library.captures.flatMap(\.attachments) + library.draft.attachments
        guard files.keys.allSatisfy(SavedPaths.validFilename),
              attachments.allSatisfy({ SavedPaths.validFilename($0.filename) && files[$0.filename] != nil }),
              library.captures.allSatisfy({ !$0.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !$0.attachments.isEmpty }) else {
            throw SavedError.invalidBackup
        }
    }
}

enum SavedError: LocalizedError {
    case invalidBackup, unavailable, tooLarge, empty, unsupportedMedia
    var errorDescription: String? {
        switch self {
        case .invalidBackup: "The Saved backup is incomplete or contains invalid media. Nothing was replaced."
        case .unavailable: "Tenora couldn't open Saved. Your existing files have not been changed."
        case .tooLarge: "Choose a photo or recording smaller than 25 MB."
        case .empty: "Add a thought, link, photo, or recording before saving."
        case .unsupportedMedia: "This file couldn't be opened. Your original has not been changed."
        }
    }
}

enum SavedPaths {
    static let group = "group.com.tenora.app"
    static let activeProfileKey = "saved.activeProfile"
    static func groupURL() -> URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) }
    static func validFilename(_ value: String) -> Bool {
        let parts = value.split(separator: ".")
        return parts.count == 2 && UUID(uuidString: String(parts[0])) != nil && parts[1].allSatisfy({ $0.isLetter || $0.isNumber }) && parts[1].count <= 8
    }
    static func profileComponent(_ value: String) -> String {
        Data(value.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "=", with: "")
    }
    static func inbox(in root: URL, profile: String) -> URL {
        root.appendingPathComponent("SavedInbox", isDirectory: true).appendingPathComponent(profileComponent(profile), isDirectory: true)
    }
}

struct SavedIncomingMedia: Codable, Sendable {
    var data: Data
    var kind: SavedAttachment.Kind
    var fileExtension: String
}

struct SavedIncomingPacket: Codable, Sendable {
    var id = UUID()
    var profile: String
    var text: String
    var createdAt = Date()
    var media: [SavedIncomingMedia] = []

    func enqueue(in groupURL: URL) throws {
        guard media.count <= 8, media.allSatisfy({ $0.data.count <= 25_000_000 }),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !media.isEmpty else { throw SavedError.empty }
        let directory = SavedPaths.inbox(in: groupURL, profile: profile)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: directory.appendingPathComponent(id.uuidString + ".json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
