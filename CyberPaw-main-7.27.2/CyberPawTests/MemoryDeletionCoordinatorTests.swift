import XCTest
@testable import CyberPaw

@MainActor
final class MemoryDeletionCoordinatorTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_784_800_000)

    func testRepeatedDeletionIsIdempotentAndCreatesSuppression() async throws {
        let memory = makeMemory(assertion: "User prefers quiet focus.")
        let repository = DeletionRepositoryFake(records: [memory])
        let index = InMemoryEmbeddingIndex()
        await index.setEmbedding([1, 0, 0], for: memory.id)
        let coordinator = MemoryDeletionCoordinator(
            repository: repository,
            embeddingIndex: index,
            now: { self.now }
        )

        let first = try await coordinator.deleteMemory(id: memory.id)
        let second = try await coordinator.deleteMemory(id: memory.id)

        XCTAssertEqual(first.primaryDeletion.affectedMemoryIDs, [memory.id])
        XCTAssertEqual(first.embeddingDeletion.deletedMemoryIDs, [memory.id])
        XCTAssertEqual(first.suppressionRulesCreated.count, 1)
        XCTAssertEqual(second.primaryDeletion.affectedCount, 0)
        XCTAssertEqual(second.totalAffectedMemoryCount, 0)

        let retrieved = try await repository.searchCandidates(
            for: MemoryQuery(text: "quiet focus", validAt: now)
        )
        XCTAssertTrue(retrieved.isEmpty)
        let rules = try await repository.fetchSuppressionRules()
        XCTAssertTrue(rules.contains {
            $0.canonicalKey == memory.canonicalKey
        })
    }

    func testPartiallyMissingEmbeddingEntriesAreAuditedWithoutFailingDeletion() async throws {
        let withEmbedding = makeMemory(assertion: "User likes morning planning.")
        let missingEmbedding = makeMemory(assertion: "User likes evening review.")
        let repository = DeletionRepositoryFake(records: [withEmbedding, missingEmbedding])
        let index = InMemoryEmbeddingIndex()
        await index.setEmbedding([1, 0, 0], for: withEmbedding.id)
        let coordinator = MemoryDeletionCoordinator(
            repository: repository,
            embeddingIndex: index,
            now: { self.now }
        )

        let result = try await coordinator.clearCategory(.preference)

        XCTAssertEqual(Set(result.primaryDeletion.affectedMemoryIDs), Set([withEmbedding.id, missingEmbedding.id]))
        XCTAssertEqual(result.embeddingDeletion.deletedMemoryIDs, [withEmbedding.id])
        XCTAssertEqual(result.embeddingDeletion.missingMemoryIDs, [missingEmbedding.id])
        XCTAssertTrue(result.wasPartial)
    }

    func testEvidenceRangeDeletionInvalidatesMemoriesWhoseOnlyEvidenceWasDeleted() async throws {
        let deletedEventID = UUID()
        let retainedEventID = UUID()
        let derivedOnlyDeleted = makeMemory(
            assertion: "User prefers short sessions.",
            evidenceSourceIDs: [deletedEventID]
        )
        let stillSupported = makeMemory(
            assertion: "User prefers ambient music.",
            evidenceSourceIDs: [deletedEventID, retainedEventID]
        )
        let oldEvent = makeEvent(id: deletedEventID, occurredAt: now.addingTimeInterval(-60))
        let retainedEvent = makeEvent(id: retainedEventID, occurredAt: now.addingTimeInterval(3_600))
        let repository = DeletionRepositoryFake(records: [derivedOnlyDeleted, stillSupported])
        let events = DeletionEventRepositoryFake(events: [oldEvent, retainedEvent])
        let coordinator = MemoryDeletionCoordinator(
            repository: repository,
            eventRepository: events,
            now: { self.now }
        )

        let result = try await coordinator.clearEvidenceEvents(
            in: DateInterval(
                start: now.addingTimeInterval(-120),
                end: now
            )
        )

        XCTAssertEqual(result.evidenceDeletion?.deletedEventIDs, [deletedEventID])
        XCTAssertEqual(result.derivedMemoryDeletion.affectedMemoryIDs, [derivedOnlyDeleted.id])
        let derivedStatus = try await repository.fetchMemory(id: derivedOnlyDeleted.id)?.status
        let supportedStatus = try await repository.fetchMemory(id: stillSupported.id)?.status
        XCTAssertEqual(derivedStatus, .deleted)
        XCTAssertEqual(supportedStatus, .active)
    }

    func testClearAllRemovesLegacySummariesAndArtifacts() async throws {
        let memory = makeMemory(assertion: "User wants to finish CS441 report.")
        let repository = DeletionRepositoryFake(
            records: [memory],
            summaries: [
                ConversationSummary(summary: "User wants to finish CS441 report."),
                ConversationSummary(summary: "Unrelated summary.")
            ]
        )
        let artifacts = DeletionArtifactStoreFake()
        let coordinator = MemoryDeletionCoordinator(
            repository: repository,
            artifactStore: artifacts,
            now: { self.now }
        )

        let result = try await coordinator.clearAll()

        XCTAssertEqual(result.primaryDeletion.affectedMemoryIDs, [memory.id])
        XCTAssertEqual(result.legacySummaryDeletionCount, 1)
        let removeAllCallCount = await artifacts.removeAllCallCountValue()
        let summaries = try await repository.fetchRecentSummaries(limit: 10).map(\.summary)
        XCTAssertEqual(removeAllCallCount, 1)
        XCTAssertEqual(summaries, ["Unrelated summary."])
        XCTAssertTrue(result.externalRetentionNotice.contains("third-party model-provider logs"))
    }

    func testLocalRepositoryDeletionPersistsAcrossRestart() async throws {
        let storage = FileStorageStore(
            directoryURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("CyberPawDeletionRestart-\(UUID().uuidString)")
        )
        let memory = makeMemory(assertion: "User likes persistence tests.")
        let firstRepository = LocalMemoryRepository(storage: storage, now: { self.now })
        try await firstRepository.saveMemory(memory)
        let coordinator = MemoryDeletionCoordinator(
            repository: firstRepository,
            now: { self.now }
        )

        _ = try await coordinator.deleteMemory(id: memory.id)

        let secondRepository = LocalMemoryRepository(storage: storage, now: { self.now })
        let reloaded = try await secondRepository.fetchMemory(id: memory.id)
        XCTAssertEqual(reloaded?.status, .deleted)
        let retrieval = try await secondRepository.searchCandidates(
            for: MemoryQuery(text: "persistence", validAt: now)
        )
        XCTAssertTrue(retrieval.isEmpty)
    }

    private func makeMemory(
        assertion: String,
        evidenceSourceIDs: [UUID] = [UUID()]
    ) -> MemoryRecord {
        MemoryRecord(
            kind: .preference,
            canonicalKey: assertion.lowercased().replacingOccurrences(of: " ", with: "_"),
            assertion: assertion,
            createdAt: now,
            confidence: 0.9,
            importance: 0.7,
            status: .active,
            evidence: evidenceSourceIDs.map { id in
                MemoryEvidence(
                    type: .explicitStatement,
                    source: MemorySourceReference(
                        sourceType: .conversationMessage,
                        sourceID: id,
                        occurredAt: now
                    ),
                    summary: assertion,
                    createdAt: now
                )
            }
        )
    }

    private func makeEvent(id: UUID, occurredAt: Date) -> MemoryEvent {
        MemoryEvent(
            id: id,
            kind: .conversationMessage,
            sourceType: .conversationMessage,
            sourceObjectID: UUID(),
            occurredAt: occurredAt,
            payload: .conversationMessage(
                role: "user",
                textSnippet: "memory evidence",
                characterCount: 15
            ),
            sensitivity: .low
        )
    }
}

