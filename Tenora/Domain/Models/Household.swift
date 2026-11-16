import Foundation

enum HouseholdRole: String, Codable, CaseIterable, Sendable {
    case owner
    case admin
    case adult

    var displayName: String { rawValue.capitalized }
    var canManageInvitations: Bool { self == .owner || self == .admin }
}

enum HouseholdMembershipStatus: String, Codable, Sendable {
    case active
    case left
    case revoked
}

enum HouseholdInvitationStatus: String, Codable, Sendable {
    case pending
    case accepted
    case revoked
    case expired
}

enum HouseholdOwnershipTransferStatus: String, Codable, Sendable {
    case pending
    case accepted
    case cancelled
    case declined
    case expired
}

enum HouseholdTaskStatus: String, Codable, CaseIterable, Sendable {
    case inbox
    case active
    case scheduled
    case waiting
    case completed
}

enum HouseholdTaskPriority: String, Codable, CaseIterable, Sendable {
    case normal
    case important
    case critical

    var displayName: String { rawValue.capitalized }
}

enum HouseholdTaskEventType: String, Codable, Sendable {
    case created = "task_created"
    case updated = "task_updated"
    case assigned = "task_assigned"
    case completed = "task_completed"
    case reopened = "task_reopened"
    case deleted = "task_deleted"
    case restored = "task_restored"

    var description: String {
        switch self {
        case .created: "Created this task"
        case .updated: "Updated task details"
        case .assigned: "Changed the assignment"
        case .completed: "Completed this task"
        case .reopened: "Reopened this task"
        case .deleted: "Removed this task"
        case .restored: "Restored this task"
        }
    }

    var systemImage: String {
        switch self {
        case .created: "plus.circle"
        case .updated: "pencil.circle"
        case .assigned: "person.crop.circle.badge.checkmark"
        case .completed: "checkmark.circle.fill"
        case .reopened: "arrow.uturn.backward.circle"
        case .deleted: "archivebox.circle"
        case .restored: "arrow.uturn.forward.circle"
        }
    }
}

struct HouseholdTask: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let householdID: UUID
    var title: String
    var notes: String
    var status: HouseholdTaskStatus
    var priority: HouseholdTaskPriority
    var dueAt: Date?
    var scheduledAt: Date?
    var estimatedDurationMinutes: Int?
    var assignedTo: UUID?
    let createdBy: UUID
    var updatedBy: UUID
    var completedBy: UUID?
    var completedAt: Date?
    var version: Int
    let createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, title, notes, status, priority, version
        case householdID = "household_id"
        case dueAt = "due_at"
        case scheduledAt = "scheduled_at"
        case estimatedDurationMinutes = "estimated_duration_minutes"
        case assignedTo = "assigned_to"
        case createdBy = "created_by"
        case updatedBy = "updated_by"
        case completedBy = "completed_by"
        case completedAt = "completed_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
    }
}

struct NewHouseholdTask: Equatable, Sendable {
    let householdID: UUID
    let title: String
    let notes: String
    let priority: HouseholdTaskPriority
    let dueAt: Date?
    let assignedTo: UUID?
}

struct HouseholdTaskUpdate: Equatable, Sendable {
    let title: String
    let notes: String
    let priority: HouseholdTaskPriority
    let dueAt: Date?
    let assignedTo: UUID?
}

struct HouseholdTaskEvent: Identifiable, Codable, Equatable, Sendable {
    let id: Int64
    let taskID: UUID
    let householdID: UUID
    let actorUserID: UUID
    let eventType: HouseholdTaskEventType
    let taskVersion: Int
    let occurredAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case taskID = "task_id"
        case householdID = "household_id"
        case actorUserID = "actor_user_id"
        case eventType = "event_type"
        case taskVersion = "task_version"
        case occurredAt = "occurred_at"
    }
}

struct HouseholdTaskComment: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let taskID: UUID
    let householdID: UUID
    let authorUserID: UUID
    let body: String
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id, body
        case taskID = "task_id"
        case householdID = "household_id"
        case authorUserID = "author_user_id"
        case createdAt = "created_at"
    }
}

struct HouseholdTaskAttentionPreference: Identifiable, Codable, Equatable, Sendable {
    let taskID: UUID
    let householdID: UUID
    let userID: UUID
    let keepInFrontUntil: Date
    let createdAt: Date
    let updatedAt: Date

    var id: UUID { taskID }

    func isKeptInFront(at date: Date, calendar: Calendar = .current) -> Bool {
        date < keepInFrontUntil
            && calendar.isDate(date, inSameDayAs: keepInFrontUntil.addingTimeInterval(-1))
    }

    enum CodingKeys: String, CodingKey {
        case taskID = "task_id"
        case householdID = "household_id"
        case userID = "user_id"
        case keepInFrontUntil = "keep_in_front_until"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

enum HouseholdRoutineStatus: String, Codable, CaseIterable, Sendable {
    case active
    case paused

    var displayName: String { rawValue.capitalized }
}

struct HouseholdRoutine: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let householdID: UUID
    var title: String
    var notes: String
    var status: HouseholdRoutineStatus
    var weekdays: [Int]
    var assignedTo: UUID?
    let createdBy: UUID
    var updatedBy: UUID
    var version: Int
    let createdAt: Date
    var updatedAt: Date
    var archivedAt: Date?

