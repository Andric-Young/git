import XCTest
@testable import CyberPaw

@MainActor
final class MemoryMutationManagerTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    func testIgnoreReturnsIgnoredWithoutWriting() async throws {
        let (repository, manager) = makeSystem()
        let mutation = MemoryMutation(
            operation: .ignore,
            rationale: "Not durable"
        )

        let outcome = await manager.apply(mutation)
        XCTAssertEqual(outcome, .ignored(reason: "Not durable"))
        let profile = try await repository.fetchProfile(category: nil, status: nil)
        XCTAssertTrue(profile.isEmpty)
    }

    func testAppendCreatesIndependentRecord() async throws {
        let (repository, manager) = makeSystem()
        let memory = makeMemory(
            canonicalKey: "focus_music",
            evidence: [makeEvidence(sourceID: UUID())]
        )

        let outcome = await manager.apply(
            MemoryMutation(operation: .append, proposedMemory: memory)
        )

        guard case .applied(let result) = outcome else {
            return XCTFail("Expected APPEND to apply, got \(outcome)")
        }
        XCTAssertEqual(result.operation, .append)
        XCTAssertEqual(result.affectedMemoryIDs, [memory.id])
        let persisted = try await repository.fetchMemory(id: memory.id)
        XCTAssertEqual(persisted, memory)
    }

    func testAppendRejectsMissingEvidenceAndSameKeyConflict() async throws {
        let (repository, manager) = makeSystem()
        let noEvidence = makeMemory(canonicalKey: "new_key")
        let missingEvidenceOutcome = await manager.apply(
            MemoryMutation(operation: .append, proposedMemory: noEvidence)
        )
        XCTAssertEqual(
            missingEvidenceOutcome,
            .invalid(.missingEvidence(.append))
        )

        let existing = makeMemory(
            canonicalKey: "preferred_focus_duration",
            status: .active,
            evidence: [makeEvidence(sourceID: UUID())]
        )
        try await repository.saveMemory(existing)
        let conflict = makeMemory(
            canonicalKey: existing.canonicalKey,
            status: .candidate,
            evidence: [makeEvidence(sourceID: UUID())]
        )

        let conflictOutcome = await manager.apply(
            MemoryMutation(operation: .append, proposedMemory: conflict)
        )
        XCTAssertEqual(
            conflictOutcome,
            .invalid(
                .sameKeyConflict(
                    canonicalKey: existing.canonicalKey,
                    existingMemoryID: existing.id
                )
            )
        )
    }

    func testMergeCombinesEvidenceWithoutDuplicateSources() async throws {
        let (repository, manager) = makeSystem()
        let firstSourceID = UUID()
        let secondSourceID = UUID()
        let originalEvidence = makeEvidence(sourceID: firstSourceID)
        let target = makeMemory(
            status: .active,
            evidence: [originalEvidence]
        )
        try await repository.saveMemory(target)

        let duplicateSource = makeEvidence(sourceID: firstSourceID)
        let newSource = makeEvidence(sourceID: secondSourceID)
        let duplicateNewSource = makeEvidence(sourceID: secondSourceID)
        let outcome = await manager.apply(
            MemoryMutation(
                operation: .merge,
                targetMemoryID: target.id,
                evidence: [duplicateSource, newSource, duplicateNewSource]
            )
        )

        guard case .applied = outcome else {
            return XCTFail("Expected MERGE to apply, got \(outcome)")
        }
        let merged = try await repository.fetchMemory(id: target.id)
        XCTAssertEqual(merged?.evidence.map(\.source.sourceID), [
            firstSourceID,
            secondSourceID
        ])
    }

    func testMergeRejectsMissingEvidenceAndIncompatibleRecord() async throws {
        let (repository, manager) = makeSystem()
        let target = makeMemory(
            status: .active,
            evidence: [makeEvidence(sourceID: UUID())]
        )
        try await repository.saveMemory(target)

        let missingEvidenceOutcome = await manager.apply(
            MemoryMutation(operation: .merge, targetMemoryID: target.id)
        )
        XCTAssertEqual(
            missingEvidenceOutcome,
            .invalid(.missingEvidence(.merge))
        )

        let incompatible = makeMemory(
            kind: .goal,
            canonicalKey: "different_key",
            evidence: [makeEvidence(sourceID: UUID())]
        )
        let incompatibleOutcome = await manager.apply(
            MemoryMutation(
                operation: .merge,
                targetMemoryID: target.id,
                proposedMemory: incompatible
            )
        )
        XCTAssertEqual(
            incompatibleOutcome,
            .invalid(.incompatibleMerge(targetMemoryID: target.id))
        )
    }

    func testDuplicateOnlyMergeIsIgnored() async throws {
        let (repository, manager) = makeSystem()
        let sourceID = UUID()
        let target = makeMemory(
            status: .active,
            evidence: [makeEvidence(sourceID: sourceID)]
        )
        try await repository.saveMemory(target)

        let outcome = await manager.apply(
            MemoryMutation(
                operation: .merge,
                targetMemoryID: target.id,
                evidence: [makeEvidence(sourceID: sourceID)]
            )
        )
        XCTAssertEqual(
            outcome,
            .ignored(reason: "MERGE contains no new source references")
        )
    }

    func testReplaceCreatesNonOverlappingVersionHistory() async throws {
        let (repository, manager) = makeSystem()
        let target = makeMemory(
            status: .active,
            evidence: [makeEvidence(sourceID: UUID())]
        )
        try await repository.saveMemory(target)
        let replacement = makeMemory(
            canonicalKey: target.canonicalKey,
            assertion: "User prefers 30-minute sessions.",
            evidence: [makeEvidence(sourceID: UUID())]
        )

        let outcome = await manager.apply(
            MemoryMutation(
                operation: .replace,
                targetMemoryID: target.id,
                proposedMemory: replacement
            )
        )
        guard case .applied = outcome else {
            return XCTFail("Expected REPLACE to apply, got \(outcome)")
        }

        let oldVersion = try await repository.fetchMemory(id: target.id)
        let newVersion = try await repository.fetchMemory(id: replacement.id)
        XCTAssertEqual(oldVersion?.status, .superseded)
        XCTAssertEqual(newVersion?.status, .active)
        XCTAssertEqual(newVersion?.supersededMemoryID, target.id)
        XCTAssertEqual(oldVersion?.validUntil, newVersion?.validFrom)
        XCTAssertFalse(oldVersion?.isActive(at: now) ?? true)
        XCTAssertTrue(newVersion?.isActive(at: now) ?? false)
    }

    func testAutomatedMutationCannotReplaceVerifiedMemory() async throws {
        let (repository, manager) = makeSystem()
        let verified = makeMemory(
            status: .active,
            evidence: [makeEvidence(sourceID: UUID())],
            userVerified: true
        )
        try await repository.saveMemory(verified)
        let replacement = makeMemory(
            assertion: "Changed preference",
            evidence: [makeEvidence(sourceID: UUID())]
        )
        let mutation = MemoryMutation(
            operation: .replace,
            targetMemoryID: verified.id,
            proposedMemory: replacement
        )

        let automatedOutcome = await manager.apply(mutation)
        XCTAssertEqual(
            automatedOutcome,
            .reviewRequired(
                memoryID: verified.id,
                reason: .userVerifiedMemoryRequiresApproval
            )
        )
        let absentReplacement = try await repository.fetchMemory(id: replacement.id)
        XCTAssertNil(absentReplacement)

        guard case .applied = await manager.apply(mutation, authority: .user) else {
            return XCTFail("Explicit user authority should allow replacement")
        }
    }

    func testExpireClosesValidityWithoutReplacement() async throws {
        let (repository, manager) = makeSystem()
        let target = makeMemory(
            status: .active,
            evidence: [makeEvidence(sourceID: UUID())]
        )
        try await repository.saveMemory(target)

        guard case .applied = await manager.apply(
            MemoryMutation(operation: .expire, targetMemoryID: target.id)
        ) else {
            return XCTFail("Expected EXPIRE to apply")
        }

        let expired = try await repository.fetchMemory(id: target.id)
        XCTAssertEqual(expired?.status, .expired)
        XCTAssertNotNil(expired?.validUntil)
        let profile = try await repository.fetchProfile(category: nil, status: nil)
        XCTAssertEqual(profile.count, 1)
    }

    func testDeleteTombstonesAndImmediatelyExcludesRetrieval() async throws {
        let (repository, manager) = makeSystem()
        let target = makeMemory(
            status: .active,
            evidence: [makeEvidence(sourceID: UUID())],
            embeddingMetadata: MemoryEmbeddingMetadata(
                spaceIdentifier: "test",
                dimensions: 3,
                generatedAt: now
            )
        )
        try await repository.saveMemory(target)

        guard case .applied = await manager.apply(
            MemoryMutation(operation: .delete, targetMemoryID: target.id)
        ) else {
            return XCTFail("Expected DELETE to apply")
        }

        let deleted = try await repository.fetchMemory(id: target.id)
        XCTAssertEqual(deleted?.status, .deleted)
        XCTAssertNil(deleted?.embeddingMetadata)
        let retrieved = try await repository.searchCandidates(
            for: MemoryQuery(text: "", validAt: now)
        )
        XCTAssertFalse(retrieved.contains { $0.id == target.id })
    }

    func testSuppressionBlocksReconstruction() async throws {
        let (repository, manager) = makeSystem()
        let rule = MemorySuppressionRule(
            kind: .preference,
            canonicalKey: "preferred_focus_duration",
            createdAt: now
        )
        try await repository.saveSuppressionRule(rule)
        let proposed = makeMemory(
            evidence: [makeEvidence(sourceID: UUID())]
        )

        let outcome = await manager.apply(
            MemoryMutation(operation: .append, proposedMemory: proposed)
        )
        XCTAssertEqual(outcome, .suppressed(ruleID: rule.id))
        let absentMemory = try await repository.fetchMemory(id: proposed.id)
        XCTAssertNil(absentMemory)
    }

    func testImpossibleIntervalAndRawScoresFailSafely() async {
        let (_, manager) = makeSystem()
        let invalidInterval = makeMemory(
            validUntil: now.addingTimeInterval(-120),
            evidence: [makeEvidence(sourceID: UUID())]
        )
        let intervalOutcome = await manager.apply(
            MemoryMutation(operation: .append, proposedMemory: invalidInterval)
        )
        XCTAssertEqual(
            intervalOutcome,
            .invalid(.impossibleTemporalInterval(invalidInterval.id))
        )

        XCTAssertEqual(
            MemoryMutationManager.validateScores(confidence: 1.1, importance: 0.5),
            .invalidConfidence(1.1)
        )
        XCTAssertEqual(
            MemoryMutationManager.validateScores(confidence: 0.5, importance: -0.1),
            .invalidImportance(-0.1)
        )
    }

    func testReferencesToNonexistentRecordsFailSafely() async {
        let (_, manager) = makeSystem()
        let missingID = UUID()

        for operation in [
            MemoryMutationOperation.merge,
            .replace,
            .expire,
            .delete
        ] {
            let outcome = await manager.apply(
                MemoryMutation(
                    operation: operation,
                    targetMemoryID: missingID,
                    proposedMemory: operation == .replace
                        ? makeMemory(evidence: [makeEvidence(sourceID: UUID())])
                        : nil,
                    evidence: operation == .merge
                        ? [makeEvidence(sourceID: UUID())]
                        : []
                )
            )
            XCTAssertEqual(outcome, .invalid(.targetNotFound(missingID)))
        }
    }

    private func makeSystem() -> (LocalMemoryRepository, MemoryMutationManager) {
        let timestamp = now
        let baseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("CyberPawMutationTests-\(UUID().uuidString)")
        addTeardownBlock {
            try? FileManager.default.removeItem(at: baseURL)
        }
        let repository = LocalMemoryRepository(
            storage: FileStorageStore(directoryURL: baseURL),
            now: { timestamp }
        )
        return (
            repository,
            MemoryMutationManager(repository: repository, now: { timestamp })
        )
    }

    private func makeMemory(
        id: UUID = UUID(),
        kind: MemoryKind = .preference,
        canonicalKey: String = "preferred_focus_duration",
        assertion: String = "User prefers short focus sessions.",
        validUntil: Date? = nil,
        status: MemoryStatus = .candidate,
        evidence: [MemoryEvidence] = [],
        userVerified: Bool = false,
        embeddingMetadata: MemoryEmbeddingMetadata? = nil
    ) -> MemoryRecord {
        let createdAt = now.addingTimeInterval(-60)
        return MemoryRecord(
            id: id,
            kind: kind,
            canonicalKey: canonicalKey,
            assertion: assertion,
            createdAt: createdAt,
            validFrom: createdAt,
            validUntil: validUntil,
            confidence: 0.8,
            importance: 0.7,
            status: status,
            evidence: evidence,
            userVerified: userVerified,
            embeddingMetadata: embeddingMetadata
        )
    }

    private func makeEvidence(sourceID: UUID) -> MemoryEvidence {
        MemoryEvidence(
            type: .explicitStatement,
            source: MemorySourceReference(
                sourceType: .conversationMessage,
                sourceID: sourceID,
                occurredAt: now
            ),
            createdAt: now
        )
    }
}
