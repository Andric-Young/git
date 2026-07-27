import XCTest
@testable import CyberPaw

@MainActor
final class MemoryProfileViewModelTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_784_500_000)

    func testLoadBuildsOverviewAndAppliesSearchAndStatusFilters() async throws {
        let repository = MemoryProfileRepositoryFake(records: [
            makeMemory(kind: .preference, assertion: "User prefers quiet focus.", status: .active),
            makeMemory(kind: .goal, assertion: "User wants to finish the report.", status: .candidate)
        ])
        let viewModel = MemoryProfileViewModel(repository: repository, now: { self.now })

        await viewModel.load()

        XCTAssertEqual(viewModel.loadState, .loaded)
        XCTAssertEqual(viewModel.categorySummaries.first { $0.kind == .preference }?.activeCount, 1)
        XCTAssertEqual(viewModel.categorySummaries.first { $0.kind == .goal }?.candidateCount, 1)

        viewModel.statusFilter = .candidate
        XCTAssertEqual(viewModel.visibleMemories.map(\.kind), [.goal])

        viewModel.searchText = "report"
        XCTAssertEqual(viewModel.visibleMemories.count, 1)
        XCTAssertEqual(viewModel.visibleMemories.first?.kind, .goal)
    }

    func testAcceptAndRejectCandidateCallRepositoryOperations() async throws {
        let accepted = makeMemory(kind: .goal, assertion: "Candidate to accept.", status: .candidate)
        let rejected = makeMemory(kind: .preference, assertion: "Candidate to reject.", status: .candidate)
        let repository = MemoryProfileRepositoryFake(records: [accepted, rejected])
        let viewModel = MemoryProfileViewModel(repository: repository, now: { self.now })
        await viewModel.load()

        viewModel.confirm(accepted)
        try await waitUntil {
            viewModel.memories.first { $0.id == accepted.id }?.status == .active
        }

        viewModel.rejectCandidate(rejected)
        try await waitUntil {
            viewModel.memories.first { $0.id == rejected.id }?.status == .deleted
        }

        XCTAssertTrue(viewModel.memories.first { $0.id == accepted.id }?.userVerified == true)
        XCTAssertEqual(viewModel.deletionSummary?.title, "Candidate rejected")
    }

    func testEditCreatesUserVerifiedReplacementInsteadOfMutatingOriginal() async throws {
        let original = makeMemory(
            kind: .preference,
            assertion: "User likes 25-minute focus sessions.",
            status: .active
        )
        let repository = MemoryProfileRepositoryFake(records: [original])
        let viewModel = MemoryProfileViewModel(repository: repository, now: { self.now })
        await viewModel.load()

        viewModel.edit(
            original,
            assertion: "User prefers 15-minute focus sessions.",
            sensitivity: .low
        )

        try await waitUntil {
            viewModel.memories.contains {
                $0.supersededMemoryID == original.id &&
                    $0.assertion == "User prefers 15-minute focus sessions."
            }
        }

        let all = viewModel.memories
        XCTAssertEqual(all.first { $0.id == original.id }?.status, .superseded)
        let replacement = try XCTUnwrap(all.first { $0.supersededMemoryID == original.id })
        XCTAssertTrue(replacement.userVerified)
        XCTAssertEqual(replacement.status, .active)
    }

    func testBulkDeletionAndDisabledCategorySettings() async throws {
        let preference = makeMemory(kind: .preference, assertion: "Preference.", status: .active)
        let goal = makeMemory(kind: .goal, assertion: "Goal.", status: .active)
        let repository = MemoryProfileRepositoryFake(records: [preference, goal])
        let viewModel = MemoryProfileViewModel(repository: repository, now: { self.now })
        await viewModel.load()

        viewModel.setCategory(.preference, disabled: true)
        try await waitUntil {
            viewModel.isCategoryDisabled(.preference)
        }
        XCTAssertTrue(viewModel.categorySummaries.first { $0.kind == .preference }?.isDisabled == true)

        viewModel.clearCategory(.preference)
        try await waitUntil {
            viewModel.memories.first { $0.id == preference.id }?.status == .deleted
        }
        XCTAssertEqual(viewModel.deletionSummary?.title, "Category cleared")
        XCTAssertEqual(viewModel.memories.first { $0.id == goal.id }?.status, .active)

        viewModel.setCategory(.preference, disabled: false)
        try await waitUntil {
            !viewModel.isCategoryDisabled(.preference)
        }
    }

    private func waitUntil(
        timeoutNanoseconds: UInt64 = 1_000_000_000,
        predicate: @escaping @MainActor () -> Bool
    ) async throws {
        let step: UInt64 = 10_000_000
        var elapsed: UInt64 = 0
        while elapsed < timeoutNanoseconds {
            if predicate() { return }
            try await Task.sleep(nanoseconds: step)
            elapsed += step
        }
        XCTFail("Timed out waiting for condition")
    }

    private func makeMemory(
        kind: MemoryKind,
        assertion: String,
        status: MemoryStatus,
        userVerified: Bool = false
    ) -> MemoryRecord {
        MemoryRecord(
            kind: kind,
            canonicalKey: "\(kind.rawValue)_\(UUID().uuidString.lowercased())",
            assertion: assertion,
            createdAt: now,
            confidence: 0.8,
            importance: 0.6,
            status: status,
            evidence: [
                MemoryEvidence(
                    type: .explicitStatement,
                    source: MemorySourceReference(
                        sourceType: .conversationMessage,
                        sourceID: UUID(),
                        occurredAt: now
                    ),
                    summary: assertion,
                    createdAt: now
                )
            ],
            userVerified: userVerified
        )
    }
}

private actor MemoryProfileRepositoryFake: MemoryRepository {
    private var records: [MemoryRecord]
    private var rules: [MemorySuppressionRule]

    init(
        records: [MemoryRecord],
        rules: [MemorySuppressionRule] = []
    ) {
        self.records = records
        self.rules = rules
    }

    func fetchPreferences() async throws -> UserPreferences { .default }
    func savePreferences(_ preferences: UserPreferences) async throws {}
    func fetchRecentSummaries(limit: Int) async throws -> [ConversationSummary] { [] }
    func saveConversationSummary(_ summary: ConversationSummary) async throws {}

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
        Array(records.prefix(query.limit))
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
        memory.updatedAt = Date()
        records.removeAll { $0.id == id }
        records.append(memory)
        return memory
    }

    func editMemory(id: UUID, replacement: MemoryRecord) async throws -> MemoryRecord {
        guard var original = records.first(where: { $0.id == id }) else {
            throw MemoryRepositoryError.memoryNotFound(id)
        }
        original.status = .superseded
        original.updatedAt = replacement.validFrom
        original.validUntil = replacement.validFrom
        records.removeAll { $0.id == id || $0.id == replacement.id }
        records.append(original)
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
        let affected = tombstone { range.contains($0.createdAt) }
        return MemoryBulkDeletionResult(affectedMemoryIDs: affected, performedAt: Date())
    }

    func deleteAllMemories() async throws -> MemoryBulkDeletionResult {
        let affected = tombstone { _ in true }
        return MemoryBulkDeletionResult(affectedMemoryIDs: affected, performedAt: Date())
    }

    func deleteLegacySummaries(containing assertions: [String]) async throws -> Int {
        0
    }

    func saveSuppressionRule(_ rule: MemorySuppressionRule) async throws {
        rules.removeAll { $0.id == rule.id }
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
            records[index].status = .deleted
            records[index].updatedAt = Date()
            records[index].validUntil = Date()
            affected.append(records[index].id)
        }
        return affected
    }
}
