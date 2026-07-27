import Foundation

actor MemoryDeletionCoordinator {
    private let repository: any MemoryRepository
    private let eventRepository: (any MemoryEventRepository)?
    private let embeddingIndex: (any EmbeddingIndex)?
    private let artifactStore: any MemoryDerivedArtifactStore
    private let now: @Sendable () -> Date

    init(
        repository: any MemoryRepository,
        eventRepository: (any MemoryEventRepository)? = nil,
        embeddingIndex: (any EmbeddingIndex)? = nil,
        artifactStore: any MemoryDerivedArtifactStore = NoopMemoryDerivedArtifactStore(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.repository = repository
        self.eventRepository = eventRepository
        self.embeddingIndex = embeddingIndex
        self.artifactStore = artifactStore
        self.now = now
    }

    func deleteMemory(
        id: UUID,
        suppressReconstruction: Bool = true
    ) async throws -> MemoryDeletionCoordinatorResult {
        try Task.checkCancellation()
        let memory = try await repository.fetchMemory(id: id)
        let timestamp = now()
        let primary = try await deleteMemoryIfPresent(id: id, timestamp: timestamp)
        let affectedIDs = primary.affectedMemoryIDs
        let embedding = try await deleteEmbeddings(for: affectedIDs)
        let artifacts = try await artifactStore.removeArtifacts(associatedWith: affectedIDs)
        let legacyCount = try await repository.deleteLegacySummaries(
            containing: memory.map { [$0.assertion] } ?? []
        )
        let suppressionIDs = try await createSuppressionRules(
            for: memory.map { [$0] } ?? [],
            includeKindRule: false,
            enabled: suppressReconstruction
        )
        let derived = try await invalidateDerivedMemories(
            deletedEvidenceIDs: Set(memory?.evidence.map(\.source.sourceID) ?? []),
            excluding: Set(affectedIDs),
            timestamp: timestamp
        )

        return makeResult(
            operation: .deleteMemory,
            primary: primary,
            embedding: embedding,
            artifacts: artifacts,
            evidence: nil,
            derived: derived,
            legacyCount: legacyCount,
            suppressionIDs: suppressionIDs,
            performedAt: timestamp
        )
    }

    func clearCategory(
        _ kind: MemoryKind,
        disableFuturePersistence: Bool = true
    ) async throws -> MemoryDeletionCoordinatorResult {
        try Task.checkCancellation()
        let timestamp = now()
        let memories = try await repository.fetchProfile(category: kind, status: nil)
            .filter { $0.status != .deleted }
        let primary = try await repository.deleteMemories(kind: kind)
        let affectedIDs = primary.affectedMemoryIDs
        let embedding = try await deleteEmbeddings(for: affectedIDs)
        let artifacts = try await artifactStore.removeArtifacts(associatedWith: affectedIDs)
        let legacyCount = try await repository.deleteLegacySummaries(
            containing: memories.map(\.assertion)
        )
        let suppressionIDs = try await createSuppressionRules(
            for: memories,
            includeKindRule: true,
            enabled: disableFuturePersistence
        )
        let derived = try await invalidateDerivedMemories(
            deletedEvidenceIDs: Set(memories.flatMap { $0.evidence.map(\.source.sourceID) }),
            excluding: Set(affectedIDs),
            timestamp: timestamp
        )

        return makeResult(
            operation: .clearCategory,
            primary: primary,
            embedding: embedding,
            artifacts: artifacts,
            evidence: nil,
            derived: derived,
            legacyCount: legacyCount,
            suppressionIDs: suppressionIDs,
            performedAt: timestamp
        )
    }

    func clearCreated(in range: DateInterval) async throws -> MemoryDeletionCoordinatorResult {
        try Task.checkCancellation()
        let timestamp = now()
        let memories = try await repository.fetchProfile(category: nil, status: nil)
            .filter {
                $0.status != .deleted &&
                    (range.contains($0.createdAt) || $0.evidence.contains {
                        range.contains($0.createdAt)
                    })
            }
        let primary = try await repository.deleteMemories(createdIn: range)
        let affectedIDs = primary.affectedMemoryIDs
        let embedding = try await deleteEmbeddings(for: affectedIDs)
        let artifacts = try await artifactStore.removeArtifacts(associatedWith: affectedIDs)
        let legacyCount = try await repository.deleteLegacySummaries(
            containing: memories.map(\.assertion)
        )
        let suppressionIDs = try await createSuppressionRules(
            for: memories,
            includeKindRule: false,
            enabled: true
        )
        let derived = try await invalidateDerivedMemories(
            deletedEvidenceIDs: Set(memories.flatMap { $0.evidence.map(\.source.sourceID) }),
            excluding: Set(affectedIDs),
            timestamp: timestamp
        )

        return makeResult(
            operation: .clearCreatedRange,
            primary: primary,
            embedding: embedding,
            artifacts: artifacts,
            evidence: nil,
            derived: derived,
            legacyCount: legacyCount,
            suppressionIDs: suppressionIDs,
            performedAt: timestamp
        )
    }

    func clearEvidenceEvents(in range: DateInterval) async throws -> MemoryDeletionCoordinatorResult {
        try Task.checkCancellation()
        let timestamp = now()
        let evidence = try await eventRepository?.deleteEvents(occurredIn: range)
            ?? MemoryEventDeletionResult(deletedEventIDs: [], performedAt: timestamp)
        let derived = try await invalidateDerivedMemories(
            deletedEvidenceIDs: Set(evidence.deletedEventIDs),
            excluding: [],
            timestamp: timestamp
        )
        let affectedIDs = derived.affectedMemoryIDs
        let embedding = try await deleteEmbeddings(for: affectedIDs)
        let artifacts = try await artifactStore.removeArtifacts(associatedWith: affectedIDs)

        return makeResult(
            operation: .clearEvidenceEventsRange,
            primary: MemoryBulkDeletionResult(affectedMemoryIDs: [], performedAt: timestamp),
            embedding: embedding,
            artifacts: artifacts,
            evidence: evidence,
            derived: derived,
            legacyCount: 0,
            suppressionIDs: [],
            performedAt: timestamp
        )
    }

    func clearAll() async throws -> MemoryDeletionCoordinatorResult {
        try Task.checkCancellation()
        let timestamp = now()
        let memories = try await repository.fetchProfile(category: nil, status: nil)
            .filter { $0.status != .deleted }
        let primary = try await repository.deleteAllMemories()
        let affectedIDs = primary.affectedMemoryIDs
        let embedding = try await deleteEmbeddings(for: affectedIDs)
        let artifacts = try await artifactStore.removeAllArtifacts()
        let legacyCount = try await repository.deleteLegacySummaries(
            containing: memories.map(\.assertion)
        )
        let suppressionIDs = try await createSuppressionRules(
            for: memories,
            includeKindRule: true,
            enabled: true
        )

        return makeResult(
            operation: .clearAll,
            primary: primary,
            embedding: embedding,
            artifacts: artifacts,
            evidence: nil,
            derived: MemoryBulkDeletionResult(affectedMemoryIDs: [], performedAt: timestamp),
            legacyCount: legacyCount,
            suppressionIDs: suppressionIDs,
            performedAt: timestamp
        )
    }

    func disableFuturePersistence(for kind: MemoryKind) async throws -> MemoryDeletionCoordinatorResult {
        try Task.checkCancellation()
        let timestamp = now()
        let rule = MemorySuppressionRule(
            kind: kind,
            canonicalKey: nil,
            reason: "Future persistence disabled for this category.",
            createdAt: timestamp
        )
        try await repository.saveSuppressionRule(rule)
        let emptyPrimary = MemoryBulkDeletionResult(affectedMemoryIDs: [], performedAt: timestamp)
        return makeResult(
            operation: .disableCategory,
            primary: emptyPrimary,
            embedding: MemoryEmbeddingDeletionResult(
                requestedMemoryIDs: [],
                deletedMemoryIDs: [],
                missingMemoryIDs: []
            ),
            artifacts: MemoryDerivedArtifactDeletionResult(),
            evidence: nil,
            derived: emptyPrimary,
            legacyCount: 0,
            suppressionIDs: [rule.id],
            performedAt: timestamp
        )
    }

    private func deleteMemoryIfPresent(
        id: UUID,
        timestamp: Date
    ) async throws -> MemoryBulkDeletionResult {
        do {
            return try await repository.deleteMemory(id: id)
        } catch MemoryRepositoryError.memoryNotFound {
            return MemoryBulkDeletionResult(affectedMemoryIDs: [], performedAt: timestamp)
        }
    }

    private func deleteEmbeddings(
        for memoryIDs: [UUID]
    ) async throws -> MemoryEmbeddingDeletionResult {
        let uniqueIDs = Array(Set(memoryIDs)).sorted { $0.uuidString < $1.uuidString }
        guard let embeddingIndex else {
            return MemoryEmbeddingDeletionResult(
                requestedMemoryIDs: uniqueIDs,
                deletedMemoryIDs: [],
                missingMemoryIDs: uniqueIDs
            )
        }
        return try await embeddingIndex.deleteEmbeddings(for: uniqueIDs)
    }

    private func createSuppressionRules(
        for memories: [MemoryRecord],
        includeKindRule: Bool,
        enabled: Bool
    ) async throws -> [UUID] {
        guard enabled else { return [] }
        var created: [UUID] = []
        var seenKeys: Set<String> = []
        for memory in memories where memory.status != .deleted {
            let key = "\(memory.kind.rawValue)|\(memory.canonicalKey)"
            guard seenKeys.insert(key).inserted else { continue }
            let rule = MemorySuppressionRule(
                kind: memory.kind,
                canonicalKey: memory.canonicalKey,
                reason: "Prevent immediate reconstruction after deletion.",
                createdAt: now()
            )
            try await repository.saveSuppressionRule(rule)
            created.append(rule.id)
        }

        if includeKindRule {
            let kinds = Set(memories.map(\.kind))
            for kind in kinds.sorted(by: { $0.rawValue < $1.rawValue }) {
                let rule = MemorySuppressionRule(
                    kind: kind,
                    canonicalKey: nil,
                    reason: "Prevent future persistence for cleared category.",
                    createdAt: now()
                )
                try await repository.saveSuppressionRule(rule)
                created.append(rule.id)
            }
        }
        return created
    }

    private func invalidateDerivedMemories(
        deletedEvidenceIDs: Set<UUID>,
        excluding excludedMemoryIDs: Set<UUID>,
        timestamp: Date
    ) async throws -> MemoryBulkDeletionResult {
        guard !deletedEvidenceIDs.isEmpty else {
            return MemoryBulkDeletionResult(affectedMemoryIDs: [], performedAt: timestamp)
        }

        let candidates = try await repository.fetchProfile(category: nil, status: nil)
            .filter { memory in
                guard !excludedMemoryIDs.contains(memory.id),
                      memory.status != .deleted,
                      !memory.evidence.isEmpty else {
                    return false
                }
                let evidenceIDs = Set(memory.evidence.map(\.source.sourceID))
                return evidenceIDs.isSubset(of: deletedEvidenceIDs)
            }

        var affected: [UUID] = []
        for memory in candidates {
            let result = try await deleteMemoryIfPresent(id: memory.id, timestamp: timestamp)
            affected.append(contentsOf: result.affectedMemoryIDs)
        }
        return MemoryBulkDeletionResult(
            affectedMemoryIDs: Array(Set(affected)).sorted { $0.uuidString < $1.uuidString },
            performedAt: timestamp
        )
    }

    private func makeResult(
        operation: MemoryDeletionOperation,
        primary: MemoryBulkDeletionResult,
        embedding: MemoryEmbeddingDeletionResult,
        artifacts: MemoryDerivedArtifactDeletionResult,
        evidence: MemoryEventDeletionResult?,
        derived: MemoryBulkDeletionResult,
        legacyCount: Int,
        suppressionIDs: [UUID],
        performedAt: Date
    ) -> MemoryDeletionCoordinatorResult {
        MemoryDeletionCoordinatorResult(
            operation: operation,
            primaryDeletion: primary,
            embeddingDeletion: embedding,
            artifactDeletion: artifacts,
            evidenceDeletion: evidence,
            derivedMemoryDeletion: derived,
            legacySummaryDeletionCount: legacyCount,
            suppressionRulesCreated: suppressionIDs,
            externalRetentionNotice: MemoryDeletionSecurityReview.externalRetentionNotice,
            performedAt: performedAt
        )
    }
}
