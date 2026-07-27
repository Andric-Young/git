import Foundation
import Combine

@MainActor
final class MemoryProfileViewModel: ObservableObject {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case empty
        case failed(String)
    }

    enum StatusFilter: String, CaseIterable, Identifiable {
        case active
        case candidate
        case superseded
        case expired
        case all

        var id: String { rawValue }

        var label: String {
            switch self {
            case .active: return "Active"
            case .candidate: return "Candidates"
            case .superseded: return "Superseded"
            case .expired: return "Expired"
            case .all: return "All"
            }
        }

        var repositoryStatus: MemoryStatus? {
            switch self {
            case .active: return .active
            case .candidate: return .candidate
            case .superseded: return .superseded
            case .expired: return .expired
            case .all: return nil
            }
        }
    }

    struct CategorySummary: Identifiable, Equatable {
        let kind: MemoryKind
        let activeCount: Int
        let candidateCount: Int
        let totalCount: Int
        let isDisabled: Bool

        var id: MemoryKind { kind }
    }

    struct DeletionSummary: Equatable {
        let title: String
        let affectedCount: Int
        let performedAt: Date
        let partial: Bool

        var message: String {
            if partial {
                return "\(affectedCount) memories were affected. Some requested records may already have been deleted."
            }
            return "\(affectedCount) memories were affected."
        }
    }

    @Published private(set) var memories: [MemoryRecord] = []
    @Published private(set) var suppressionRules: [MemorySuppressionRule] = []
    @Published private(set) var loadState: LoadState = .idle
    @Published var searchText = ""
    @Published var selectedCategory: MemoryKind?
    @Published var statusFilter: StatusFilter = .active
    @Published var errorMessage: String?
    @Published var deletionSummary: DeletionSummary?

    private let repository: any MemoryRepository
    private let deletionCoordinator: MemoryDeletionCoordinator?
    private let now: @Sendable () -> Date

    init(
        repository: any MemoryRepository,
        deletionCoordinator: MemoryDeletionCoordinator? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.repository = repository
        self.deletionCoordinator = deletionCoordinator
        self.now = now
    }

    var visibleMemories: [MemoryRecord] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return memories
            .filter { $0.status != .deleted }
            .filter { selectedCategory == nil || $0.kind == selectedCategory }
            .filter { statusFilter.repositoryStatus == nil || $0.status == statusFilter.repositoryStatus }
            .filter { memory in
                query.isEmpty
                    || memory.assertion.localizedCaseInsensitiveContains(query)
                    || memory.canonicalKey.localizedCaseInsensitiveContains(query)
                    || memory.evidence.contains {
                        $0.summary?.localizedCaseInsensitiveContains(query) ?? false
                    }
            }
            .sorted(by: Self.memoryOrdering)
    }

    var categorySummaries: [CategorySummary] {
        MemoryKind.allCases.map { kind in
            let categoryMemories = memories.filter { $0.kind == kind && $0.status != .deleted }
            return CategorySummary(
                kind: kind,
                activeCount: categoryMemories.filter { $0.status == .active }.count,
                candidateCount: categoryMemories.filter { $0.status == .candidate }.count,
                totalCount: categoryMemories.count,
                isDisabled: isCategoryDisabled(kind)
            )
        }
    }

    var disabledCategories: Set<MemoryKind> {
        Set(
            suppressionRules.compactMap { rule in
                guard rule.isActive(at: now()),
                      rule.canonicalKey == nil,
                      let kind = rule.kind else {
                    return nil
                }
                return kind
            }
        )
    }

    func load() async {
        loadState = .loading
        do {
            memories = try await repository.fetchProfile(category: nil, status: nil)
            suppressionRules = try await repository.fetchSuppressionRules()
            loadState = memories.filter { $0.status != .deleted }.isEmpty ? .empty : .loaded
            errorMessage = nil
        } catch {
            loadState = .failed("Could not load memory profile.")
            errorMessage = "Could not load memory profile."
        }
    }

    func refresh() {
        Task { await load() }
    }

    func confirm(_ memory: MemoryRecord) {
        Task {
            do {
                _ = try await repository.confirmMemory(id: memory.id)
                await load()
            } catch {
                errorMessage = "Could not confirm this memory."
            }
        }
    }

    func rejectCandidate(_ memory: MemoryRecord) {
        Task {
            do {
                let result = try await deleteMemoryThroughCoordinator(memory.id)
                deletionSummary = DeletionSummary(
                    title: "Candidate rejected",
                    affectedCount: result.totalAffectedMemoryCount,
                    performedAt: result.performedAt,
                    partial: result.wasPartial
                )
                await load()
            } catch {
                errorMessage = "Could not reject this candidate memory."
            }
        }
    }

    func delete(_ memory: MemoryRecord) {
        Task {
            do {
                let result = try await deleteMemoryThroughCoordinator(memory.id)
                deletionSummary = DeletionSummary(
                    title: "Memory deleted",
                    affectedCount: result.totalAffectedMemoryCount,
                    performedAt: result.performedAt,
                    partial: result.wasPartial
                )
                await load()
            } catch {
                errorMessage = "Could not delete this memory."
            }
        }
    }

    func edit(
        _ memory: MemoryRecord,
        assertion: String,
        sensitivity: MemorySensitivity
    ) {
        let trimmed = assertion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Memory assertion cannot be empty."
            return
        }

        Task {
            do {
                let timestamp = now()
                let verificationEvidence = MemoryEvidence(
                    type: .userVerification,
                    source: MemorySourceReference(
                        sourceType: .memoryProfile,
                        sourceID: memory.id,
                        occurredAt: timestamp
                    ),
                    summary: "User edited and verified this memory in the Memory Profile.",
                    createdAt: timestamp
                )
                let replacement = MemoryRecord(
                    kind: memory.kind,
                    canonicalKey: memory.canonicalKey,
                    assertion: trimmed,
                    createdAt: timestamp,
                    validFrom: timestamp,
                    confidence: max(memory.confidence, 0.95),
                    importance: memory.importance,
                    status: .active,
                    sensitivity: sensitivity,
                    evidence: memory.evidence + [verificationEvidence],
                    supersededMemoryID: memory.id,
                    relatedTaskID: memory.relatedTaskID,
                    relatedFocusSessionID: memory.relatedFocusSessionID,
                    relatedRewardID: memory.relatedRewardID,
                    userVerified: true,
                    embeddingMetadata: memory.embeddingMetadata
                )
                _ = try await repository.editMemory(id: memory.id, replacement: replacement)
                await load()
            } catch {
                errorMessage = "Could not save the edited memory."
            }
        }
    }

    func clearCategory(_ kind: MemoryKind) {
        Task {
            do {
                let result = try await clearCategoryThroughCoordinator(kind)
                deletionSummary = DeletionSummary(
                    title: "Category cleared",
                    affectedCount: result.totalAffectedMemoryCount,
                    performedAt: result.performedAt,
                    partial: result.wasPartial
                )
                await load()
            } catch {
                errorMessage = "Could not clear this category."
            }
        }
    }

    func clearCreated(in range: DateInterval) {
        Task {
            do {
                let result = try await clearCreatedThroughCoordinator(range)
                deletionSummary = DeletionSummary(
                    title: "Time range cleared",
                    affectedCount: result.totalAffectedMemoryCount,
                    performedAt: result.performedAt,
                    partial: result.wasPartial
                )
                await load()
            } catch {
                errorMessage = "Could not clear memories in this time range."
            }
        }
    }

    func clearAll() {
        Task {
            do {
                let result = try await clearAllThroughCoordinator()
                deletionSummary = DeletionSummary(
                    title: "All memory cleared",
                    affectedCount: result.totalAffectedMemoryCount,
                    performedAt: result.performedAt,
                    partial: result.wasPartial
                )
                await load()
            } catch {
                errorMessage = "Could not clear all memory."
            }
        }
    }

    func setCategory(_ kind: MemoryKind, disabled: Bool) {
        Task {
            do {
                if disabled {
                    let alreadyDisabled = disabledCategories.contains(kind)
                    if !alreadyDisabled {
                        if let deletionCoordinator {
                            _ = try await deletionCoordinator.disableFuturePersistence(for: kind)
                        } else {
                            try await repository.saveSuppressionRule(
                                MemorySuppressionRule(
                                    kind: kind,
                                    canonicalKey: nil,
                                    reason: "Disabled in Memory Profile settings.",
                                    createdAt: now()
                                )
                            )
                        }
                    }
                } else {
                    let activeRules = suppressionRules.filter {
                        $0.kind == kind && $0.canonicalKey == nil && $0.isActive(at: now())
                    }
                    for rule in activeRules {
                        try await repository.deleteSuppressionRule(id: rule.id)
                    }
                }
                await load()
            } catch {
                errorMessage = "Could not update memory category settings."
            }
        }
    }

    func isCategoryDisabled(_ kind: MemoryKind) -> Bool {
        disabledCategories.contains(kind)
    }

    private func deleteMemoryThroughCoordinator(
        _ id: UUID
    ) async throws -> MemoryDeletionCoordinatorResult {
        if let deletionCoordinator {
            return try await deletionCoordinator.deleteMemory(id: id)
        }
        let result = try await repository.deleteMemory(id: id)
        return fallbackDeletionResult(
            operation: .deleteMemory,
            primary: result
        )
    }

    private func clearCategoryThroughCoordinator(
        _ kind: MemoryKind
    ) async throws -> MemoryDeletionCoordinatorResult {
        if let deletionCoordinator {
            return try await deletionCoordinator.clearCategory(kind)
        }
        let result = try await repository.deleteMemories(kind: kind)
        return fallbackDeletionResult(
            operation: .clearCategory,
            primary: result
        )
    }

    private func clearCreatedThroughCoordinator(
        _ range: DateInterval
    ) async throws -> MemoryDeletionCoordinatorResult {
        if let deletionCoordinator {
            return try await deletionCoordinator.clearCreated(in: range)
        }
        let result = try await repository.deleteMemories(createdIn: range)
        return fallbackDeletionResult(
            operation: .clearCreatedRange,
            primary: result
        )
    }

    private func clearAllThroughCoordinator() async throws -> MemoryDeletionCoordinatorResult {
        if let deletionCoordinator {
            return try await deletionCoordinator.clearAll()
        }
        let result = try await repository.deleteAllMemories()
        return fallbackDeletionResult(
            operation: .clearAll,
            primary: result
        )
    }

    private func fallbackDeletionResult(
        operation: MemoryDeletionOperation,
        primary: MemoryBulkDeletionResult
    ) -> MemoryDeletionCoordinatorResult {
        MemoryDeletionCoordinatorResult(
            operation: operation,
            primaryDeletion: primary,
            embeddingDeletion: MemoryEmbeddingDeletionResult(
                requestedMemoryIDs: [],
                deletedMemoryIDs: [],
                missingMemoryIDs: []
            ),
            artifactDeletion: MemoryDerivedArtifactDeletionResult(),
            evidenceDeletion: nil,
            derivedMemoryDeletion: MemoryBulkDeletionResult(
                affectedMemoryIDs: [],
                performedAt: primary.performedAt
            ),
            legacySummaryDeletionCount: 0,
            suppressionRulesCreated: [],
            externalRetentionNotice: MemoryDeletionSecurityReview.externalRetentionNotice,
            performedAt: primary.performedAt
        )
    }

    func provenanceSummary(for memory: MemoryRecord) -> String {
        if memory.evidence.isEmpty {
            return "No supporting evidence is attached."
        }
        let counts = Dictionary(grouping: memory.evidence, by: \.type)
            .mapValues(\.count)
        let parts = counts
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key.rawValue < rhs.key.rawValue
            }
            .map { "\($0.value) \(label(for: $0.key).lowercased())" }
        return "Supported by \(parts.joined(separator: ", "))."
    }

    func sourceLabel(for memory: MemoryRecord) -> String {
        if memory.userVerified {
            return "User verified"
        }
        if memory.evidence.contains(where: { $0.type == .explicitStatement || $0.type == .conversationSummary }) {
            return "User stated"
        }
        return "Behavior inferred"
    }

    func label(for kind: MemoryKind) -> String {
        Self.label(for: kind)
    }

    func label(for status: MemoryStatus) -> String {
        switch status {
        case .candidate: return "Candidate"
        case .active: return "Active"
        case .superseded: return "Superseded"
        case .expired: return "Expired"
        case .deleted: return "Deleted"
        }
    }

    func label(for sensitivity: MemorySensitivity) -> String {
        switch sensitivity {
        case .low: return "Low"
        case .moderate: return "Moderate"
        case .high: return "High"
        case .restricted: return "Restricted"
        }
    }

    private func label(for evidenceType: MemoryEvidenceType) -> String {
        switch evidenceType {
        case .explicitStatement: return "Explicit statement"
        case .taskObservation: return "Task observation"
        case .focusObservation: return "Focus observation"
        case .rewardObservation: return "Reward observation"
        case .userVerification: return "User verification"
        case .conversationSummary: return "Conversation summary"
        }
    }

    static func label(for kind: MemoryKind) -> String {
        switch kind {
        case .preference: return "Preferences"
        case .goal: return "Goals"
        case .productivityPattern: return "Productivity Patterns"
        case .personalContext: return "Personal Context"
        case .sharedMilestone: return "Shared Milestones"
        case .conversation: return "Conversation"
        }
    }

    private static func memoryOrdering(_ lhs: MemoryRecord, _ rhs: MemoryRecord) -> Bool {
        if lhs.status != rhs.status {
            return statusRank(lhs.status) < statusRank(rhs.status)
        }
        if lhs.userVerified != rhs.userVerified {
            return lhs.userVerified && !rhs.userVerified
        }
        if lhs.updatedAt != rhs.updatedAt {
            return lhs.updatedAt > rhs.updatedAt
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func statusRank(_ status: MemoryStatus) -> Int {
        switch status {
        case .active: return 0
        case .candidate: return 1
        case .superseded: return 2
        case .expired: return 3
        case .deleted: return 4
        }
    }
}
