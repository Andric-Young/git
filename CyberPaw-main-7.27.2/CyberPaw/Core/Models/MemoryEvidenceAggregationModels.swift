import Foundation

nonisolated struct MemoryEvidenceScoreComponents: Codable, Equatable, Sendable {
    var sourceReliability: Double
    var recurrence: Double
    var recency: Double
    var evidenceDiversity: Double

    var weightedScore: Double {
        MemoryValidation.clampedUnitInterval(
            sourceReliability + recurrence + recency + evidenceDiversity
        )
    }
}

nonisolated struct MemoryEvidenceAggregationWeights: Codable, Equatable, Sendable {
    var sourceReliability: Double
    var recurrence: Double
    var recency: Double
    var evidenceDiversity: Double

    static let researchInitial = MemoryEvidenceAggregationWeights(
        sourceReliability: 0.45,
        recurrence: 0.20,
        recency: 0.20,
        evidenceDiversity: 0.15
    )
}

nonisolated struct MemoryEvidenceAggregatorConfiguration: Codable, Equatable, Sendable {
    /// Initial research parameters only. These values are transparent defaults for
    /// prototyping and are not empirically validated constants.
    var weights: MemoryEvidenceAggregationWeights
    var sourceReliability: [MemorySourceType: Double]
    var recencyHalfLifeDays: Double
    var recurrenceSaturationCount: Int
    var defaultImportance: Double

    static let researchInitial = MemoryEvidenceAggregatorConfiguration(
        weights: .researchInitial,
        sourceReliability: [
            .conversationMessage: 0.65,
            .task: 0.70,
            .focusSession: 0.70,
            .rewardEvent: 0.75,
            .memoryProfile: 1.00,
            .legacyConversationSummary: 0.55
        ],
        recencyHalfLifeDays: 14,
        recurrenceSaturationCount: 4,
        defaultImportance: 0.50
    )
}

nonisolated struct MemoryEvidenceAggregationResult: Codable, Equatable, Sendable {
    var memory: MemoryRecord
    var scoreComponents: MemoryEvidenceScoreComponents
    var contributingEventIDs: [UUID]
}
