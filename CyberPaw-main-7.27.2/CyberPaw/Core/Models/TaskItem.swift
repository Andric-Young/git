import Foundation

nonisolated struct TaskItem: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var title: String
    var description: String
    var deadline: Date
    var priority: TaskPriority
    var isCompleted: Bool
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        title: String,
        description: String = "",
        deadline: Date,
        priority: TaskPriority,
        isCompleted: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.deadline = deadline
        self.priority = priority
        self.isCompleted = isCompleted
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

nonisolated enum TaskPriority: Int, Codable, CaseIterable, Identifiable, Sendable {
    case low = 0
    case medium = 1
    case high = 2
    case urgent = 3

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        case .urgent: return "Urgent"
        }
    }
}

nonisolated enum DeadlineUrgency: String, Codable, CaseIterable, Identifiable, Sendable {
    case overdue
    case dueToday
    case dueSoon
    case normal

    var id: String { rawValue }

    var label: String {
        switch self {
        case .overdue: return "Overdue"
        case .dueToday: return "Today"
        case .dueSoon: return "Soon"
        case .normal: return "Normal"
        }
    }

    var sortRank: Int {
        switch self {
        case .overdue: return 0
        case .dueToday: return 1
        case .dueSoon: return 2
        case .normal: return 3
        }
    }

    var isAttentionWorthy: Bool {
        self == .overdue || self == .dueToday || self == .dueSoon
    }
}

nonisolated struct TaskContext: Codable, Equatable, Sendable {
    var prioritizedTasks: [TaskItem]
    var topUrgency: DeadlineUrgency?
    var completedTodayCount: Int
    var topRecommendation: TaskRecommendation?

    static let empty = TaskContext(
        prioritizedTasks: [],
        topUrgency: nil,
        completedTodayCount: 0,
        topRecommendation: nil
    )
}
