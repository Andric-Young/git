import XCTest
@testable import CyberPaw

@MainActor
final class MemoryRetrievalServiceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_783_600_000)

    func testRetrievalExcludesExpiredFutureInactiveAndHighSensitivityByDefault() async throws {
        let (repository, service, _) = makeSystem()
        let active = makeMemory(
            canonicalKey: "focus_music",
            assertion: "User likes ambient focus music.",
            status: .active,
            sensitivity: .low
        )
        let expired = makeMemory(
            canonicalKey: "old_focus_music",
            assertion: "User used to like loud music.",
            validUntil: now.addingTimeInterval(-10),
            status: .active
        )
        let future = makeMemory(
            canonicalKey: "future_preference",
            assertion: "Future memory.",
            createdAt: now.addingTimeInterval(10),
            status: .active
        )
        let highSensitivity = makeMemory(
            canonicalKey: "salary_context",
            assertion: "User mentioned salary context.",
            status: .active,
            sensitivity: .high
        )
        try await repository.saveMemory(active)
        try await repository.saveMemory(expired)
        try await repository.saveMemory(future)
        try await repository.saveMemory(highSensitivity)

        let results = try await service.retrieve(
            for: MemoryQuery(text: "focus music salary", validAt: now, limit: 10)
        )

        XCTAssertEqual(results.map(\.memory.id), [active.id])
    }

    func testSuppressionRulesExcludeMatchingMemories() async throws {
        let (repository, service, _) = makeSystem()
        let memory = makeMemory(
            canonicalKey: "preferred_focus_duration",
            assertion: "User prefers short focus sessions.",
            status: .active
        )
        try await repository.saveMemory(memory)
        try await repository.saveSuppressionRule(
            MemorySuppressionRule(
                kind: .preference,
                canonicalKey: memory.canonicalKey,
                createdAt: now.addingTimeInterval(-1)
            )
        )

        let results = try await service.retrieve(
            for: MemoryQuery(text: "short focus sessions", validAt: now, limit: 10)
        )

        XCTAssertTrue(results.isEmpty)
    }

    func testVerifiedMemoryPriorityWinsWhenOtherSignalsAreComparable() async throws {
        let (repository, service, _) = makeSystem(
            configuration: MemoryRetrievalConfiguration(
                weights: MemoryRetrievalWeights(
                    semantic: 0,
                    lexical: 0.4,
                    recency: 0,
                    importance: 0,
                    verification: 0.6,
                    taskRelevance: 0
                ),
                sensitivityPolicy: .standard,
                recencyHalfLifeDays: 30,
                duplicatePenalty: 0.25,
                duplicateSimilarityThreshold: 0.99,
                estimatedCharsPerToken: 4
            )
        )
        let verified = makeMemory(
            canonicalKey: "preferred_planning_style",
            assertion: "User prefers concise planning.",
            status: .active,
            userVerified: true
        )
        let candidate = makeMemory(
            canonicalKey: "planning_style_observation",
            assertion: "User prefers concise planning.",
            status: .active,
            userVerified: false
        )
        try await repository.saveMemory(candidate)
        try await repository.saveMemory(verified)

        let results = try await service.retrieve(
            for: MemoryQuery(text: "concise planning", validAt: now, limit: 2)
        )

        XCTAssertEqual(results.first?.memory.id, verified.id)
        XCTAssertEqual(results.first?.scoreComponents.verification, 1)
    }

    func testTaskAwareRankingBoostsRelatedTaskMemory() async throws {
        let taskID = UUID(uuidString: "00000000-0000-0000-0000-000000000601")!
        let (repository, service, _) = makeSystem(
            configuration: MemoryRetrievalConfiguration(
                weights: MemoryRetrievalWeights(
                    semantic: 0,
                    lexical: 0.1,
                    recency: 0,
                    importance: 0,
                    verification: 0,
                    taskRelevance: 0.9
                ),
                sensitivityPolicy: .standard,
                recencyHalfLifeDays: 30,
                duplicatePenalty: 0.25,
                duplicateSimilarityThreshold: 0.99,
                estimatedCharsPerToken: 4
            )
        )
        let related = makeMemory(
            canonicalKey: "task_specific_focus",
            assertion: "User wants a calm setup for this task.",
            status: .active,
            relatedTaskID: taskID
        )
        let general = makeMemory(
            canonicalKey: "general_focus",
            assertion: "User wants a calm setup.",
            status: .active
        )
        try await repository.saveMemory(general)
        try await repository.saveMemory(related)

        let results = try await service.retrieve(
            for: MemoryQuery(
                text: "calm setup",
                validAt: now,
                relatedTaskID: taskID,
                limit: 2
            )
        )

        XCTAssertEqual(results.first?.memory.id, related.id)
        XCTAssertEqual(results.first?.scoreComponents.taskRelevance, 1)
    }

    func testDuplicateReductionKeepsDiverseResults() async throws {
        let (repository, service, _) = makeSystem()
        let first = makeMemory(
            canonicalKey: "focus_music_ambient",
            assertion: "User likes ambient music during focus.",
            importance: 0.9,
            status: .active
        )
        let duplicate = makeMemory(
            canonicalKey: "focus_music_background",
            assertion: "User likes ambient music during focus.",
            importance: 0.8,
            status: .active
        )
        let diverse = makeMemory(
            canonicalKey: "planning_style",
            assertion: "User likes short morning planning.",
            importance: 0.7,
            status: .active
        )
        try await repository.saveMemory(first)
        try await repository.saveMemory(duplicate)
        try await repository.saveMemory(diverse)

        let results = try await service.retrieve(
            for: MemoryQuery(text: "user likes", validAt: now, limit: 3, tokenBudget: 200)
        )

        XCTAssertTrue(results.contains { $0.memory.id == first.id })
        XCTAssertTrue(results.contains { $0.memory.id == diverse.id })
        XCTAssertFalse(results.contains { $0.memory.id == duplicate.id })
    }

    func testEmptyResultsAndZeroBudgetReturnEmpty() async throws {
        let (_, service, _) = makeSystem()

        let noMemories = try await service.retrieve(
            for: MemoryQuery(text: "anything", validAt: now, limit: 10)
        )
        let zeroBudget = try await service.retrieve(
            for: MemoryQuery(text: "anything", validAt: now, limit: 10, tokenBudget: 0)
        )

        XCTAssertTrue(noMemories.isEmpty)
        XCTAssertTrue(zeroBudget.isEmpty)
    }

    func testTokenBudgetTruncatesResultsDeterministically() async throws {
        let (repository, service, _) = makeSystem(
            configuration: MemoryRetrievalConfiguration(
                weights: MemoryRetrievalWeights(
                    semantic: 0,
                    lexical: 0.2,
                    recency: 0,
                    importance: 0.8,
                    verification: 0,
                    taskRelevance: 0
                ),
                sensitivityPolicy: .standard,
                recencyHalfLifeDays: 30,
                duplicatePenalty: 0.25,
                duplicateSimilarityThreshold: 0.99,
                estimatedCharsPerToken: 4
            )
        )
        let short = makeMemory(
            canonicalKey: "short_focus",
            assertion: "Short focus works.",
            importance: 1,
            status: .active
        )
        let long = makeMemory(
            canonicalKey: "long_focus_context",
            assertion: String(repeating: "Detailed focus context. ", count: 20),
            importance: 0.9,
            status: .active
        )
        try await repository.saveMemory(short)
        try await repository.saveMemory(long)

        let budget = 8
        let results = try await service.retrieve(
            for: MemoryQuery(text: "focus", validAt: now, limit: 5, tokenBudget: budget)
        )

        XCTAssertEqual(results.map(\.memory.id), [short.id])
    }

    func testSemanticRankingUsesEmbeddingIndexWhenAvailable() async throws {
        let (repository, service, index) = makeSystem(
            configuration: MemoryRetrievalConfiguration(
                weights: MemoryRetrievalWeights(
                    semantic: 1,
                    lexical: 0,
                    recency: 0,
                    importance: 0,
                    verification: 0,
                    taskRelevance: 0
                ),
                sensitivityPolicy: .standard,
                recencyHalfLifeDays: 30,
                duplicatePenalty: 0.25,
                duplicateSimilarityThreshold: 0.99,
                estimatedCharsPerToken: 4
            )
        )
        let best = makeMemory(
            canonicalKey: "semantic_best",
            assertion: "Unrelated text.",
            status: .active,
            embeddingMetadata: MemoryEmbeddingMetadata(
                spaceIdentifier: "test",
                dimensions: 2
            )
        )
        let lower = makeMemory(
            canonicalKey: "semantic_lower",
            assertion: "Unrelated text.",
            status: .active,
            embeddingMetadata: MemoryEmbeddingMetadata(
                spaceIdentifier: "test",
                dimensions: 2
            )
        )
        try await repository.saveMemory(lower)
        try await repository.saveMemory(best)
        await index.setEmbedding([1, 0], for: best.id)
        await index.setEmbedding([0, 1], for: lower.id)

        let results = try await service.retrieve(
            for: MemoryQuery(text: "alpha", validAt: now, limit: 2)
        )

        XCTAssertEqual(results.first?.memory.id, best.id)
        XCTAssertGreaterThan(results[0].scoreComponents.semantic, results[1].scoreComponents.semantic)
    }

    private func makeSystem(
        configuration: MemoryRetrievalConfiguration = .researchInitial
    ) -> (LocalMemoryRepository, HybridMemoryRetrievalService, InMemoryEmbeddingIndex) {
        let baseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("CyberPawRetrievalTests-\(UUID().uuidString)")
        addTeardownBlock {
            try? FileManager.default.removeItem(at: baseURL)
        }
        let repository = LocalMemoryRepository(
            storage: FileStorageStore(directoryURL: baseURL),
            now: { self.now }
        )
        let index = InMemoryEmbeddingIndex()
        let service = HybridMemoryRetrievalService(
            repository: repository,
            embeddingService: TestEmbeddingService(),
            embeddingIndex: index,
            configuration: configuration
        )
        return (repository, service, index)
    }

    private func makeMemory(
        id: UUID = UUID(),
        kind: MemoryKind = .preference,
        canonicalKey: String,
        assertion: String,
        createdAt: Date? = nil,
        validUntil: Date? = nil,
        confidence: Double = 0.8,
        importance: Double = 0.7,
        status: MemoryStatus,
        sensitivity: MemorySensitivity = .low,
        relatedTaskID: UUID? = nil,
        userVerified: Bool = false,
        embeddingMetadata: MemoryEmbeddingMetadata? = nil
    ) -> MemoryRecord {
        let timestamp = createdAt ?? now.addingTimeInterval(-60)
        return MemoryRecord(
            id: id,
            kind: kind,
            canonicalKey: canonicalKey,
            assertion: assertion,
            createdAt: timestamp,
            updatedAt: timestamp,
            validFrom: timestamp,
            validUntil: validUntil,
            confidence: confidence,
            importance: importance,
            status: status,
            sensitivity: sensitivity,
            evidence: [
                MemoryEvidence(
                    type: .explicitStatement,
                    source: MemorySourceReference(
                        sourceType: .conversationMessage,
                        sourceID: UUID(),
                        occurredAt: timestamp
                    ),
                    summary: assertion,
                    createdAt: timestamp
                )
            ],
            relatedTaskID: relatedTaskID,
            userVerified: userVerified,
            embeddingMetadata: embeddingMetadata
        )
    }
}

private nonisolated struct TestEmbeddingService: EmbeddingService {
    func embedding(for text: String) async throws -> [Double] {
        if text.localizedCaseInsensitiveContains("alpha") {
            return [1, 0]
        }
        return try await DeterministicEmbeddingService(dimensions: 2).embedding(for: text)
    }
}