private actor DeletionArtifactStoreFake: MemoryDerivedArtifactStore {
    private(set) var removedMemoryIDs: [UUID] = []
    private(set) var removeAllCallCount = 0

    func removeAllCallCountValue() -> Int {
        removeAllCallCount
    }

    func removeArtifacts(
        associatedWith memoryIDs: [UUID]
    ) async throws -> MemoryDerivedArtifactDeletionResult {
        removedMemoryIDs.append(contentsOf: memoryIDs)
        return MemoryDerivedArtifactDeletionResult(
            removedRetrievalCacheIDs: memoryIDs,
            removedPromptFragmentIDs: memoryIDs
        )
    }

    func removeAllArtifacts() async throws -> MemoryDerivedArtifactDeletionResult {
        removeAllCallCount += 1
        return MemoryDerivedArtifactDeletionResult(
            removedRetrievalCacheIDs: [],
            removedPromptFragmentIDs: []
        )
    }
}

private actor DeletionEventRepositoryFake: MemoryEventRepository {
    private var events: [MemoryEvent]

    init(events: [MemoryEvent]) {
        self.events = events
    }

    func saveEvent(_ event: MemoryEvent) async throws {
        events.append(event)
    }

    func fetchEvents(limit: Int?) async throws -> [MemoryEvent] {
        guard let limit else { return events }
        return Array(events.prefix(limit))
    }

    func fetchEvents(sourceType: MemorySourceType, sourceObjectID: UUID) async throws -> [MemoryEvent] {
        events.filter { $0.sourceType == sourceType && $0.sourceObjectID == sourceObjectID }
    }

    func deleteEvents(occurredIn range: DateInterval) async throws -> MemoryEventDeletionResult {
        let deleted = events.filter { range.contains($0.occurredAt) }.map(\.id)
        let deletedSet = Set(deleted)
        events.removeAll { deletedSet.contains($0.id) }
        return MemoryEventDeletionResult(
            deletedEventIDs: deleted.sorted { $0.uuidString < $1.uuidString },
            performedAt: Date()
        )
    }
}

