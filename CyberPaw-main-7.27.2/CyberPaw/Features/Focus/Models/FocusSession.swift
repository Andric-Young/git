import Foundation

nonisolated enum FocusSessionStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case idle
    case running
    case paused
    case completed
    case ended

    var id: String { rawValue }

    var label: String {
        switch self {
        case .idle: return "Idle"
        case .running: return "Running"
        case .paused: return "Paused"
        case .completed: return "Completed"
        case .ended: return "Ended"
        }
    }
}

nonisolated struct FocusSessionState: Codable, Equatable, Sendable {
    var selectedTaskId: UUID?
    var startTime: Date?
    var remainingSeconds: Int
    var durationSeconds: Int
    var status: FocusSessionStatus
    var isBreak: Bool
    var interruptionCount: Int
    var totalAwaySeconds: Int
    var currentAwayStart: Date?
    var lastAwaySeconds: Int?

    static let idle = FocusSessionState(
        selectedTaskId: nil,
        startTime: nil,
        remainingSeconds: FocusDefaults.workDurationSeconds,
        durationSeconds: FocusDefaults.workDurationSeconds,
        status: .idle,
        isBreak: false,
        interruptionCount: 0,
        totalAwaySeconds: 0,
        currentAwayStart: nil,
        lastAwaySeconds: nil
    )
}

nonisolated struct CompletedFocusSession: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var taskId: UUID?
    var startTime: Date
    var endTime: Date
    var durationSeconds: Int
    var wasCompleted: Bool
    var interruptionCount: Int?
    var totalAwaySeconds: Int?

    init(
        id: UUID = UUID(),
        taskId: UUID?,
        startTime: Date,
        endTime: Date,
        durationSeconds: Int,
        wasCompleted: Bool,
        interruptionCount: Int = 0,
        totalAwaySeconds: Int = 0
    ) {
        self.id = id
        self.taskId = taskId
        self.startTime = startTime
        self.endTime = endTime
        self.durationSeconds = durationSeconds
        self.wasCompleted = wasCompleted
        self.interruptionCount = interruptionCount
        self.totalAwaySeconds = totalAwaySeconds
    }
}

nonisolated enum FocusDefaults {
    static let minimumDurationMinutes = 1
    static let maximumDurationMinutes = 180
    static let workDurationMinutes = 25
    static let breakDurationMinutes = 5
    static let workDurationSeconds = 25 * 60
    static let breakDurationSeconds = 5 * 60
    static let minimumInterruptionSeconds = 5
}
