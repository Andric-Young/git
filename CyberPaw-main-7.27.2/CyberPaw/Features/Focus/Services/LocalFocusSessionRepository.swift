import Foundation

final class LocalFocusSessionRepository: FocusSessionRepository {
    private let storage: FileStorageStore
    private let memoryEventRepository: MemoryEventRepository?
    private let key = "completed_focus_sessions"

    init(storage: FileStorageStore, memoryEventRepository: MemoryEventRepository? = nil) {
        self.storage = storage
        self.memoryEventRepository = memoryEventRepository
    }

    func fetchCompletedSessions() async throws -> [CompletedFocusSession] {
        try storage.load([CompletedFocusSession].self, key: key, default: [])
    }

    func saveCompletedSession(_ session: CompletedFocusSession) async throws {
        var sessions = try await fetchCompletedSessions()
        sessions.append(session)
        try storage.save(sessions, key: key)
        try await memoryEventRepository?.saveEvent(
            MemoryEvent(
                kind: .focusSessionCompleted,
                sourceType: .focusSession,
                sourceObjectID: session.id,
                occurredAt: session.endTime,
                payload: .focusOutcome(
                    taskID: session.taskId,
                    durationSeconds: session.durationSeconds,
                    wasCompleted: session.wasCompleted
                ),
                sensitivity: .low
            )
        )
    }
}
