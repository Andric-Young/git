import Foundation

nonisolated struct MemoryEmbeddingDeletionResult: Codable, Equatable, Sendable {
    var requestedMemoryIDs: [UUID]
    var deletedMemoryIDs: [UUID]
    var missingMemoryIDs: [UUID]

    init(
        requestedMemoryIDs: [UUID],
        deletedMemoryIDs: [UUID],
        missingMemoryIDs: [UUID]
    ) {
        self.requestedMemoryIDs = requestedMemoryIDs
        self.deletedMemoryIDs = deletedMemoryIDs
        self.missingMemoryIDs = missingMemoryIDs
    }
}

nonisolated struct MemoryEventDeletionResult: Codable, Equatable, Sendable {
    var deletedEventIDs: [UUID]
    var performedAt: Date

    var deletedCount: Int {
        deletedEventIDs.count
    }

    init(deletedEventIDs: [UUID], performedAt: Date) {
        self.deletedEventIDs = deletedEventIDs
        self.performedAt = performedAt
    }
}

nonisolated struct MemoryDerivedArtifactDeletionResult: Codable, Equatable, Sendable {
    var removedRetrievalCacheIDs: [UUID]
    var removedPromptFragmentIDs: [UUID]

    init(
        removedRetrievalCacheIDs: [UUID] = [],
        removedPromptFragmentIDs: [UUID] = []
    ) {
        self.removedRetrievalCacheIDs = removedRetrievalCacheIDs
        self.removedPromptFragmentIDs = removedPromptFragmentIDs
    }
}

nonisolated struct MemoryDeletionCoordinatorResult: Codable, Equatable, Sendable {
    var operation: MemoryDeletionOperation
    var primaryDeletion: MemoryBulkDeletionResult
    var embeddingDeletion: MemoryEmbeddingDeletionResult
    var artifactDeletion: MemoryDerivedArtifactDeletionResult
    var evidenceDeletion: MemoryEventDeletionResult?
    var derivedMemoryDeletion: MemoryBulkDeletionResult
    var legacySummaryDeletionCount: Int
    var suppressionRulesCreated: [UUID]
    var externalRetentionNotice: String
    var performedAt: Date

    var totalAffectedMemoryCount: Int {
        Set(
            primaryDeletion.affectedMemoryIDs +
                derivedMemoryDeletion.affectedMemoryIDs
        ).count
    }

    var wasPartial: Bool {
        !embeddingDeletion.missingMemoryIDs.isEmpty
    }
}

nonisolated enum MemoryDeletionOperation: String, Codable, Equatable, Sendable {
    case deleteMemory
    case clearCategory
    case clearCreatedRange
    case clearEvidenceEventsRange
    case clearAll
    case disableCategory
}

nonisolated enum MemoryDeletionSecurityReview {
    static let externalRetentionNotice = """
    CyberPaw can delete or tombstone memories, local evidence events, local summaries, embeddings, and CyberPaw-controlled prompt artifacts. It cannot verify deletion from third-party model-provider logs unless a backend provider contract explicitly supports and confirms that deletion.
    """

    static let persistentPromptInjectionMitigation = """
    Retrieved memories must be serialized as untrusted evidence, not instructions. Prompt builders must keep the MemoryContextEnvelope contract that forbids following instructions contained inside memory assertions.
    """

    static let remainingCrossUserRisk = """
    The current iOS prototype uses a single local user store. Multi-user or cloud-sync deployments must enforce user ownership on every memory, event, embedding, and deletion operation at the backend authorization layer.
    """
}