private actor DeletionRepositoryFake: MemoryRepository {
    private var records: [MemoryRecord]
    private var rules: [MemorySuppressionRule]
    private var summaries: [ConversationSummary]

    init(
        records: [MemoryRecord],
        rules: [MemorySuppressionRule] = [],
        summaries: [ConversationSummary] = []
    ) {
        self.records = records
        self.rules = rules
        self.summaries = summaries
    }

    func fetchPreferences() async throws -> UserPreferences { .default }
    func savePreferences(_ preferences: UserPreferences) async throws {}

    func fetchRecentSummaries(limit: Int) async throws -> [ConversationSummary] {
        Array(summaries.prefix(limit))
    }

    func saveConversationSummary(_ summary: ConversationSummary) async throws {
        summaries.append(summary)
    }

    func saveMemory(_ memory: MemoryRecord) async throws {
        records.removeAll { $0.id == memory.id }
        records.append(memory)
    }

    func fetchMemory(id: UUID) async throws -> MemoryRecord? {
        records.first { $0.id == id }
    }

    func fetchProfile(category: MemoryKind?, status: MemoryStatus?) async throws -> [MemoryRecord] {
        records
            .filter { category == nil || $0.kind == category }
            .filter { status == nil || $0.status == status }
    }

    func searchCandidates(for query: MemoryQuery) async throws -> [MemoryRecord] {
        records.filter { memory in
            memory.status == .active &&
                memory.isActive(at: query.validAt) &&
                !rules.contains { rule in rule.suppresses(memory, at: query.validAt) } &&
                (memory.assertion.localizedCaseInsensitiveContains(query.text) ||
                    memory.canonicalKey.localizedCaseInsensitiveContains(query.text))
        }
    }

    func applyMutation(_ mutation: MemoryMutation) async throws -> MemoryMutationPersistenceResult {
        MemoryMutationPersistenceResult(
            mutationID: mutation.id,
            operation: mutation.operation,
            affectedMemoryIDs: []
        )
    }

    func confirmMemory(id: UUID) async throws -> MemoryRecord {
        guard var memory = records.first(where: { $0.id == id }) else {
            throw MemoryRepositoryError.memoryNotFound(id)
        }
        memory.status = .active
        memory.userVerified = true
        records.removeAll { $0.id == id }
        records.append(memory)
        return memory
    }

    func editMemory(id: UUID, replacement: MemoryRecord) async throws -> MemoryRecord {
        records.removeAll { $0.id == id || $0.id == replacement.id }
        records.append(replacement)
        return replacement
    }

    func deleteMemory(id: UUID) async throws -> MemoryBulkDeletionResult {
        let affected = tombstone { $0.id == id }
        return MemoryBulkDeletionResult(affectedMemoryIDs: affected, performedAt: Date())
    }

    func deleteMemories(kind: MemoryKind) async throws -> MemoryBulkDeletionResult {
        let affected = tombstone { $0.kind == kind }
        return MemoryBulkDeletionResult(affectedMemoryIDs: affected, performedAt: Date())
    }

    func deleteMemories(createdIn range: DateInterval) async throws -> MemoryBulkDeletionResult {
        let affected = tombstone {
            range.contains($0.createdAt) || $0.evidence.contains { range.contains($0.createdAt) }
        }
        return MemoryBulkDeletionResult(affectedMemoryIDs: affected, performedAt: Date())
    }

    func deleteAllMemories() async throws -> MemoryBulkDeletionResult {
        let affected = tombstone { _ in true }
        return MemoryBulkDeletionResult(affectedMemoryIDs: affected, performedAt: Date())
    }

    func deleteLegacySummaries(containing assertions: [String]) async throws -> Int {
        let normalized = assertions.map { $0.lowercased() }.filter { !$0.isEmpty }
        let before = summaries.count
        summaries.removeAll { summary in
            normalized.contains { summary.summary.lowercased().contains($0) }
        }
        return before - summaries.count
    }

    func saveSuppressionRule(_ rule: MemorySuppressionRule) async throws {
        rules.append(rule)
    }

    func fetchSuppressionRules() async throws -> [MemorySuppressionRule] {
        rules
    }

    func deleteSuppressionRule(id: UUID) async throws {
        rules.removeAll { $0.id == id }
    }

    func migrateLegacyConversationSummaries() async throws -> MemoryMigrationResult {
        MemoryMigrationResult(migratedMemoryIDs: [], skippedSummaryIDs: [])
    }

    private func tombstone(
        where predicate: (MemoryRecord) -> Bool
    ) -> [UUID] {
        var affected: [UUID] = []
        for index in records.indices where records[index].status != .deleted && predicate(records[index]) {
            affected.append(records[index].id)
            records[index].status = .deleted
            records[index].validUntil = Date()
        }
        return affected.sorted { $0.uuidString < $1.uuidString }
    }
}
