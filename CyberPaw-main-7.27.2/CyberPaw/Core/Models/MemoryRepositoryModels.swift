import Foundation

nonisolated struct MemoryBulkDeletionResult: Codable, Equatable, Sendable {
    let affectedMemoryIDs: [UUID]
    let affectedCount: Int
    let performedAt: Date

    init(affectedMemoryIDs: [UUID], performedAt: Date) {
        self.affectedMemoryIDs = affectedMemoryIDs
        self.affectedCount = affectedMemoryIDs.count
        self.performedAt = performedAt
    }
}

nonisolated struct MemoryMigrationResult: Codable, Equatable, Sendable {
    let migratedMemoryIDs: [UUID]
    let skippedSummaryIDs: [UUID]

    var migratedCount: Int {
        migratedMemoryIDs.count
    }
}

nonisolated struct MemoryMutationPersistenceResult: Codable, Equatable, Sendable {
    let mutationID: UUID
    let operation: MemoryMutationOperation
    let affectedMemoryIDs: [UUID]
}

nonisolated enum MemoryRepositoryError: Error, Equatable, Sendable {
    case memoryNotFound(UUID)
    case suppressionRuleNotFound(UUID)
    case invalidRecord
    case invalidSuppressionRule
    case invalidMutation(String)
    case suppressedMemory
}