    func isDue(on date: Date, calendar: Calendar = .current) -> Bool {
        status == .active
            && archivedAt == nil
            && weekdays.contains(calendar.component(.weekday, from: date))
    }

    func scheduleDescription(calendar: Calendar = .current) -> String {
        let normalized = Set(weekdays)
        if normalized.count == 7 { return "Every day" }
        let ordered = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
        return ordered.compactMap { weekday in
            normalized.contains(weekday) ? calendar.shortWeekdaySymbols[weekday - 1] : nil
        }.joined(separator: ", ")
    }

    enum CodingKeys: String, CodingKey {
        case id, title, notes, status, weekdays, version
        case householdID = "household_id"
        case assignedTo = "assigned_to"
        case createdBy = "created_by"
        case updatedBy = "updated_by"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case archivedAt = "archived_at"
    }
}

struct NewHouseholdRoutine: Equatable, Sendable {
    let householdID: UUID
    let title: String
    let notes: String
    let weekdays: [Int]
    let assignedTo: UUID?
}

struct HouseholdRoutineUpdate: Equatable, Sendable {
    let title: String
    let notes: String
    let weekdays: [Int]
    let assignedTo: UUID?
}

struct HouseholdRoutineCompletion: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let routineID: UUID
    let householdID: UUID
    let occurrenceDate: String
    let completedBy: UUID
    let completedAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case routineID = "routine_id"
        case householdID = "household_id"
        case occurrenceDate = "occurrence_date"
        case completedBy = "completed_by"
        case completedAt = "completed_at"
    }
}

enum HouseholdRoutineDay {
    static func key(for date: Date, calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            locale: Locale(identifier: "en_US_POSIX"),
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }

    static func date(from key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

struct HouseholdMembership: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let userID: UUID
    let role: HouseholdRole
    let status: HouseholdMembershipStatus
    let joinedAt: Date
    let displayName: String?
}

struct HouseholdOwnershipTransfer: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let householdID: UUID
    let requestedBy: UUID
    let recipientUserID: UUID
    let status: HouseholdOwnershipTransferStatus
    let expiresAt: Date
    let createdAt: Date

    var isPending: Bool { status == .pending && expiresAt > Date() }
}

struct HouseholdInvitation: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let recipientEmail: String?
    let role: HouseholdRole
    let status: HouseholdInvitationStatus
    let expiresAt: Date
}

struct HouseholdSnapshot: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let name: String
    let currentUserID: UUID
    let memberships: [HouseholdMembership]
    let invitations: [HouseholdInvitation]
    let ownershipTransfer: HouseholdOwnershipTransfer?

    var currentMembership: HouseholdMembership? {
        memberships.first { $0.userID == currentUserID && $0.status == .active }
    }

    var currentRole: HouseholdRole? { currentMembership?.role }
    var activeMembers: [HouseholdMembership] { memberships.filter { $0.status == .active } }
    var pendingInvitations: [HouseholdInvitation] { invitations.filter { $0.status == .pending } }

    func memberName(for userID: UUID) -> String {
        memberships.first { $0.userID == userID }?.displayName ?? "Name needed"
    }
}

struct CreatedHouseholdInvitation: Equatable, Sendable {
    let id: UUID
    let token: String
    let expiresAt: Date

    var shareURL: URL? {
        URL(string: "tenora://household/invite/\(token)")
    }
}

struct HouseholdInvitationPreview: Equatable, Sendable {
    let householdName: String
    let role: HouseholdRole
    let expiresAt: Date
    let status: HouseholdInvitationStatus

    var canAccept: Bool { status == .pending && expiresAt > Date() }
}

enum HouseholdServiceError: LocalizedError, Equatable, Sendable {
    case notConfigured
    case signInRequired
    case invalidName
    case invalidMemberName
    case invalidInvitation
    case service(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Household connections are not configured in this build."
        case .signInRequired:
            return "Sign in with your adult Tenora account to use a household."
        case .invalidName:
            return "Enter a household name between 1 and 100 characters."
        case .invalidMemberName:
            return "Add your name using 1 to 100 characters."
        case .invalidInvitation:
            return "That invitation code or link is not valid."
        case .service(let message):
            return message
        }
    }
}

enum HouseholdTaskServiceError: LocalizedError, Equatable, Sendable {
    case notConfigured
    case invalidTitle
    case invalidComment
    case changedElsewhere
    case service(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Household task sharing is not configured in this build."
        case .invalidTitle:
            return "Add a task title between 1 and 200 characters."
        case .invalidComment:
            return "Add a comment between 1 and 2,000 characters."
        case .changedElsewhere:
            return "This task changed on another device. Tenora refreshed the list so you can try again."
        case .service(let message):
            return message
        }
    }
}

enum HouseholdRoutineServiceError: LocalizedError, Equatable, Sendable {
    case notConfigured
    case invalidTitle
    case invalidNotes
    case invalidSchedule
    case changedElsewhere
    case service(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Household routines are not configured in this build."
        case .invalidTitle:
            return "Add a routine name between 1 and 200 characters."
        case .invalidNotes:
            return "Keep routine notes under 4,000 characters."
        case .invalidSchedule:
            return "Choose at least one day for this routine."
        case .changedElsewhere:
            return "This routine changed on another device. Tenora refreshed the list so you can try again."
        case .service(let message):
            return message
        }
    }
}
