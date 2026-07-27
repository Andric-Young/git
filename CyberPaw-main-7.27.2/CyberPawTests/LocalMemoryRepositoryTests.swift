import XCTest
@testable import CyberPaw

@MainActor
final class LocalMemoryRepositoryTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    func testLegacyPreferencesAndSummariesContinueToWork() async throws {
        let repository = makeRepository()
        let preferences = UserPreferences(
            preferredName: "Mochi",
            encouragementStyle: .gentle,
            reminderSensitivity: .low
        )
        try await repository.savePreferences(preferences)
        let fetchedPreferences = try await repository.fetchPreferences()
        XCTAssertEqual(fetchedPreferences, preferences)

        let older = ConversationSummary(
            summary: "Older",
            createdAt: now.addingTimeInterval(-10)
        )
        let newer = ConversationSummary(summary: "Newer", createdAt: now)
        try await repository.saveConversationSummary(older)
        try await repository.saveConversationSummary(newer)

        let recent = try await repository.fetchRecentSummaries(limit: 1)
        let empty = try await repository.fetchRecentSummaries(limit: 0)
        XCTAssertEqual(recent, [newer])
        XCTAssertEqual(empty, [])
    }

    func testCRUDPersistsAcrossRepositoryInstances() async throws {
        let storage = makeStorage()
        let timestamp = now
        let first = LocalMemoryRepository(storage: storage, now: { timestamp })
        let memory = makeMemory(status: .active)
        try await first.saveMemory(memory)

        let second = LocalMemoryRepository(storage: storage, now: { timestamp })
        let persisted = try await second.fetchMemory(id: memory.id)
        XCTAssertEqual(persisted, memory)

        let deletion = try await second.deleteMemory(id: memory.id)
        XCTAssertEqual(deletion.affectedMemoryIDs, [memory.id])
        XCTAssertEqual(deletion.affectedCount, 1)
        let deleted = try await second.fetchMemory(id: memory.id)
        XCTAssertEqual(deleted?.status, .deleted)
    }

    func testProfileOrderingIsDeterministic() async throws {
        let repository = makeRepository()
        let firstID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let secondID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        try await repository.saveMemory(
            makeMemory(id: secondID, updatedAt: now, status: .active)
        )
        try await repository.saveMemory(
            makeMemory(id: firstID, updatedAt: now, status: .active)
        )

        let profile = try await repository.fetchProfile(
            category: .preference,
            status: .active
        )
        XCTAssertEqual(profile.map(\.id), [firstID, secondID])
    }

    func testSearchFiltersAndRanksEligibleRecords() async throws {
        let repository = makeRepository()
        let best = makeMemory(
            canonicalKey: "preferred_focus_duration",
            assertion: "Short focus sessions work best.",
            confidence: 0.9,
            importance: 0.8,
            status: .active
        )
        let lower = makeMemory(
            canonicalKey: "focus_music",
            assertion: "Focus music is useful.",
            confidence: 0.7,
            importance: 0.5,
            status: .active
        )
        let expired = makeMemory(
            assertion: "Old focus preference.",
            validUntil: now,
            confidence: 1,
            status: .expired
        )
        try await repository.saveMemory(best)
        try await repository.saveMemory(lower)
        try await repository.saveMemory(expired)

        let results = try await repository.searchCandidates(
            for: MemoryQuery(
                text: "focus",
                kinds: [.preference],
                statuses: [.active],
                validAt: now,
                minimumConfidence: 0.6,
                limit: 10
            )
        )
        XCTAssertEqual(results.map(\.id), [best.id, lower.id])

        _ = try await repository.deleteMemory(id: best.id)
        let afterDeletion = try await repository.searchCandidates(
            for: MemoryQuery(text: "focus", validAt: now)
        )
        XCTAssertFalse(afterDeletion.contains { $0.id == best.id })
    }

    func testConfirmAndEditCreateExpectedStatusTransitions() async throws {
        let repository = makeRepository()
        let candidate = makeMemory(status: .candidate)
        try await repository.saveMemory(candidate)

        let confirmed = try await repository.confirmMemory(id: candidate.id)
        XCTAssertTrue(confirmed.userVerified)
        XCTAssertEqual(confirmed.status, .active)

        let replacement = makeMemory(
            canonicalKey: candidate.canonicalKey,
            assertion: "User now prefers 30-minute sessions.",
            status: .candidate
        )
        let activeReplacement = try await repository.editMemory(
            id: candidate.id,
            replacement: replacement
        )
        XCTAssertEqual(activeReplacement.status, .active)
        XCTAssertEqual(activeReplacement.supersededMemoryID, candidate.id)

        let old = try await repository.fetchMemory(id: candidate.id)
        XCTAssertEqual(old?.status, .superseded)
        XCTAssertNotNil(old?.validUntil)
    }

    func testApplyMutationAppendMergeExpireAndDelete() async throws {
        let repository = makeRepository()
        let memory = makeMemory(status: .active)
        let append = MemoryMutation(operation: .append, proposedMemory: memory)
        let appended = try await repository.applyMutation(append)
        XCTAssertEqual(appended.affectedMemoryIDs, [memory.id])

        let evidence = makeEvidence()
        _ = try await repository.applyMutation(
            MemoryMutation(
                operation: .merge,
                targetMemoryID: memory.id,
                evidence: [evidence]
            )
        )
        let merged = try await repository.fetchMemory(id: memory.id)
        XCTAssertEqual(merged?.evidence, [evidence])

        _ = try await repository.applyMutation(
            MemoryMutation(operation: .expire, targetMemoryID: memory.id)
        )
        let expired = try await repository.fetchMemory(id: memory.id)
        XCTAssertEqual(expired?.status, .expired)

        _ = try await repository.applyMutation(
            MemoryMutation(operation: .delete, targetMemoryID: memory.id)
        )
        let deleted = try await repository.fetchMemory(id: memory.id)
        XCTAssertEqual(deleted?.status, .deleted)
    }

    func testSuppressionRuleBlocksSaveAndRetrieval() async throws {
        let repository = makeRepository()
        let existing = makeMemory(status: .active)
        try await repository.saveMemory(existing)

        let rule = MemorySuppressionRule(
            kind: .preference,
            canonicalKey: existing.canonicalKey,
            createdAt: now
        )
        try await repository.saveSuppressionRule(rule)
        let savedRules = try await repository.fetchSuppressionRules()
        XCTAssertEqual(savedRules, [rule])

        let results = try await repository.searchCandidates(
            for: MemoryQuery(text: "", validAt: now)
        )
        XCTAssertFalse(results.contains { $0.id == existing.id })

        do {
            try await repository.saveMemory(makeMemory())
            XCTFail("Expected suppression to reject the write")
        } catch {
            XCTAssertEqual(error as? MemoryRepositoryError, .suppressedMemory)
        }

        try await repository.deleteSuppressionRule(id: rule.id)
        let remainingRules = try await repository.fetchSuppressionRules()
        XCTAssertEqual(remainingRules, [])
    }

    func testBulkDeletionReturnsAuditableIDsAndRetainsTombstones() async throws {
        let repository = makeRepository()
        let preference = makeMemory(kind: .preference, status: .active)
        let goal = makeMemory(kind: .goal, status: .active)
        try await repository.saveMemory(preference)
        try await repository.saveMemory(goal)

        let categoryResult = try await repository.deleteMemories(kind: .preference)
        XCTAssertEqual(categoryResult.affectedMemoryIDs, [preference.id])
        let deletedPreference = try await repository.fetchMemory(id: preference.id)
        let activeGoal = try await repository.fetchMemory(id: goal.id)
        XCTAssertEqual(deletedPreference?.status, .deleted)
        XCTAssertEqual(activeGoal?.status, .active)

        let allResult = try await repository.deleteAllMemories()
        XCTAssertEqual(allResult.affectedMemoryIDs, [goal.id])
        let deletedProfile = try await repository.fetchProfile(
            category: nil,
            status: .deleted
        )
        XCTAssertEqual(deletedProfile.count, 2)
    }

    func testTimeRangeDeletionIncludesEvidenceTime() async throws {
        let repository = makeRepository()
        let evidenceTime = now.addingTimeInterval(100)
        let memory = makeMemory(
            createdAt: now.addingTimeInterval(-100),
            status: .active,
            evidence: [makeEvidence(createdAt: evidenceTime)]
        )
        try await repository.saveMemory(memory)

        let result = try await repository.deleteMemories(
            createdIn: DateInterval(
                start: evidenceTime.addingTimeInterval(-1),
                end: evidenceTime.addingTimeInterval(1)
            )
        )
        XCTAssertEqual(result.affectedMemoryIDs, [memory.id])
    }

    func testLegacyMigrationIsIdempotent() async throws {
        let repository = makeRepository()
        let summary = ConversationSummary(
            id: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!,
            summary: "User likes short sessions.",
            createdAt: now
        )
        try await repository.saveConversationSummary(summary)

        let first = try await repository.migrateLegacyConversationSummaries()
        XCTAssertEqual(first.migratedCount, 1)
        XCTAssertEqual(first.skippedSummaryIDs, [])

        let migrated = try await repository.fetchMemory(
            id: first.migratedMemoryIDs[0]
        )
        XCTAssertEqual(migrated?.kind, .conversation)
        XCTAssertEqual(migrated?.status, .candidate)
        XCTAssertEqual(migrated?.confidence, 0.25)
        XCTAssertEqual(migrated?.evidence.first?.source.sourceID, summary.id)

        let second = try await repository.migrateLegacyConversationSummaries()
        XCTAssertEqual(second.migratedMemoryIDs, [])
        XCTAssertEqual(second.skippedSummaryIDs, [summary.id])
        let conversationProfile = try await repository.fetchProfile(
            category: .conversation,
            status: nil
        )
        XCTAssertEqual(conversationProfile.count, 1)
    }

    func testConcurrentWritesAreSerialized() async throws {
        let repository = makeRepository()
        let memories = (0..<20).map {
            makeMemory(
                canonicalKey: "key.\($0)",
                assertion: "Memory \($0)",
                status: .active
            )
        }

        try await withThrowingTaskGroup(of: Void.self) { group in
            for memory in memories {
                group.addTask {
                    try await repository.saveMemory(memory)
                }
            }
            try await group.waitForAll()
        }

        let activeProfile = try await repository.fetchProfile(
            category: nil,
            status: .active
        )
        XCTAssertEqual(activeProfile.count, memories.count)
    }

    private func makeRepository() -> LocalMemoryRepository {
        let timestamp = now
        return LocalMemoryRepository(storage: makeStorage(), now: { timestamp })
    }

    private func makeStorage() -> FileStorageStore {
        let baseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("CyberPawMemoryTests-\(UUID().uuidString)")
        addTeardownBlock {
            try? FileManager.default.removeItem(at: baseURL)
        }
        return FileStorageStore(directoryURL: baseURL)
    }

    private func makeMemory(
        id: UUID = UUID(),
        kind: MemoryKind = .preference,
        canonicalKey: String = "preferred_focus_duration",
        assertion: String = "User prefers short focus sessions.",
        createdAt: Date? = nil,
        updatedAt: Date? = nil,
        validUntil: Date? = nil,
        confidence: Double = 0.8,
        importance: Double = 0.7,
        status: MemoryStatus = .candidate,
        evidence: [MemoryEvidence] = []
    ) -> MemoryRecord {
        let timestamp = createdAt ?? now.addingTimeInterval(-60)
        return MemoryRecord(
            id: id,
            kind: kind,
            canonicalKey: canonicalKey,
            assertion: assertion,
            createdAt: timestamp,
            updatedAt: updatedAt ?? timestamp,
            validFrom: timestamp,
            validUntil: validUntil,
            confidence: confidence,
            importance: importance,
            status: status,
            evidence: evidence
        )
    }

    private func makeEvidence(createdAt: Date? = nil) -> MemoryEvidence {
        let timestamp = createdAt ?? now
        return MemoryEvidence(
            type: .explicitStatement,
            source: MemorySourceReference(
                sourceType: .conversationMessage,
                sourceID: UUID(),
                occurredAt: timestamp
            ),
            createdAt: timestamp
        )
    }
}
