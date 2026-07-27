import Foundation

protocol TaskRepository {
    func fetchTasks() async throws -> [TaskItem]
    func saveTask(_ task: TaskItem) async throws
    func deleteTask(id: UUID) async throws
}

protocol SmartScheduleRepository {
    func fetchPlan() async throws -> SmartSchedulePlan?
    func savePlan(_ plan: SmartSchedulePlan) async throws
}

nonisolated protocol MemoryRepository: Sendable {
    func fetchPreferences() async throws -> UserPreferences
    func savePreferences(_ preferences: UserPreferences) async throws
    func fetchRecentSummaries(limit: Int) async throws -> [ConversationSummary]
    func saveConversationSummary(_ summary: ConversationSummary) async throws

    func saveMemory(_ memory: MemoryRecord) async throws
    func fetchMemory(id: UUID) async throws -> MemoryRecord?
    func fetchProfile(category: MemoryKind?, status: MemoryStatus?) async throws -> [MemoryRecord]
    func searchCandidates(for query: MemoryQuery) async throws -> [MemoryRecord]
    func applyMutation(_ mutation: MemoryMutation) async throws -> MemoryMutationPersistenceResult
    func confirmMemory(id: UUID) async throws -> MemoryRecord
    func editMemory(id: UUID, replacement: MemoryRecord) async throws -> MemoryRecord
    func deleteMemory(id: UUID) async throws -> MemoryBulkDeletionResult
    func deleteMemories(kind: MemoryKind) async throws -> MemoryBulkDeletionResult
    func deleteMemories(createdIn range: DateInterval) async throws -> MemoryBulkDeletionResult
    func deleteAllMemories() async throws -> MemoryBulkDeletionResult
    func deleteLegacySummaries(containing assertions: [String]) async throws -> Int

    func saveSuppressionRule(_ rule: MemorySuppressionRule) async throws
    func fetchSuppressionRules() async throws -> [MemorySuppressionRule]
    func deleteSuppressionRule(id: UUID) async throws

    func migrateLegacyConversationSummaries() async throws -> MemoryMigrationResult
}

nonisolated protocol MemoryEventRepository: Sendable {
    func saveEvent(_ event: MemoryEvent) async throws
    func fetchEvents(limit: Int?) async throws -> [MemoryEvent]
    func fetchEvents(sourceType: MemorySourceType, sourceObjectID: UUID) async throws -> [MemoryEvent]
    func deleteEvents(occurredIn range: DateInterval) async throws -> MemoryEventDeletionResult
}

nonisolated protocol MemoryExtractionService: Sendable {
    func extract(
        request: MemoryExtractionRequestDTO
    ) async throws -> MemoryExtractionResponseDTO
}

nonisolated protocol EmbeddingService: Sendable {
    func embedding(for text: String) async throws -> [Double]
}

nonisolated protocol EmbeddingIndex: Sendable {
    func similarity(for memoryID: UUID, queryEmbedding: [Double]) async throws -> Double?
    func deleteEmbeddings(for memoryIDs: [UUID]) async throws -> MemoryEmbeddingDeletionResult
}

nonisolated protocol MemoryRetrievalService: Sendable {
    func retrieve(for query: MemoryQuery) async throws -> [MemoryRetrievalResult]
}

nonisolated protocol MemoryDerivedArtifactStore: Sendable {
    func removeArtifacts(associatedWith memoryIDs: [UUID]) async throws -> MemoryDerivedArtifactDeletionResult
    func removeAllArtifacts() async throws -> MemoryDerivedArtifactDeletionResult
}

protocol FocusSessionRepository {
    func fetchCompletedSessions() async throws -> [CompletedFocusSession]
    func saveCompletedSession(_ session: CompletedFocusSession) async throws
}

protocol RewardRepository {
    func fetchRewardState() async throws -> RewardState
    func saveRewardState(_ state: RewardState) async throws
    func recordTaskCompletion(taskId: UUID, completedAt: Date) async throws -> RewardState
}
