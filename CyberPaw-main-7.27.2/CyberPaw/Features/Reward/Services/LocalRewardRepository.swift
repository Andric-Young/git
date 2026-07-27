import Foundation

final class LocalRewardRepository: RewardRepository {
    private let storage: FileStorageStore
    private let memoryEventRepository: MemoryEventRepository?
    private let key = "reward_state"

    init(storage: FileStorageStore, memoryEventRepository: MemoryEventRepository? = nil) {
        self.storage = storage
        self.memoryEventRepository = memoryEventRepository
    }

    func fetchRewardState() async throws -> RewardState {
        try storage.load(RewardState.self, key: key, default: RewardState())
    }

    func saveRewardState(_ state: RewardState) async throws {
        try storage.save(state, key: key)
    }

    func recordTaskCompletion(taskId: UUID, completedAt: Date) async throws -> RewardState {
        var state = try await fetchRewardState()
        var newCompletion: CompletionRecord?
        if !state.completionHistory.contains(where: { $0.taskId == taskId }) {
            let record = CompletionRecord(taskId: taskId, completedAt: completedAt)
            state.completionHistory.append(record)
            newCompletion = record
        }
        state.completionHistory.sort { $0.completedAt < $1.completedAt }
        state.totalCompletedTasks = state.completionHistory.count
        state.currentStreak = Self.computeStreak(from: state.completionHistory)
        state.petMood = .celebrating
        try await saveRewardState(state)
        if let newCompletion {
            try await emitMemoryEvents(for: state, completion: newCompletion)
        }
        return state
    }

    private func emitMemoryEvents(
        for state: RewardState,
        completion: CompletionRecord
    ) async throws {
        guard let memoryEventRepository else { return }

        let milestone = Self.milestoneDescription(for: state)
        try await memoryEventRepository.saveEvent(
            MemoryEvent(
                kind: .rewardStateChanged,
                sourceType: .rewardEvent,
                sourceObjectID: completion.id,
                occurredAt: completion.completedAt,
                payload: .rewardState(
                    totalCompletedTasks: state.totalCompletedTasks,
                    currentStreak: state.currentStreak,
                    milestone: milestone
                ),
                sensitivity: .low
            )
        )

        if let milestone {
            try await memoryEventRepository.saveEvent(
                MemoryEvent(
                    kind: .rewardMilestone,
                    sourceType: .rewardEvent,
                    sourceObjectID: completion.id,
                    occurredAt: completion.completedAt,
                    payload: .rewardState(
                        totalCompletedTasks: state.totalCompletedTasks,
                        currentStreak: state.currentStreak,
                        milestone: milestone
                    ),
                    sensitivity: .low
                )
            )
        }
    }

    private static func computeStreak(from history: [CompletionRecord], calendar: Calendar = .current) -> Int {
        let days = Set(history.map { calendar.startOfDay(for: $0.completedAt) })
        guard !days.isEmpty else { return 0 }

        var streak = 0
        var currentDay = calendar.startOfDay(for: Date())
        while days.contains(currentDay) {
            streak += 1
            guard let previousDay = calendar.date(byAdding: .day, value: -1, to: currentDay) else {
                break
            }
            currentDay = previousDay
        }
        return streak
    }

    private static func milestoneDescription(for state: RewardState) -> String? {
        if state.totalCompletedTasks > 0, state.totalCompletedTasks.isMultiple(of: 5) {
            return "User reached \(state.totalCompletedTasks) completed tasks."
        }
        if state.currentStreak >= 3 {
            return "User reached a \(state.currentStreak)-day completion streak."
        }
        return nil
    }
}
