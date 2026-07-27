import Foundation

// Legacy settings representation. Persistent memory will bridge these explicit
// choices to verified MemoryRecord values while existing callers migrate.
nonisolated struct UserPreferences: Codable, Equatable, Sendable {
    var preferredName: String
    var encouragementStyle: EncouragementStyle
    var reminderSensitivity: ReminderSensitivity

    static let `default` = UserPreferences(
        preferredName: "",
        encouragementStyle: .balanced,
        reminderSensitivity: .medium
    )
}

nonisolated enum EncouragementStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case gentle
    case balanced
    case energetic

    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

nonisolated enum ReminderSensitivity: String, Codable, CaseIterable, Identifiable, Sendable {
    case low
    case medium
    case high

    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

// Legacy append-only chat memory. A future migration will preserve each
// summary as evidence-backed memory without breaking current repository APIs.
nonisolated struct ConversationSummary: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var summary: String
    var createdAt: Date

    init(id: UUID = UUID(), summary: String, createdAt: Date = Date()) {
        self.id = id
        self.summary = summary
        self.createdAt = createdAt
    }
}

nonisolated struct MemoryContext: Codable, Equatable, Sendable {
    var preferences: UserPreferences
    var recentSummaries: [ConversationSummary]

    static let empty = MemoryContext(preferences: .default, recentSummaries: [])
}
