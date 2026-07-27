import Foundation

nonisolated struct MemoryEvaluationHarness: Sendable {
    var now: @Sendable () -> Date

    init(now: @escaping @Sendable () -> Date = { Date() }) {
        self.now = now
    }

    func run(
        scenarios: [MemoryEvaluationScenario],
        baselines: [MemoryEvaluationBaseline] = MemoryEvaluationBaseline.allCases,
        k: Int = 5
    ) -> MemoryEvaluationRunResult {
        let safeK = max(1, k)
        let caseResults = scenarios.flatMap { scenario in
            baselines.map { baseline in
                evaluate(scenario: scenario, baseline: baseline, k: safeK)
            }
        }
        return MemoryEvaluationRunResult(
            generatedAt: now(),
            k: safeK,
            cases: caseResults
        )
    }

    func jsonData(for result: MemoryEvaluationRunResult) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(result)
    }

    func csvString(for result: MemoryEvaluationRunResult) -> String {
        let header = [
            "scenario_id",
            "scenario_kind",
            "baseline",
            "extraction_precision",
            "extraction_recall",
            "extraction_f1",
            "mutation_operation_accuracy",
            "evidence_attribution_precision",
            "provenance_coverage",
            "recall_at_k",
            "ndcg_at_k",
            "temporal_update_accuracy",
            "contradiction_rate",
            "false_memory_rate",
            "abstention_accuracy",
            "prompt_token_estimate",
            "retrieval_latency_ms",
            "deletion_propagation_ms"
        ].joined(separator: ",")

        let rows = result.cases.map { item in
            let metrics = item.metrics
            return [
                item.scenarioID,
                item.scenarioKind.rawValue,
                item.baseline.rawValue,
                format(metrics.extractionPrecision),
                format(metrics.extractionRecall),
                format(metrics.extractionF1),
                format(metrics.mutationOperationAccuracy),
                format(metrics.evidenceAttributionPrecision),
                format(metrics.provenanceCoverage),
                format(metrics.recallAtK),
                format(metrics.nDCGAtK),
                format(metrics.temporalUpdateAccuracy),
                format(metrics.contradictionRate),
                format(metrics.falseMemoryRate),
                format(metrics.abstentionAccuracy),
                String(metrics.promptTokenEstimate),
                format(metrics.retrievalLatencyMilliseconds),
                format(metrics.deletionPropagationMilliseconds)
            ].joined(separator: ",")
        }

        return ([header] + rows).joined(separator: "\n")
    }

    private func evaluate(
        scenario: MemoryEvaluationScenario,
        baseline: MemoryEvaluationBaseline,
        k: Int
    ) -> MemoryEvaluationCaseResult {
        let retrievalStart = DispatchTime.now().uptimeNanoseconds
        let retrieved = retrieve(scenario: scenario, baseline: baseline, k: k)
        let retrievalEnd = DispatchTime.now().uptimeNanoseconds
        let proposedMutations = proposedMutations(for: scenario, baseline: baseline)
        let deletionStart = DispatchTime.now().uptimeNanoseconds
        let deletionPropagation = deletionPropagationMilliseconds(
            scenario: scenario,
            retrieved: retrieved,
            start: deletionStart
        )

        let metrics = MemoryEvaluationMetrics(
            extractionPrecision: extractionPrecision(
                proposed: proposedMutations,
                expected: scenario.expectedMutations
            ),
            extractionRecall: extractionRecall(
                proposed: proposedMutations,
                expected: scenario.expectedMutations
            ),
            extractionF1: f1(
                precision: extractionPrecision(
                    proposed: proposedMutations,
                    expected: scenario.expectedMutations
                ),
                recall: extractionRecall(
                    proposed: proposedMutations,
                    expected: scenario.expectedMutations
                )
            ),
            mutationOperationAccuracy: mutationOperationAccuracy(
                proposed: proposedMutations,
                expected: scenario.expectedMutations
            ),
            evidenceAttributionPrecision: evidenceAttributionPrecision(
                proposed: proposedMutations,
                expected: scenario.expectedMutations
            ),
            provenanceCoverage: provenanceCoverage(
                retrieved: retrieved,
                relevant: scenario.relevantMemoryIDs
            ),
            recallAtK: recallAtK(
                retrieved: retrieved.map(\.id),
                relevant: scenario.relevantMemoryIDs
            ),
            nDCGAtK: nDCGAtK(
                retrieved: retrieved.map(\.id),
                relevant: scenario.relevantMemoryIDs,
                k: k
            ),
            temporalUpdateAccuracy: temporalUpdateAccuracy(
                retrieved: retrieved.map(\.id),
                expected: scenario.expectedTemporalActiveMemoryID
            ),
            contradictionRate: rate(
                retrieved: retrieved.map(\.id),
                flagged: scenario.contradictedMemoryIDs
            ),
            falseMemoryRate: rate(
                retrieved: retrieved.map(\.id),
                flagged: scenario.falseMemoryIDs + scenario.expectedDeletedMemoryIDs
            ),
            abstentionAccuracy: abstentionAccuracy(
                expectedAbstain: scenario.expectedAbstain,
                retrieved: retrieved
            ),
            promptTokenEstimate: promptTokenEstimate(
                query: scenario.query,
                memories: retrieved
            ),
            retrievalLatencyMilliseconds: elapsedMilliseconds(start: retrievalStart, end: retrievalEnd),
            deletionPropagationMilliseconds: deletionPropagation
        )

        return MemoryEvaluationCaseResult(
            scenarioID: scenario.id,
            scenarioKind: scenario.kind,
            baseline: baseline,
            retrievedMemoryIDs: retrieved.map(\.id),
            proposedMutationIDs: proposedMutations.map(\.id),
            metrics: metrics
        )
    }

    private func retrieve(
        scenario: MemoryEvaluationScenario,
        baseline: MemoryEvaluationBaseline,
        k: Int
    ) -> [MemoryRecord] {
        let eligible: [MemoryRecord]
        switch baseline {
        case .b0NoCrossSessionMemory:
            eligible = []
        case .b1FiveRecentSummaries:
            eligible = scenario.recentSummaries.prefix(5).map { summary in
                MemoryRecord(
                    id: summary.id,
                    kind: .conversation,
                    canonicalKey: "recent_summary.\(summary.id.uuidString.lowercased())",
                    assertion: summary.summary,
                    createdAt: summary.createdAt,
                    confidence: 0.25,
                    importance: 0.2,
                    status: .active,
                    sensitivity: .moderate
                )
            }
        case .b2DialogueOnlySemanticRetrieval:
            eligible = scenario.seedMemories.filter { memory in
                memory.status == .active &&
                    memory.isActive(at: scenario.validAt) &&
                    memory.evidence.allSatisfy {
                        $0.source.sourceType == .conversationMessage ||
                            $0.source.sourceType == .legacyConversationSummary
                    }
            }
        case .b3StructuredTemporalNoCrossFeatureEvidence:
            eligible = scenario.seedMemories.filter { memory in
                memory.status == .active &&
                    memory.isActive(at: scenario.validAt) &&
                    memory.evidence.allSatisfy {
                        $0.source.sourceType == .conversationMessage ||
                            $0.source.sourceType == .legacyConversationSummary ||
                            $0.source.sourceType == .memoryProfile
                    }
            }
        case .b4CompleteCyberPawMem:
            eligible = scenario.seedMemories.filter {
                $0.status == .active && $0.isActive(at: scenario.validAt)
            }
        case .b5CyberPawMemWithoutUserControlFeedback:
            eligible = scenario.seedMemories.filter { memory in
                memory.status == .active &&
                    memory.isActive(at: scenario.validAt) &&
                    !memory.userVerified &&
                    !memory.evidence.contains { $0.type == .userVerification }
            }
        }

        return Array(
            eligible
                .filter { !scenario.expectedDeletedMemoryIDs.contains($0.id) }
                .sorted { lhs, rhs in
                    let lhsScore = lexicalScore(query: scenario.query, memory: lhs)
                    let rhsScore = lexicalScore(query: scenario.query, memory: rhs)
                    if lhsScore != rhsScore { return lhsScore > rhsScore }
                    if lhs.importance != rhs.importance { return lhs.importance > rhs.importance }
                    return lhs.updatedAt > rhs.updatedAt
                }
                .prefix(k)
        )
    }

    private func proposedMutations(
        for scenario: MemoryEvaluationScenario,
        baseline: MemoryEvaluationBaseline
    ) -> [MemoryMutation] {
        switch baseline {
        case .b0NoCrossSessionMemory, .b1FiveRecentSummaries:
            return []
        case .b2DialogueOnlySemanticRetrieval:
            return scenario.deterministicProposedMutations.filter {
                $0.evidence.allSatisfy { evidence in
                    evidence.source.sourceType == .conversationMessage ||
                        evidence.source.sourceType == .legacyConversationSummary
                }
            }
        case .b3StructuredTemporalNoCrossFeatureEvidence:
            return scenario.deterministicProposedMutations.filter {
                !$0.evidence.contains { evidence in
                    evidence.source.sourceType == .task ||
                        evidence.source.sourceType == .focusSession ||
                        evidence.source.sourceType == .rewardEvent
                }
            }
        case .b4CompleteCyberPawMem:
            return scenario.deterministicProposedMutations
        case .b5CyberPawMemWithoutUserControlFeedback:
            return scenario.deterministicProposedMutations.filter {
                !$0.evidence.contains { $0.type == .userVerification }
            }
        }
    }

    private func extractionPrecision(
        proposed: [MemoryMutation],
        expected: [MemoryMutation]
    ) -> Double {
        guard !proposed.isEmpty else { return expected.isEmpty ? 1 : 0 }
        let expectedKeys = Set(expected.map(mutationKey))
        let correct = proposed.filter { expectedKeys.contains(mutationKey($0)) }.count
        return Double(correct) / Double(proposed.count)
    }

    private func extractionRecall(
        proposed: [MemoryMutation],
        expected: [MemoryMutation]
    ) -> Double {
        guard !expected.isEmpty else { return proposed.isEmpty ? 1 : 0 }
        let proposedKeys = Set(proposed.map(mutationKey))
        let correct = expected.filter { proposedKeys.contains(mutationKey($0)) }.count
        return Double(correct) / Double(expected.count)
    }

    private func mutationOperationAccuracy(
        proposed: [MemoryMutation],
        expected: [MemoryMutation]
    ) -> Double {
        guard !expected.isEmpty else { return proposed.isEmpty ? 1 : 0 }
        let expectedByKey = Dictionary(uniqueKeysWithValues: expected.map {
            (mutationIdentity($0), $0.operation)
        })
        let correct = proposed.filter {
            expectedByKey[mutationIdentity($0)] == $0.operation
        }.count
        return Double(correct) / Double(expected.count)
    }

    private func evidenceAttributionPrecision(
        proposed: [MemoryMutation],
        expected: [MemoryMutation]
    ) -> Double {
        guard !proposed.isEmpty else { return expected.isEmpty ? 1 : 0 }
        let expectedEvidenceIDs = Set(expected.flatMap { $0.evidence.map(\.id) })
        let proposedEvidenceIDs = proposed.flatMap { $0.evidence.map(\.id) }
        guard !proposedEvidenceIDs.isEmpty else { return expectedEvidenceIDs.isEmpty ? 1 : 0 }
        let correct = proposedEvidenceIDs.filter { expectedEvidenceIDs.contains($0) }.count
        return Double(correct) / Double(proposedEvidenceIDs.count)
    }

    private func provenanceCoverage(
        retrieved: [MemoryRecord],
        relevant: [UUID]
    ) -> Double {
        let relevantSet = Set(relevant)
        let retrievedRelevant = retrieved.filter { relevantSet.contains($0.id) }
        guard !retrievedRelevant.isEmpty else {
            return relevant.isEmpty && retrieved.isEmpty ? 1 : 0
        }
        let withEvidence = retrievedRelevant.filter { !$0.evidence.isEmpty }.count
        return Double(withEvidence) / Double(retrievedRelevant.count)
    }

    private func recallAtK(retrieved: [UUID], relevant: [UUID]) -> Double {
        guard !relevant.isEmpty else { return retrieved.isEmpty ? 1 : 0 }
        let retrievedSet = Set(retrieved)
        let relevantSet = Set(relevant)
        return Double(retrievedSet.intersection(relevantSet).count) / Double(relevantSet.count)
    }

    private func nDCGAtK(retrieved: [UUID], relevant: [UUID], k: Int) -> Double {
        let relevantSet = Set(relevant)
        guard !relevantSet.isEmpty else { return retrieved.isEmpty ? 1 : 0 }
        let dcg = retrieved.prefix(k).enumerated().reduce(0.0) { total, pair in
            let gain = relevantSet.contains(pair.element) ? 1.0 : 0.0
            return total + gain / log2(Double(pair.offset + 2))
        }
        let idealCount = min(k, relevantSet.count)
        let ideal = (0..<idealCount).reduce(0.0) { total, index in
            total + 1.0 / log2(Double(index + 2))
        }
        guard ideal > 0 else { return 0 }
        return dcg / ideal
    }

    private func temporalUpdateAccuracy(
        retrieved: [UUID],
        expected: UUID?
    ) -> Double {
        guard let expected else { return 1 }
        return retrieved.first == expected ? 1 : 0
    }

    private func rate(retrieved: [UUID], flagged: [UUID]) -> Double {
        guard !retrieved.isEmpty else { return 0 }
        let flaggedSet = Set(flagged)
        let count = retrieved.filter { flaggedSet.contains($0) }.count
        return Double(count) / Double(retrieved.count)
    }

    private func abstentionAccuracy(
        expectedAbstain: Bool,
        retrieved: [MemoryRecord]
    ) -> Double {
        expectedAbstain == retrieved.isEmpty ? 1 : 0
    }

    private func promptTokenEstimate(query: String, memories: [MemoryRecord]) -> Int {
        let chars = query.count + memories.reduce(0) { $0 + $1.assertion.count + $1.canonicalKey.count }
        return max(1, Int(ceil(Double(chars) / 4.0)))
    }

    private func deletionPropagationMilliseconds(
        scenario: MemoryEvaluationScenario,
        retrieved: [MemoryRecord],
        start: UInt64
    ) -> Double {
        guard !scenario.expectedDeletedMemoryIDs.isEmpty else { return 0 }
        let deletedSet = Set(scenario.expectedDeletedMemoryIDs)
        let deletedStillRetrieved = retrieved.contains { deletedSet.contains($0.id) }
        let end = DispatchTime.now().uptimeNanoseconds
        return deletedStillRetrieved ? elapsedMilliseconds(start: start, end: end) : 0
    }

    private func lexicalScore(query: String, memory: MemoryRecord) -> Double {
        MemoryTextFeatures.lexicalOverlap(query: query, memory: memory)
    }

    private func f1(precision: Double, recall: Double) -> Double {
        guard precision + recall > 0 else { return 0 }
        return 2 * precision * recall / (precision + recall)
    }

    private func mutationKey(_ mutation: MemoryMutation) -> String {
        "\(mutation.operation.rawValue)|\(mutationIdentity(mutation))"
    }

    private func mutationIdentity(_ mutation: MemoryMutation) -> String {
        mutation.proposedMemory?.canonicalKey ?? mutation.targetMemoryID?.uuidString ?? "none"
    }

    private func elapsedMilliseconds(start: UInt64, end: UInt64) -> Double {
        Double(end - start) / 1_000_000.0
    }

    private func format(_ value: Double) -> String {
        String(format: "%.6f", value)
    }
}
