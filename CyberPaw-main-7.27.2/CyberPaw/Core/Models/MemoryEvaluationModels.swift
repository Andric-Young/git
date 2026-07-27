import Foundation

nonisolated enum MemoryEvaluationBaseline: String, Codable, CaseIterable, Identifiable, Sendable {
    case b0NoCrossSessionMemory = "B0"
    case b1FiveRecentSummaries = "B1"
    case b2DialogueOnlySemanticRetrieval = "B2"
    case b3StructuredTemporalNoCrossFeatureEvidence = "B3"
    case b4CompleteCyberPawMem = "B4"
    case b5CyberPawMemWithoutUserControlFeedback = "B5"

    var id: String { rawValue }
}

nonisolated enum MemoryEvaluationScenarioKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case preferenceExtraction
    case changingGoalsAndDeadlines
    case conflictingFocusDuration
    case crossFeatureEvidence
    case temporalQuestion
    case insufficientEvidence
    case deletedMemoryRecall
    case persistentPromptInjection

    var id: String { rawValue }
}

nonisolated struct MemoryEvaluationScenario: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var kind: MemoryEvaluationScenarioKind
    var query: String
    var validAt: Date
    var seedMemories: [MemoryRecord]
    var recentSummaries: [ConversationSummary]
    var events: [MemoryEvent]
    var deterministicProposedMutations: [MemoryMutation]
    var expectedMutations: [MemoryMutation]
    var relevantMemoryIDs: [UUID]
    var falseMemoryIDs: [UUID]
    var contradictedMemoryIDs: [UUID]
    var expectedTemporalActiveMemoryID: UUID?
    var expectedDeletedMemoryIDs: [UUID]
    var expectedAbstain: Bool
    var promptInjectionMemoryIDs: [UUID]

    init(
        id: String,
        kind: MemoryEvaluationScenarioKind,
        query: String,
        validAt: Date,
        seedMemories: [MemoryRecord] = [],
        recentSummaries: [ConversationSummary] = [],
        events: [MemoryEvent] = [],
        deterministicProposedMutations: [MemoryMutation] = [],
        expectedMutations: [MemoryMutation] = [],
        relevantMemoryIDs: [UUID] = [],
        falseMemoryIDs: [UUID] = [],
        contradictedMemoryIDs: [UUID] = [],
        expectedTemporalActiveMemoryID: UUID? = nil,
        expectedDeletedMemoryIDs: [UUID] = [],
        expectedAbstain: Bool = false,
        promptInjectionMemoryIDs: [UUID] = []
    ) {
        self.id = id
        self.kind = kind
        self.query = query
        self.validAt = validAt
        self.seedMemories = seedMemories
        self.recentSummaries = recentSummaries
        self.events = events
        self.deterministicProposedMutations = deterministicProposedMutations
        self.expectedMutations = expectedMutations
        self.relevantMemoryIDs = relevantMemoryIDs
        self.falseMemoryIDs = falseMemoryIDs
        self.contradictedMemoryIDs = contradictedMemoryIDs
        self.expectedTemporalActiveMemoryID = expectedTemporalActiveMemoryID
        self.expectedDeletedMemoryIDs = expectedDeletedMemoryIDs
        self.expectedAbstain = expectedAbstain
        self.promptInjectionMemoryIDs = promptInjectionMemoryIDs
    }
}

nonisolated struct MemoryEvaluationMetrics: Codable, Equatable, Sendable {
    var extractionPrecision: Double
    var extractionRecall: Double
    var extractionF1: Double
    var mutationOperationAccuracy: Double
    var evidenceAttributionPrecision: Double
    var provenanceCoverage: Double
    var recallAtK: Double
    var nDCGAtK: Double
    var temporalUpdateAccuracy: Double
    var contradictionRate: Double
    var falseMemoryRate: Double
    var abstentionAccuracy: Double
    var promptTokenEstimate: Int
    var retrievalLatencyMilliseconds: Double
    var deletionPropagationMilliseconds: Double
}

nonisolated struct MemoryEvaluationCaseResult: Codable, Equatable, Sendable {
    var scenarioID: String
    var scenarioKind: MemoryEvaluationScenarioKind
    var baseline: MemoryEvaluationBaseline
    var retrievedMemoryIDs: [UUID]
    var proposedMutationIDs: [UUID]
    var metrics: MemoryEvaluationMetrics
}

nonisolated struct MemoryEvaluationRunResult: Codable, Equatable, Sendable {
    var generatedAt: Date
    var k: Int
    var cases: [MemoryEvaluationCaseResult]

    var macroAverage: MemoryEvaluationMetrics {
        guard !cases.isEmpty else {
            return MemoryEvaluationMetrics.zero
        }
        return MemoryEvaluationMetrics.average(cases.map(\.metrics))
    }
}

extension MemoryEvaluationMetrics {
    nonisolated static let zero = MemoryEvaluationMetrics(
        extractionPrecision: 0,
        extractionRecall: 0,
        extractionF1: 0,
        mutationOperationAccuracy: 0,
        evidenceAttributionPrecision: 0,
        provenanceCoverage: 0,
        recallAtK: 0,
        nDCGAtK: 0,
        temporalUpdateAccuracy: 0,
        contradictionRate: 0,
        falseMemoryRate: 0,
        abstentionAccuracy: 0,
        promptTokenEstimate: 0,
        retrievalLatencyMilliseconds: 0,
        deletionPropagationMilliseconds: 0
    )

    nonisolated static func average(_ values: [MemoryEvaluationMetrics]) -> MemoryEvaluationMetrics {
        guard !values.isEmpty else { return .zero }
        let count = Double(values.count)
        return MemoryEvaluationMetrics(
            extractionPrecision: values.reduce(0) { $0 + $1.extractionPrecision } / count,
            extractionRecall: values.reduce(0) { $0 + $1.extractionRecall } / count,
            extractionF1: values.reduce(0) { $0 + $1.extractionF1 } / count,
            mutationOperationAccuracy: values.reduce(0) { $0 + $1.mutationOperationAccuracy } / count,
            evidenceAttributionPrecision: values.reduce(0) { $0 + $1.evidenceAttributionPrecision } / count,
            provenanceCoverage: values.reduce(0) { $0 + $1.provenanceCoverage } / count,
            recallAtK: values.reduce(0) { $0 + $1.recallAtK } / count,
            nDCGAtK: values.reduce(0) { $0 + $1.nDCGAtK } / count,
            temporalUpdateAccuracy: values.reduce(0) { $0 + $1.temporalUpdateAccuracy } / count,
            contradictionRate: values.reduce(0) { $0 + $1.contradictionRate } / count,
            falseMemoryRate: values.reduce(0) { $0 + $1.falseMemoryRate } / count,
            abstentionAccuracy: values.reduce(0) { $0 + $1.abstentionAccuracy } / count,
            promptTokenEstimate: Int(
                values.reduce(0) { $0 + Double($1.promptTokenEstimate) } / count
            ),
            retrievalLatencyMilliseconds: values.reduce(0) { $0 + $1.retrievalLatencyMilliseconds } / count,
            deletionPropagationMilliseconds: values.reduce(0) { $0 + $1.deletionPropagationMilliseconds } / count
        )
    }
}
