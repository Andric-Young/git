import Foundation

nonisolated struct MemoryRetrievalWeights: Codable, Equatable, Sendable {
    var semantic: Double
    var lexical: Double
    var recency: Double
    var importance: Double
    var verification: Double
    var taskRelevance: Double

    static let researchInitial = MemoryRetrievalWeights(
        semantic: 0.32,
        lexical: 0.24,
        recency: 0.12,
        importance: 0.14,
        verification: 0.10,
        taskRelevance: 0.08
    )
}

nonisolated struct MemorySensitivityPolicy: Codable, Equatable, Sendable {
    var allowedSensitivities: Set<MemorySensitivity>

    static let standard = MemorySensitivityPolicy(
        allowedSensitivities: [.low, .moderate]
    )

    static let includeHigh = MemorySensitivityPolicy(
        allowedSensitivities: [.low, .moderate, .high]
    )
}

nonisolated struct MemoryRetrievalConfiguration: Codable, Equatable, Sendable {
    /// Initial research parameters only; these weights are configurable so they
    /// can be tuned after evaluation rather than being scattered through code.
    var weights: MemoryRetrievalWeights
    var sensitivityPolicy: MemorySensitivityPolicy
    var recencyHalfLifeDays: Double
    var duplicatePenalty: Double
    var duplicateSimilarityThreshold: Double
    var estimatedCharsPerToken: Double

    static let researchInitial = MemoryRetrievalConfiguration(
        weights: .researchInitial,
        sensitivityPolicy: .standard,
        recencyHalfLifeDays: 30,
        duplicatePenalty: 0.25,
        duplicateSimilarityThreshold: 0.72,
        estimatedCharsPerToken: 4.0
    )
}
