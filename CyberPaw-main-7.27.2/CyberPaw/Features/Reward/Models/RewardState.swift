import Foundation

struct CompletionRecord: Identifiable, Codable, Equatable {
    var id: UUID
    var taskId: UUID
    var completedAt: Date

    init(id: UUID = UUID(), taskId: UUID, completedAt: Date) {
        self.id = id
        self.taskId = taskId
        self.completedAt = completedAt
    }
}

struct RewardState: Codable, Equatable {
    var totalCompletedTasks: Int
    var currentStreak: Int
    var petMood: PetMood
    var completionHistory: [CompletionRecord]

    init(
        totalCompletedTasks: Int = 0,
        currentStreak: Int = 0,
        petMood: PetMood = .idle,
        completionHistory: [CompletionRecord] = []
    ) {
        self.totalCompletedTasks = totalCompletedTasks
        self.currentStreak = currentStreak
        self.petMood = petMood
        self.completionHistory = completionHistory
    }
}
