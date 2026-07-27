import Foundation

actor LocalMemoryRepository: MemoryRepository {
    private struct StoreEnvelope: Codable {
        var schemaVersion = 1
        var records: [MemoryRecord] = []
        var suppressionRules: [MemorySuppressionRule] = []
        var migratedLegacySummaryIDs: Set<UUID> = []
    }

    private let storage: FileStorageStore
    private let memoryEventRepository: MemoryEventRepository?
    private let now: @Sendable () -> Date
    private let preferencesKey = "user_preferences"
    private let summariesKey = "conversation_summaries"
    private let memoryStoreKey = "persistent_memory_store"

    init(
        storage: FileStorageStore,
        memoryEventRepository: MemoryEventRepository? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.storage = storage
        self.memoryEventRepository = memoryEventRepository
        self.now = now
    }

    // MARK: - Legacy compatibility

    func fetchPreferences() async throws -> UserPreferences {
        try storage.load(UserPreferences.self, key: preferencesKey, default: .default)
    }

    func savePreferences(_ preferences: UserPreferences) async throws {
        try storage.save(preferences, key: preferencesKey)
    }

    func fetchRecentSummaries(limit: Int) async throws -> [ConversationSummary] {
        guard limit > 0 else { return [] }
        let summaries = try storage.load([ConversationSummary].self, key: summariesKey, default: [])
        return Array(summaries.sorted(by: Self.summaryOrdering).prefix(limit))
    }

    func saveConversationSummary(_ summary: ConversationSummary) async throws {
        var summaries = try storage.load([ConversationSummary].self, key: summariesKey, default: [])
        summaries.append(summary)
        try storage.save(summaries, key: summariesKey)
    }

    // MARK: - Records

    func saveMemory(_ memory: MemoryRecord) async throws {
        guard memory.isValid else {
            throw MemoryRepositoryError.invalidRecord
        }

        var store = try loadStore()
        guard !store.suppressionRules.contains(where: {
            $0.suppresses(memory, at: now())
        }) else {
            throw MemoryRepositoryError.suppressedMemory
        }

        if let index = store.records.firstIndex(where: { $0.id == memory.id }) {
            store.records[index] = memory
        } else {
            store.records.append(memory)
        }
        try saveStore(store)
    }

    func fetchMemory(id: UUID) async throws -> MemoryRecord? {
        try loadStore().records.first { $0.id == id }
    }

    func fetchProfile(
        category: MemoryKind? = nil,
        status: MemoryStatus? = nil
    ) async throws -> [MemoryRecord] {
        try loadStore().records
            .filter { category == nil || $0.kind == category }
            .filter { status == nil || $0.status == status }
            .sorted(by: Self.profileOrdering)
    }

    func searchCandidates(for query: MemoryQuery) async throws -> [MemoryRecord] {
        let store = try loadStore()
        let normalizedText = query.text.trimmingCharacters(in: .whitespacesAndNewlines)

        return Array(
            store.records.lazy
                .filter { query.statuses.contains($0.status) }
                .filter { query.kinds.isEmpty || query.kinds.contains($0.kind) }
                .filter { $0.confidence >= query.minimumConfidence }
                .filter { query.relatedTaskID == nil || $0.relatedTaskID == query.relatedTaskID }
                .filter { Self.isTemporallyEligible($0, at: query.validAt) }
                .filter { memory in
                    !store.suppressionRules.contains {
                        $0.suppresses(memory, at: query.validAt)
                    }
                }
                .filter { memory in
                    normalizedText.isEmpty
                        || memory.canonicalKey.localizedCaseInsensitiveContains(normalizedText)
                        || memory.assertion.localizedCaseInsensitiveContains(normalizedText)
                }
                .sorted(by: Self.candidateOrdering)
                .prefix(query.limit)
        )
    }

    // MARK: - Mutations and transitions

    func applyMutation(
        _ mutation: MemoryMutation
    ) async throws -> MemoryMutationPersistenceResult {
        switch mutation.operation {
        case .ignore:
            return result(for: mutation, affectedIDs: [])

        case .append:
            guard var proposed = mutation.proposedMemory else {
                throw MemoryRepositoryError.invalidMutation("APPEND requires proposedMemory")
            }
            proposed.evidence = Self.mergedEvidence(proposed.evidence, mutation.evidence)
            try await saveMemory(proposed)
            return result(for: mutation, affectedIDs: [proposed.id])

        case .merge:
            guard let targetID = mutation.targetMemoryID else {
                throw MemoryRepositoryError.invalidMutation("MERGE requires targetMemoryID")
            }
            var target = try requireMemory(id: targetID)
            let proposedEvidence = mutation.proposedMemory?.evidence ?? []
            target.evidence = Self.mergedEvidence(
                target.evidence,
                proposedEvidence + mutation.evidence
            )
            target.updatedAt = now()
            try await saveMemory(target)
            return result(for: mutation, affectedIDs: [target.id])

        case .replace:
            guard let targetID = mutation.targetMemoryID,
                  var replacement = mutation.proposedMemory else {
                throw MemoryRepositoryError.invalidMutation(
                    "REPLACE requires targetMemoryID and proposedMemory"
                )
            }
            replacement.evidence = Self.mergedEvidence(
                replacement.evidence,
                mutation.evidence
            )
            let edited = try await editMemory(id: targetID, replacement: replacement)
            return result(for: mutation, affectedIDs: [targetID, edited.id])

        case .expire:
            guard let targetID = mutation.targetMemoryID else {
                throw MemoryRepositoryError.invalidMutation("EXPIRE requires targetMemoryID")
            }
            var store = try loadStore()
            guard let index = store.records.firstIndex(where: { $0.id == targetID }) else {
                throw MemoryRepositoryError.memoryNotFound(targetID)
            }
            let timestamp = now()
            store.records[index].status = .expired
            store.records[index].updatedAt = timestamp
            store.records[index].validUntil = Self.closingDate(
                for: store.records[index],
                requested: timestamp
            )
            try saveStore(store)
            return result(for: mutation, affectedIDs: [targetID])

        case .delete:
            guard let targetID = mutation.targetMemoryID else {
                throw MemoryRepositoryError.invalidMutation("DELETE requires targetMemoryID")
            }
            let deletion = try await deleteMemory(id: targetID)
            return result(for: mutation, affectedIDs: deletion.affectedMemoryIDs)
        }
    }

    func confirmMemory(id: UUID) async throws -> MemoryRecord {
        var store = try loadStore()
        guard let index = store.records.firstIndex(where: { $0.id == id }) else {
            throw MemoryRepositoryError.memoryNotFound(id)
        }
        guard store.records[index].status != .deleted else {
            throw MemoryRepositoryError.invalidMutation("Deleted memory cannot be confirmed")
        }

        store.records[index].userVerified = true
        store.records[index].status = .active
        store.records[index].updatedAt = now()
        try saveStore(store)
        try await emitMemoryProfileEvent(kind: .memoryProfileConfirmed, memory: store.records[index])
        return store.records[index]
    }

    func editMemory(id: UUID, replacement: MemoryRecord) async throws -> MemoryRecord {
        guard replacement.isValid, replacement.id != id else {
            throw MemoryRepositoryError.invalidRecord
        }

        var store = try loadStore()
        guard let index = store.records.firstIndex(where: { $0.id == id }) else {
            throw MemoryRepositoryError.memoryNotFound(id)
        }
        guard !store.suppressionRules.contains(where: {
            $0.suppresses(replacement, at: now())
        }) else {
            throw MemoryRepositoryError.suppressedMemory
        }

        let timestamp = max(now(), replacement.validFrom)
        store.records[index].status = .superseded
        store.records[index].updatedAt = timestamp
        store.records[index].validUntil = Self.closingDate(
            for: store.records[index],
            requested: timestamp
        )

        var version = replacement
        version.status = .active
        version.supersededMemoryID = id
        version.updatedAt = timestamp
        version.validFrom = timestamp
        guard version.hasValidTemporalInterval else {
            throw MemoryRepositoryError.invalidRecord
        }
        store.records.removeAll { $0.id == version.id }
        store.records.append(version)
        try saveStore(store)
        try await emitMemoryProfileEvent(kind: .memoryProfileEdited, memory: version)
        return version
    }

    private func emitMemoryProfileEvent(
        kind: MemoryEventKind,
        memory: MemoryRecord
    ) async throws {
        guard let memoryEventRepository else { return }
        try await memoryEventRepository.saveEvent(
            MemoryEvent(
                kind: kind,
                sourceType: .memoryProfile,
                sourceObjectID: memory.id,
                occurredAt: memory.updatedAt,
                payload: .memoryProfile(
                    memoryID: memory.id,
                    kind: memory.kind,
                    canonicalKey: memory.canonicalKey
                ),
                sensitivity: memory.sensitivity
            )
        )
    }

    // MARK: - Deletion

    func deleteMemory(id: UUID) async throws -> MemoryBulkDeletionResult {
        var store = try loadStore()
        guard let index = store.records.firstIndex(where: { $0.id == id }) else {
            throw MemoryRepositoryError.memoryNotFound(id)
        }
        guard store.records[index].status != .deleted else {
            return deletionResult(ids: [])
        }

        let timestamp = now()
        Self.tombstone(&store.records[index], at: timestamp)
        try saveStore(store)
        return MemoryBulkDeletionResult(affectedMemoryIDs: [id], performedAt: timestamp)
    }

    func deleteMemories(kind: MemoryKind) async throws -> MemoryBulkDeletionResult {
        try deleteMemories { $0.kind == kind }
    }

    func deleteMemories(createdIn range: DateInterval) async throws -> MemoryBulkDeletionResult {
        try deleteMemories {
            range.contains($0.createdAt)
                || $0.evidence.contains { range.contains($0.createdAt) }
        }
    }

    func deleteAllMemories() async throws -> MemoryBulkDeletionResult {
        try deleteMemories { _ in true }
    }

    func deleteLegacySummaries(containing assertions: [String]) async throws -> Int {
        let normalizedNeedles = assertions
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        guard !normalizedNeedles.isEmpty else { return 0 }

        var summaries = try storage.load([ConversationSummary].self, key: summariesKey, default: [])
        let originalCount = summaries.count
        summaries.removeAll { summary in
            let normalizedSummary = summary.summary.lowercased()
            return normalizedNeedles.contains { normalizedSummary.contains($0) }
        }
        let deletedCount = originalCount - summaries.count
        if deletedCount > 0 {
            try storage.save(summaries, key: summariesKey)
        }
        return deletedCount
    }

    // MARK: - Suppression

    func saveSuppressionRule(_ rule: MemorySuppressionRule) async throws {
        guard rule.hasValidScope, rule.hasValidTemporalInterval else {
            throw MemoryRepositoryError.invalidSuppressionRule
        }
        var store = try loadStore()
        if let index = store.suppressionRules.firstIndex(where: { $0.id == rule.id }) {
            store.suppressionRules[index] = rule
        } else {
            store.suppressionRules.append(rule)
        }
        try saveStore(store)
    }

    func fetchSuppressionRules() async throws -> [MemorySuppressionRule] {
        try loadStore().suppressionRules.sorted {
            if $0.createdAt != $1.createdAt {
                return $0.createdAt > $1.createdAt
            }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    func deleteSuppressionRule(id: UUID) async throws {
        var store = try loadStore()
        guard store.suppressionRules.contains(where: { $0.id == id }) else {
            throw MemoryRepositoryError.suppressionRuleNotFound(id)
        }
        store.suppressionRules.removeAll { $0.id == id }
        try saveStore(store)
    }

    // MARK: - Migration

    func migrateLegacyConversationSummaries() async throws -> MemoryMigrationResult {
        let summaries = try storage.load(
            [ConversationSummary].self,
            key: summariesKey,
            default: []
        )
        var store = try loadStore()
        var migratedIDs: [UUID] = []
        var skippedIDs: [UUID] = []

        for summary in summaries.sorted(by: Self.summaryOrdering) {
            guard !store.migratedLegacySummaryIDs.contains(summary.id) else {
                skippedIDs.append(summary.id)
                continue
            }

            let source = MemorySourceReference(
                sourceType: .legacyConversationSummary,
                sourceID: summary.id,
                occurredAt: summary.createdAt
            )
            let evidence = MemoryEvidence(
                type: .conversationSummary,
                source: source,
                summary: summary.summary,
                createdAt: summary.createdAt
            )
            let record = MemoryRecord(
                id: Self.migrationMemoryID(for: summary.id),
                kind: .conversation,
                canonicalKey: "legacy_conversation_summary.\(summary.id.uuidString.lowercased())",
                assertion: summary.summary,
                createdAt: summary.createdAt,
                confidence: 0.25,
                importance: 0.2,
                status: .candidate,
                sensitivity: .moderate,
                evidence: [evidence]
            )

            if record.isValid && !record.assertion.trimmingCharacters(
                in: .whitespacesAndNewlines
            ).isEmpty {
                store.records.removeAll { $0.id == record.id }
                store.records.append(record)
                migratedIDs.append(record.id)
            } else {
                skippedIDs.append(summary.id)
            }
            store.migratedLegacySummaryIDs.insert(summary.id)
        }

        try saveStore(store)
        return MemoryMigrationResult(
            migratedMemoryIDs: migratedIDs,
            skippedSummaryIDs: skippedIDs
        )
    }

    // MARK: - Storage helpers

    private func loadStore() throws -> StoreEnvelope {
        try storage.load(StoreEnvelope.self, key: memoryStoreKey, default: StoreEnvelope())
    }

    private func saveStore(_ store: StoreEnvelope) throws {
        try storage.save(store, key: memoryStoreKey)
    }

    private func requireMemory(id: UUID) throws -> MemoryRecord {
        guard let memory = try loadStore().records.first(where: { $0.id == id }) else {
            throw MemoryRepositoryError.memoryNotFound(id)
        }
        return memory
    }

    private func deleteMemories(
        matching predicate: (MemoryRecord) -> Bool
    ) throws -> MemoryBulkDeletionResult {
        var store = try loadStore()
        let timestamp = now()
        var affectedIDs: [UUID] = []

        for index in store.records.indices
        where store.records[index].status != .deleted && predicate(store.records[index]) {
            affectedIDs.append(store.records[index].id)
            Self.tombstone(&store.records[index], at: timestamp)
        }

        if !affectedIDs.isEmpty {
            try saveStore(store)
        }
        return MemoryBulkDeletionResult(
            affectedMemoryIDs: affectedIDs.sorted { $0.uuidString < $1.uuidString },
            performedAt: timestamp
        )
    }

    private func deletionResult(ids: [UUID]) -> MemoryBulkDeletionResult {
        MemoryBulkDeletionResult(affectedMemoryIDs: ids, performedAt: now())
    }

    private func result(
        for mutation: MemoryMutation,
        affectedIDs: [UUID]
    ) -> MemoryMutationPersistenceResult {
        MemoryMutationPersistenceResult(
            mutationID: mutation.id,
            operation: mutation.operation,
            affectedMemoryIDs: affectedIDs
        )
    }

    private static func tombstone(_ memory: inout MemoryRecord, at timestamp: Date) {
        memory.status = .deleted
        memory.updatedAt = timestamp
        memory.validUntil = closingDate(for: memory, requested: timestamp)
        memory.embeddingMetadata = nil
    }

    private static func closingDate(
        for memory: MemoryRecord,
        requested timestamp: Date
    ) -> Date {
        max(timestamp, memory.validFrom.addingTimeInterval(0.001))
    }

    private static func isTemporallyEligible(_ memory: MemoryRecord, at date: Date) -> Bool {
        guard memory.hasValidTemporalInterval, memory.validFrom <= date else {
            return false
        }
        guard memory.validUntil.map({ date < $0 }) ?? true else {
            return false
        }
        return memory.status != .deleted
    }

    private static func mergedEvidence(
        _ existing: [MemoryEvidence],
        _ additions: [MemoryEvidence]
    ) -> [MemoryEvidence] {
        var seen = Set(existing.map(\.id))
        return existing + additions.filter { seen.insert($0.id).inserted }
    }

    private static func profileOrdering(_ lhs: MemoryRecord, _ rhs: MemoryRecord) -> Bool {
        if lhs.kind.rawValue != rhs.kind.rawValue {
            return lhs.kind.rawValue < rhs.kind.rawValue
        }
        if lhs.updatedAt != rhs.updatedAt {
            return lhs.updatedAt > rhs.updatedAt
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func candidateOrdering(_ lhs: MemoryRecord, _ rhs: MemoryRecord) -> Bool {
        if lhs.confidence != rhs.confidence {
            return lhs.confidence > rhs.confidence
        }
        if lhs.importance != rhs.importance {
            return lhs.importance > rhs.importance
        }
        if lhs.updatedAt != rhs.updatedAt {
            return lhs.updatedAt > rhs.updatedAt
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func summaryOrdering(
        _ lhs: ConversationSummary,
        _ rhs: ConversationSummary
    ) -> Bool {
        if lhs.createdAt != rhs.createdAt {
            return lhs.createdAt > rhs.createdAt
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func migrationMemoryID(for summaryID: UUID) -> UUID {
        var bytes = summaryID.uuid
        bytes.0 ^= 0xA5
        bytes.6 = (bytes.6 & 0x0F) | 0x50
        bytes.8 = (bytes.8 & 0x3F) | 0x80
        return UUID(uuid: bytes)
    }
}
