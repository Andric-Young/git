import Foundation

nonisolated struct SmartScheduleBlock: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var taskID: UUID
    var taskTitle: String
    var startTime: Date
    var endTime: Date
    var reason: String

    init(
        id: UUID = UUID(),
        taskID: UUID,
        taskTitle: String,
        startTime: Date,
        endTime: Date,
        reason: String
    ) {
        self.id = id
        self.taskID = taskID
        self.taskTitle = taskTitle
        self.startTime = startTime
        self.endTime = endTime
        self.reason = reason
    }

    var durationMinutes: Int {
        max(1, Int(endTime.timeIntervalSince(startTime) / 60))
    }
}

nonisolated struct SmartSchedulePlan: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var createdAt: Date
    var windowStart: Date
    var windowEnd: Date
    var blocks: [SmartScheduleBlock]
    var unscheduledTaskIDs: [UUID]

    init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        windowStart: Date,
        windowEnd: Date,
        blocks: [SmartScheduleBlock],
        unscheduledTaskIDs: [UUID]
    ) {
        self.id = id
        self.createdAt = createdAt
        self.windowStart = windowStart
        self.windowEnd = windowEnd
        self.blocks = blocks
        self.unscheduledTaskIDs = unscheduledTaskIDs
    }

    var totalFocusMinutes: Int {
        blocks.reduce(0) { $0 + $1.durationMinutes }
    }
}
