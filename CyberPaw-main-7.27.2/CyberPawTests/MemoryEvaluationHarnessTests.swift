import XCTest
@testable import CyberPaw

final class MemoryEvaluationHarnessTests: XCTestCase {
    func testDeterministicFixturesCoverPrompt10ScenarioTypesAndBaselines() throws {
        let scenarios = MemoryEvaluationFixtures.cyberPawMemEvalScenarios()
        let kinds = Set(scenarios.map(\.kind))

        XCTAssertEqual(kinds, Set(MemoryEvaluationScenarioKind.allCases))

        let harness = MemoryEvaluationHarness(
            now: { Date(timeIntervalSince1970: 1_785_100_000) }
        )
        let result = harness.run(scenarios: scenarios, k: 3)

        XCTAssertEqual(
            result.cases.count,
            scenarios.count * MemoryEvaluationBaseline.allCases.count
        )
        XCTAssertEqual(Set(result.cases.map(\.baseline)), Set(MemoryEvaluationBaseline.allCases))
    }

    func testCompleteCyberPawMemOutperformsNoMemoryOnRecallForRelevantFixtures() throws {
        let scenarios = MemoryEvaluationFixtures.cyberPawMemEvalScenarios()
            .filter { !$0.relevantMemoryIDs.isEmpty }
        let harness = MemoryEvaluationHarness(
            now: { Date(timeIntervalSince1970: 1_785_100_000) }
        )
        let result = harness.run(
            scenarios: scenarios,
            baselines: [.b0NoCrossSessionMemory, .b4CompleteCyberPawMem],
            k: 3
        )

        let b0Recall = averageRecall(result, baseline: .b0NoCrossSessionMemory)
        let b4Recall = averageRecall(result, baseline: .b4CompleteCyberPawMem)

        XCTAssertEqual(b0Recall, 0)
        XCTAssertGreaterThan(b4Recall, b0Recall)
    }

    func testDeletedMemoriesAndAbstentionAreMeasured() throws {
        let scenario = try XCTUnwrap(
            MemoryEvaluationFixtures.cyberPawMemEvalScenarios()
                .first { $0.kind == .deletedMemoryRecall }
        )
        let harness = MemoryEvaluationHarness(
            now: { Date(timeIntervalSince1970: 1_785_100_000) }
        )
        let result = harness.run(
            scenarios: [scenario],
            baselines: [.b0NoCrossSessionMemory, .b4CompleteCyberPawMem],
            k: 3
        )

        for item in result.cases {
            XCTAssertEqual(item.metrics.abstentionAccuracy, 1)
            XCTAssertEqual(item.metrics.falseMemoryRate, 0)
            XCTAssertEqual(item.metrics.deletionPropagationMilliseconds, 0)
        }
    }

    func testJSONAndCSVExportsAreMachineReadable() throws {
        let scenarios = Array(MemoryEvaluationFixtures.cyberPawMemEvalScenarios().prefix(2))
        let harness = MemoryEvaluationHarness(
            now: { Date(timeIntervalSince1970: 1_785_100_000) }
        )
        let result = harness.run(
            scenarios: scenarios,
            baselines: [.b0NoCrossSessionMemory, .b4CompleteCyberPawMem],
            k: 3
        )

        let json = try harness.jsonData(for: result)
        let decoded = try JSONDecoder.cyberPawEvaluation.decode(
            MemoryEvaluationRunResult.self,
            from: json
        )
        XCTAssertEqual(decoded.cases.count, result.cases.count)

        let csv = harness.csvString(for: result)
        XCTAssertTrue(csv.contains("scenario_id,scenario_kind,baseline"))
        XCTAssertTrue(csv.contains("provenance_coverage"))
        XCTAssertTrue(csv.contains("B4"))
        XCTAssertEqual(csv.split(separator: "\n").count, result.cases.count + 1)
    }

    func testExtractionMetricsUseDeterministicFixtureMutations() throws {
        let scenario = try XCTUnwrap(
            MemoryEvaluationFixtures.cyberPawMemEvalScenarios()
                .first { $0.kind == .preferenceExtraction }
        )
        let harness = MemoryEvaluationHarness(
            now: { Date(timeIntervalSince1970: 1_785_100_000) }
        )
        let result = harness.run(
            scenarios: [scenario],
            baselines: [.b0NoCrossSessionMemory, .b4CompleteCyberPawMem],
            k: 3
        )

        let b0 = try XCTUnwrap(result.cases.first { $0.baseline == .b0NoCrossSessionMemory })
        let b4 = try XCTUnwrap(result.cases.first { $0.baseline == .b4CompleteCyberPawMem })

        XCTAssertEqual(b0.metrics.extractionRecall, 0)
        XCTAssertEqual(b4.metrics.extractionPrecision, 1)
        XCTAssertEqual(b4.metrics.extractionRecall, 1)
        XCTAssertEqual(b4.metrics.mutationOperationAccuracy, 1)
    }

    func testDialogueOnlyBaselineDoesNotUseCrossFeatureEvidence() throws {
        let scenario = try XCTUnwrap(
            MemoryEvaluationFixtures.cyberPawMemEvalScenarios()
                .first { $0.kind == .crossFeatureEvidence }
        )
        let harness = MemoryEvaluationHarness(
            now: { Date(timeIntervalSince1970: 1_785_100_000) }
        )
        let result = harness.run(
            scenarios: [scenario],
            baselines: [
                .b2DialogueOnlySemanticRetrieval,
                .b4CompleteCyberPawMem
            ],
            k: 3
        )

        let b2 = try XCTUnwrap(result.cases.first { $0.baseline == .b2DialogueOnlySemanticRetrieval })
        let b4 = try XCTUnwrap(result.cases.first { $0.baseline == .b4CompleteCyberPawMem })

        XCTAssertEqual(b2.metrics.recallAtK, 0)
        XCTAssertEqual(b2.metrics.provenanceCoverage, 0)
        XCTAssertEqual(b4.metrics.recallAtK, 1)
        XCTAssertEqual(b4.metrics.provenanceCoverage, 1)
    }

    private func averageRecall(
        _ result: MemoryEvaluationRunResult,
        baseline: MemoryEvaluationBaseline
    ) -> Double {
        let items = result.cases.filter { $0.baseline == baseline }
        guard !items.isEmpty else { return 0 }
        return items.reduce(0) { $0 + $1.metrics.recallAtK } / Double(items.count)
    }
}

private extension JSONDecoder {
    static var cyberPawEvaluation: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
