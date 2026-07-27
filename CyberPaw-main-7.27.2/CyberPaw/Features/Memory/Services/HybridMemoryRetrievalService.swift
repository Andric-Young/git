import Foundation

actor HybridMemoryRetrievalService: MemoryRetrievalService {
    private struct ScoredCandidate: Sendable {
        var memory: MemoryRecord
        var score: Double
        var components: MemoryRetrievalScoreComponents
        var matchedEvidenceIDs: [UUID]
        var estimatedTokens: Int
    }

    private let repository: any MemoryRepository
    private let embeddingService: any EmbeddingService
    private let embeddingIndex: any EmbeddingIndex
    private let configuration: MemoryRetrievalConfiguration

    init(
        repository: any MemoryRepository,
        embeddingService: any EmbeddingService = DeterministicEmbeddingService(),
        embeddingIndex: any EmbeddingIndex = InMemoryEmbeddingIndex(),
        configuration: MemoryRetrievalConfiguration = .researchInitial
    ) {
        self.repository = repository
        self.embeddingService = embeddingService
        self.embeddingIndex = embeddingIndex
        self.configuration = configuration
    }

    func retrieve(for query: MemoryQuery) async throws -> [MemoryRetrievalResult] {
        guard query.limit > 0, query.tokenBudget > 0 else { return [] }

        let queryEmbedding = try await embeddingService.embedding(for: query.text)
        let suppressionRules = try await repository.fetchSuppressionRules()
        let candidates = try await repository.fetchProfile(category: nil, status: .active)
            .filter { isEligible($0, for: query, suppressionRules: suppressionRules) }

        var scored: [ScoredCandidate] = []
        for memory in candidates {
            let semantic = try await semanticScore(
                for: memory,
                queryEmbedding: queryEmbedding
            )
            let lexical = MemoryTextFeatures.lexicalOverlap(
                query: query.text,
                memory: memory
            )
            let components = MemoryRetrievalScoreComponents(
                semantic: semantic,
                lexical: lexical,
                recency: recencyScore(for: memory, at: query.validAt),
                importance: memory.importance,
                verification: memory.userVerified ? 1 : 0,
                taskRelevance: relevanceScore(for: memory, query: query)
            )
            let score = weightedScore(components)
            scored.append(
                ScoredCandidate(
                    memory: memory,
                    score: score,
                    components: components,
                    matchedEvidenceIDs: matchedEvidenceIDs(for: memory, query: query),
                    estimatedTokens: estimatedTokens(for: memory)
                )
            )
        }

        return applyDiversityAndBudget(to: scored, query: query).map {
            MemoryRetrievalResult(
                memory: $0.memory,
                score: $0.score,
                scoreComponents: $0.components,
                matchedEvidenceIDs: $0.matchedEvidenceIDs
            )
        }
    }

    private func isEligible(
        _ memory: MemoryRecord,
        for query: MemoryQuery,
        suppressionRules: [MemorySuppressionRule]
    ) -> Bool {
        // MemoryRecord currently lives in a single local user store; query.userID
        // is carried as a forward-compatible schema hook for multi-user stores.
        memory.status == .active
            && query.statuses.contains(memory.status)
            && memory.isActive(at: query.validAt)
            && (query.kinds.isEmpty || query.kinds.contains(memory.kind))
            && memory.confidence >= query.minimumConfidence
            && configuration.sensitivityPolicy.allowedSensitivities.contains(memory.sensitivity)
            && !suppressionRules.contains { $0.suppresses(memory, at: query.validAt) }
    }

    private func semanticScore(
        for memory: MemoryRecord,
        queryEmbedding: [Double]
    ) async throws -> Double {
        guard memory.embeddingMetadata != nil else { return 0 }
        return try await embeddingIndex.similarity(
            for: memory.id,
            queryEmbedding: queryEmbedding
        ) ?? 0
    }

    private func recencyScore(for memory: MemoryRecord, at date: Date) -> Double {
        let newest = max(memory.updatedAt, memory.evidence.map(\.createdAt).max() ?? memory.updatedAt)
        let daysOld = max(0, date.timeIntervalSince(newest) / 86_400)
        return MemoryValidation.clampedUnitInterval(
            pow(0.5, daysOld / max(0.01, configuration.recencyHalfLifeDays))
        )
    }

    private func relevanceScore(for memory: MemoryRecord, query: MemoryQuery) -> Double {
        var score = 0.0
        if let relatedTaskID = query.relatedTaskID,
           memory.relatedTaskID == relatedTaskID {
            score = max(score, 1)
        }
        if let relatedFocusSessionID = query.relatedFocusSessionID,
           memory.relatedFocusSessionID == relatedFocusSessionID {
            score = max(score, 1)
        }
        return score
    }

    private func weightedScore(_ components: MemoryRetrievalScoreComponents) -> Double {
        let weights = configuration.weights
        return MemoryValidation.clampedUnitInterval(
            components.semantic * weights.semantic
                + components.lexical * weights.lexical
                + components.recency * weights.recency
                + components.importance * weights.importance
                + components.verification * weights.verification
                + components.taskRelevance * weights.taskRelevance
        )
    }

    private func matchedEvidenceIDs(
        for memory: MemoryRecord,
        query: MemoryQuery
    ) -> [UUID] {
        let queryTokens = Set(MemoryTextFeatures.tokens(in: query.text))
        guard !queryTokens.isEmpty else {
            return memory.evidence.map(\.id)
        }

        return memory.evidence
            .filter { evidence in
                let summaryTokens = Set(MemoryTextFeatures.tokens(in: evidence.summary ?? ""))
                return !queryTokens.intersection(summaryTokens).isEmpty
            }
            .map(\.id)
    }

    private func estimatedTokens(for memory: MemoryRecord) -> Int {
        let text = "\(memory.canonicalKey) \(memory.assertion)"
        return max(
            1,
            Int(ceil(Double(text.count) / max(1.0, configuration.estimatedCharsPerToken)))
        )
    }

    /// Uses a compact MMR-style pass: after the strongest item is chosen,
    /// candidates that are near-duplicates of selected items are skipped, and
    /// the remaining candidates are ranked by score minus a diversity penalty.
    private func applyDiversityAndBudget(
        to candidates: [ScoredCandidate],
        query: MemoryQuery
    ) -> [ScoredCandidate] {
        var remaining = candidates.sorted(by: candidateOrdering)
        var selected: [ScoredCandidate] = []
        var consumedTokens = 0

        while !remaining.isEmpty, selected.count < query.limit {
            let ranked = remaining
                .map { candidate in
                    (
                        candidate: candidate,
                        duplicate: selected
                            .map { MemoryTextFeatures.duplicateSimilarity(candidate.memory, $0.memory) }
                            .max() ?? 0
                    )
                }
                .filter { $0.duplicate < configuration.duplicateSimilarityThreshold }
                .sorted {
                    let lhsScore = $0.candidate.score - configuration.duplicatePenalty * $0.duplicate
                    let rhsScore = $1.candidate.score - configuration.duplicatePenalty * $1.duplicate
                    if lhsScore != rhsScore { return lhsScore > rhsScore }
                    return candidateOrdering($0.candidate, $1.candidate)
                }

            guard let next = ranked.first?.candidate else { break }
            remaining.removeAll { $0.memory.id == next.memory.id }

            guard consumedTokens + next.estimatedTokens <= query.tokenBudget else {
                continue
            }
            selected.append(next)
            consumedTokens += next.estimatedTokens
        }

        return selected
    }

    private func candidateOrdering(_ lhs: ScoredCandidate, _ rhs: ScoredCandidate) -> Bool {
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        if lhs.memory.userVerified != rhs.memory.userVerified {
            return lhs.memory.userVerified && !rhs.memory.userVerified
        }
        if lhs.memory.updatedAt != rhs.memory.updatedAt {
            return lhs.memory.updatedAt > rhs.memory.updatedAt
        }
        return lhs.memory.id.uuidString < rhs.memory.id.uuidString
    }
}
