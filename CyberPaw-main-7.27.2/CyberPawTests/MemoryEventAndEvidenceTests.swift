import XCTest
@testable import CyberPaw

@MainActor
final class MemoryEventAndEvidenceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    func testMemoryEventUsesStableIDAndLightweightConversationPayload() {
        let sourceID = UUID(uuidString: "00000000-0000-0000-0000-000000000111")!
        let text = "I prefer short morning planning because it keeps me calm."
        let first = MemoryEvent(
            kind: .conversationMessage,
            sourceType: .conversationMessage,
            sourceObjectID: sourceID,
            occurredAt: now,
            payload: .conversationMessage(
                role: ChatRole.user.rawValue,
                textSnippet: MemoryEventSensitivityClassifier.snippet(text, limit: 24),
                characterCount: text.count
            ),
            sensitivity: MemoryEventSensitivityClassifier.classifyConversationText(text)
        )
        let second = MemoryEvent(
            kind: .conversationMessage,
            sourceType: .conversationMessage,
            sourceObjectID: sourceID,
            occurredAt: now,
            payload: first.payload,
            sensitivity: .low
        )

        XCTAssertEqual(first.id, second.id)
        XCTAssertEqual(first.sourceReference.sourceID, first.id)
        if case let .conversationMessage(_, snippet, count) = first.payload {
            XCTAssertEqual(snippet, "I prefer short morning p")
            XCTAssertEqual(count, text.count)
        } else {
            XCTFail("Expected conversation payload.")
        }
    }

    func testTaskRepositoryEmitsCreationDeadlineAndCompletionEvents() async throws {
        let storage = makeStorage()
        let eventRepository = LocalMemoryEventRepository(storage: storage)
        let repository = LocalTaskRepository(
            storage: storage,
            memoryEventRepository: eventRepository
        )
        let taskID = UUID(uuidString: "00000000-0000-0000-0000-000000000222")!
        let task = TaskItem(
            id: taskID,
            title: "Write project outline",
            description: "Keep it concise.",
            deadline: now.addingTimeInterval(86_400),
            priority: .high,
            createdAt: now,
            updatedAt: now
        )

        try await repository.saveTask(task)
        var updated = task
        updated.deadline = now.addingTimeInterval(172_800)
        updated.updatedAt = now.addingTimeInterval(60)
        try await repository.saveTask(updated)
        updated.isCompleted = true
        updated.updatedAt = now.addingTimeInterval(120)
        try await repository.saveTask(updated)

        let events = try await eventRepository.fetchEvents(
            sourceType: .task,
            sourceObjectID: taskID
        )
        XCTAssertEqual(events.map(\.kind), [.taskCreated, .taskDeadlineChanged, .taskCompleted])
        XCTAssertTrue(events.allSatisfy { $0.sensitivity == .low })
    }

    func testFocusAndRewardRepositoriesEmitEvidenceEvents() async throws {
        let storage = makeStorage()
        let eventRepository = LocalMemoryEventRepository(storage: storage)
        let focusRepository = LocalFocusSessionRepository(
            storage: storage,
            memoryEventRepository: eventRepository
        )
        let rewardRepository = LocalRewardRepository(
            storage: storage,
            memoryEventRepository: eventRepository
        )
        let focusID = UUID(uuidString: "00000000-0000-0000-0000-000000000333")!
        let taskID = UUID(uuidString: "00000000-0000-0000-0000-000000000334")!

        try await focusRepository.saveCompletedSession(
            CompletedFocusSession(
                id: focusID,
                taskId: taskID,
                startTime: now.addingTimeInterval(-1_500),
                endTime: now,
                durationSeconds: 1_500,
                wasCompleted: true
            )
        )
        for offset in 0..<5 {
            _ = try await rewardRepository.recordTaskCompletion(
                taskId: UUID(),
                completedAt: now.addingTimeInterval(Double(offset))
            )
        }

        let focusEvents = try await eventRepository.fetchEvents(
            sourceType: .focusSession,
            sourceObjectID: focusID
        )
        let rewardEvents = try await eventRepository.fetchEvents(limit: nil)
            .filter { $0.sourceType == .rewardEvent }

        XCTAssertEqual(focusEvents.map(\.kind), [.focusSessionCompleted])
        XCTAssertTrue(rewardEvents.contains { $0.kind == .rewardStateChanged })
        XCTAssertTrue(rewardEvents.contains { $0.kind == .rewardMilestone })
    }

    func testMemoryRepositoryEmitsProfileConfirmationEvents() async throws {
        let storage = makeStorage()
        let eventRepository = LocalMemoryEventRepository(storage: storage)
        let repository = LocalMemoryRepository(
            storage: storage,
            memoryEventRepository: eventRepository,
            now: { self.now }
        )
        let memory = MemoryRecord(
            kind: .preference,
            canonicalKey: "preferred_focus_duration",
            assertion: "User prefers short focus sessions.",
            createdAt: now,
            confidence: 0.7,
            importance: 0.6,
            status: .candidate
        )

        try await repository.saveMemory(memory)
        _ = try await repository.confirmMemory(id: memory.id)

        let events = try await eventRepository.fetchEvents(
            sourceType: .memoryProfile,
            sourceObjectID: memory.id
        )
        XCTAssertEqual(events.map(\.kind), [.memoryProfileConfirmed])
        XCTAssertEqual(events.first?.sourceReference.sourceID, events.first?.id)
    }

    func testAggregatorCreatesCandidateMemoriesWithTransparentScores() {
        let taskID = UUID(uuidString: "00000000-0000-0000-0000-000000000444")!
        let focusID = UUID(uuidString: "00000000-0000-0000-0000-000000000445")!
        let aggregator = MemoryEvidenceAggregator()
        let events = [
            MemoryEvent(
                kind: .taskCompleted,
                sourceType: .task,
                sourceObjectID: taskID,
                occurredAt: now.addingTimeInterval(-60),
                payload: .taskSnapshot(
                    title: "Ship memory tests",
                    descriptionSnippet: nil,
                    deadline: now,
                    priority: .urgent,
                    isCompleted: true
                )
            ),
            MemoryEvent(
                kind: .focusSessionCompleted,
                sourceType: .focusSession,
                sourceObjectID: focusID,
                occurredAt: now,
                payload: .focusOutcome(
                    taskID: taskID,
                    durationSeconds: 1_500,
                    wasCompleted: true
                )
            ),
            MemoryEvent(
                kind: .conversationMessage,
                sourceType: .conversationMessage,
                sourceObjectID: UUID(),
                occurredAt: now,
                payload: .conversationMessage(
                    role: ChatRole.user.rawValue,
                    textSnippet: "I like short focus blocks.",
                    characterCount: 26
                )
            )
        ]

        let results = aggregator.aggregate(events: events, now: now)

        XCTAssertEqual(results.count, 3)
        XCTAssertTrue(results.allSatisfy { $0.memory.status == .candidate })
        XCTAssertTrue(results.allSatisfy { !$0.memory.userVerified })
        XCTAssertTrue(results.allSatisfy { !$0.memory.evidence.isEmpty })
        XCTAssertTrue(results.allSatisfy { $0.scoreComponents.weightedScore == $0.memory.confidence })
        XCTAssertTrue(results.contains { $0.memory.relatedTaskID == taskID })
    }

    func testUserConfirmationAggregatesWithHigherPrecedenceThanBehavioralEvidence() {
        let memoryID = UUID(uuidString: "00000000-0000-0000-0000-000000000555")!
        let event = MemoryEvent(
            kind: .memoryProfileConfirmed,
            sourceType: .memoryProfile,
            sourceObjectID: memoryID,
            occurredAt: now,
            payload: .memoryProfile(
                memoryID: memoryID,
                kind: .preference,
                canonicalKey: "preferred_focus_duration"
            )
        )

        let result = MemoryEvidenceAggregator().aggregate(events: [event], now: now)

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].memory.status, .active)
        XCTAssertTrue(result[0].memory.userVerified)
        XCTAssertEqual(result[0].memory.importance, 0.9)
        XCTAssertEqual(result[0].memory.evidence.first?.type, .userVerification)
    }

    private func makeStorage() -> FileStorageStore {
        let baseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("CyberPawMemoryEventTests-\(UUID().uuidString)")
        addTeardownBlock {
            try? FileManager.default.removeItem(at: baseURL)
        }
        return FileStorageStore(directoryURL: baseURL)
    }
}
