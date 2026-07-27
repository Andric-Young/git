import Foundation

final class CompanionMemoryContextBuilder {
    private let taskRepository: any TaskRepository
    private let focusRepository: (any FocusSessionRepository)?
    private let memoryRetrievalService: any MemoryRetrievalService
    private let now: @Sendable () -> Date
    private let locale: @Sendable () -> Locale
    private let recentTurnLimit: Int
    private let memoryLimit: Int
    private let memoryTokenBudget: Int
    private let focusSessionLimit: Int

    init(
        taskRepository: any TaskRepository,
        focusRepository: (any FocusSessionRepository)? = nil,
        memoryRetrievalService: any MemoryRetrievalService,
        now: @escaping @Sendable () -> Date = { Date() },
        locale: @escaping @Sendable () -> Locale = { .current },
        recentTurnLimit: Int = 6,
        memoryLimit: Int = 6,
        memoryTokenBudget: Int = 600,
        focusSessionLimit: Int = 3
    ) {
        self.taskRepository = taskRepository
        self.focusRepository = focusRepository
        self.memoryRetrievalService = memoryRetrievalService
        self.now = now
        self.locale = locale
        self.recentTurnLimit = max(0, recentTurnLimit)
        self.memoryLimit = max(0, memoryLimit)
        self.memoryTokenBudget = max(0, memoryTokenBudget)
        self.focusSessionLimit = max(0, focusSessionLimit)
    }

    func makeRequest(
        userMessage: String,
        recentMessages: [ChatMessage],
        userID: UUID? = nil,
        sessionID: UUID? = nil,
        inputComplete: Bool? = nil,
        stickers: [CompanionStickerInput] = []
    ) async throws -> CompanionMemoryRequest {
        let timestamp = now()
        let tasks = try await taskRepository.fetchTasks()
        let taskContext = TaskPrioritizer.makeContext(from: tasks)
        let focusContext = try await makeFocusContext()
        let retrievalText = userMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        let retrievalResults: [MemoryRetrievalResult]
        if retrievalText.isEmpty {
            // Sticker-only messages and "Finish thought" contain no semantic query.
            // Avoid sending an invalid empty string to the embeddings backend.
            retrievalResults = []
        } else {
            retrievalResults = try await memoryRetrievalService.retrieve(
                for: MemoryQuery(
                    text: retrievalText,
                    validAt: timestamp,
                    userID: userID,
                    relatedTaskID: taskContext.prioritizedTasks.first(where: { !$0.isCompleted })?.id,
                    relatedFocusSessionID: focusContext.recentCompletedSessions.first?.id,
                    limit: memoryLimit,
                    tokenBudget: memoryTokenBudget
                )
            )
        }

        let envelope = MemoryContextEnvelope(
            memories: retrievalResults.map(MemoryContextEntry.init(result:)),
            retrievalGeneratedAt: timestamp,
            estimatedTokenBudget: memoryTokenBudget
        )

        return CompanionMemoryRequest(
            userID: userID,
            sessionID: sessionID,
            userMessage: userMessage,
            recentTurns: Self.recentTurns(
                from: recentMessages,
                limit: recentTurnLimit
            ),
            taskContext: taskContext,
            focusContext: focusContext,
            memoryContext: envelope,
            currentTimestamp: timestamp,
            localeIdentifier: locale().identifier,
            inputComplete: inputComplete,
            stickers: stickers,
            includeSticker: nil
        )
    }

    private func makeFocusContext() async throws -> CompanionFocusContext {
        guard let focusRepository else { return .empty }
        let sessions = try await focusRepository.fetchCompletedSessions()
        let sorted = sessions.sorted { lhs, rhs in
            if lhs.endTime != rhs.endTime {
                return lhs.endTime > rhs.endTime
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        let recent = Array(sorted.prefix(focusSessionLimit))
        return CompanionFocusContext(
            recentCompletedSessions: recent,
            activeTaskID: recent.first?.taskId,
            totalCompletedSessionCount: sessions.count
        )
    }

    static func recentTurns(
        from messages: [ChatMessage],
        limit: Int
    ) -> [CompanionTurnContext] {
        guard limit > 0 else { return [] }
        return messages
            .suffix(limit)
            .map(CompanionTurnContext.init(message:))
    }
}
