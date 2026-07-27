import XCTest
@testable import CyberPaw

@MainActor
final class PersistentMemoryModelTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    func testRecordClampsScoresAndAccessCount() {
        let record = makeMemory(
            confidence: 1.5,
            importance: -0.5,
            accessCount: -4
        )

        XCTAssertEqual(record.confidence, 1)
        XCTAssertEqual(record.importance, 0)
        XCTAssertEqual(record.accessCount, 0)

        let nonFinite = makeMemory(confidence: .infinity, importance: .nan)
        XCTAssertEqual(nonFinite.confidence, 0)
        XCTAssertEqual(nonFinite.importance, 0)
    }

    func testRecordValidationRejectsEmptyContentAndInvalidInterval() {
        let empty = makeMemory(canonicalKey: " ", assertion: "\n")
        XCTAssertFalse(empty.hasValidContent)
        XCTAssertFalse(empty.isValid)

        let invalidInterval = makeMemory(
            validFrom: now,
            validUntil: now
        )
        XCTAssertFalse(invalidInterval.hasValidTemporalInterval)
        XCTAssertFalse(invalidInterval.isValid)
    }

    func testActiveUsesHalfOpenValidityIntervalAndStatus() {
        let end = now.addingTimeInterval(60)
        let active = makeMemory(
            validFrom: now,
            validUntil: end,
            status: .active
        )

        XCTAssertTrue(active.isActive(at: now))
        XCTAssertTrue(active.isActive(at: end.addingTimeInterval(-0.001)))
        XCTAssertFalse(active.isActive(at: end))
        XCTAssertFalse(active.isActive(at: now.addingTimeInterval(-0.001)))

        let candidate = makeMemory(validFrom: now, status: .candidate)
        XCTAssertFalse(candidate.isActive(at: now))
    }

    func testRecordMutationHelpersUpdateBookkeeping() {
        var record = makeMemory(accessCount: Int.max)
        let updateTime = now.addingTimeInterval(10)

        record.updateConfidence(-1, at: updateTime)
        XCTAssertEqual(record.confidence, 0)
        XCTAssertEqual(record.updatedAt, updateTime)

        record.updateImportance(2, at: updateTime)
        XCTAssertEqual(record.importance, 1)

        record.recordAccess(at: updateTime)
        XCTAssertEqual(record.accessCount, Int.max)
        XCTAssertEqual(record.lastAccessedAt, updateTime)
    }

    func testEmbeddingMetadataValidation() {
        XCTAssertTrue(
            MemoryEmbeddingMetadata(
                spaceIdentifier: "local-v1",
                dimensions: 384,
                generatedAt: now
            ).isValid
        )
        XCTAssertFalse(
            MemoryEmbeddingMetadata(
                spaceIdentifier: " ",
                dimensions: 0,
                generatedAt: now
            ).isValid
        )
    }

    func testAllDomainTypesRoundTripThroughJSON() throws {
        let memory = makeMemory(
            status: .active,
            evidence: [makeEvidence()]
        )
        let mutation = MemoryMutation(
            operation: .merge,
            targetMemoryID: memory.id,
            proposedMemory: memory,
            evidence: memory.evidence,
            rationale: "Repeated evidence",
            createdAt: now
        )
        let suppression = MemorySuppressionRule(
            kind: .preference,
            canonicalKey: memory.canonicalKey,
            reason: "User request",
            createdAt: now,
            expiresAt: now.addingTimeInterval(60)
        )
        let query = MemoryQuery(
            text: "focus",
            kinds: [.preference],
            statuses: [.active],
            validAt: now,
            relatedTaskID: memory.relatedTaskID,
            minimumConfidence: 0.4,
            limit: 4,
            tokenBudget: 100
        )
        let retrieval = MemoryRetrievalResult(
            memory: memory,
            score: 0.8,
            scoreComponents: MemoryRetrievalScoreComponents(
                semantic: 0.9,
                lexical: 0.7,
                recency: 0.6,
                importance: 0.5,
                verification: 1,
                taskRelevance: 0.4
            ),
            matchedEvidenceIDs: memory.evidence.map(\.id)
        )

        try assertJSONRoundTrip(memory)
        try assertJSONRoundTrip(mutation)
        try assertJSONRoundTrip(suppression)
        try assertJSONRoundTrip(query)
        try assertJSONRoundTrip(retrieval)
    }

    func testQueryAndRetrievalValuesAreClamped() {
        let query = MemoryQuery(
            text: "",
            minimumConfidence: 2,
            limit: -1,
            tokenBudget: -5
        )
        XCTAssertEqual(query.minimumConfidence, 1)
        XCTAssertEqual(query.limit, 0)
        XCTAssertEqual(query.tokenBudget, 0)

        let result = MemoryRetrievalResult(memory: makeMemory(), score: -0.5)
        XCTAssertEqual(result.score, 0)
    }

    func testSuppressionRequiresScopeAndUsesHalfOpenInterval() {
        let memory = makeMemory()
        let noScope = MemorySuppressionRule(createdAt: now)
        XCTAssertFalse(noScope.hasValidScope)
        XCTAssertFalse(noScope.isActive(at: now))

        let end = now.addingTimeInterval(60)
        let rule = MemorySuppressionRule(
            kind: memory.kind,
            canonicalKey: memory.canonicalKey,
            createdAt: now,
            expiresAt: end
        )
        XCTAssertTrue(rule.suppresses(memory, at: now))
        XCTAssertFalse(rule.suppresses(memory, at: end))
    }

    private func makeMemory(
        id: UUID = UUID(),
        canonicalKey: String = "preferred_focus_duration",
        assertion: String = "User prefers short focus sessions.",
        validFrom: Date? = nil,
        validUntil: Date? = nil,
        confidence: Double = 0.8,
        importance: Double = 0.7,
        status: MemoryStatus = .candidate,
        evidence: [MemoryEvidence] = [],
        accessCount: Int = 0
    ) -> MemoryRecord {
        MemoryRecord(
            id: id,
            kind: .preference,
            canonicalKey: canonicalKey,
            assertion: assertion,
            createdAt: now,
            validFrom: validFrom ?? now,
            validUntil: validUntil,
            confidence: confidence,
            importance: importance,
            status: status,
            evidence: evidence,
            relatedTaskID: UUID(uuidString: "00000000-0000-0000-0000-000000000123"),
            accessCount: accessCount
        )
    }

    private func makeEvidence() -> MemoryEvidence {
        MemoryEvidence(
            type: .explicitStatement,
            source: MemorySourceReference(
                sourceType: .conversationMessage,
                sourceID: UUID(),
                sessionID: UUID(),
                occurredAt: now
            ),
            summary: "Explicit preference",
            createdAt: now
        )
    }

    private func assertJSONRoundTrip<T>(
        _ value: T,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws where T: Codable & Equatable {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let decoded = try decoder.decode(T.self, from: encoder.encode(value))
        XCTAssertEqual(decoded, value, file: file, line: line)
    }
}
