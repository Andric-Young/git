import XCTest
@testable import CyberPaw

@MainActor
final class MemoryExtractionServiceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_783_421_605)

    override func tearDown() {
        super.tearDown()
        MemoryExtractionURLProtocol.handler = nil
    }

    func testSampleBackendFixturesDecodeAndMaterializeMutation() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let request = try decoder.decode(
            MemoryExtractionRequestDTO.self,
            from: fixtureData(named: "sample-memory-extract-request")
        )
        let response = try decoder.decode(
            MemoryExtractionResponseDTO.self,
            from: fixtureData(named: "sample-memory-extract-response")
        )

        let mutations = try MemoryExtractionContract.makeMutations(
            from: response,
            request: request
        )

        XCTAssertEqual(mutations.count, 1)
        XCTAssertEqual(mutations[0].operation, .append)
        XCTAssertEqual(mutations[0].proposedMemory?.canonicalKey, "preferred_planning_style")
        XCTAssertEqual(mutations[0].proposedMemory?.confidence, 0.74)
        XCTAssertEqual(mutations[0].evidence.first?.source.sourceID, request.events[0].id)
    }

    func testContractRejectsUnsupportedOperationsUnknownEvidenceAndImpossibleDates() throws {
        let event = makeEvent(id: UUID(uuidString: "00000000-0000-0000-0000-000000000101")!)
        let request = MemoryExtractionRequestDTO(
            events: [event],
            conflictingMemories: [],
            currentTimestamp: now,
            localeIdentifier: "en_US"
        )

        XCTAssertThrowsError(
            try MemoryExtractionContract.makeMutations(
                from: MemoryExtractionResponseDTO(
                    proposedMutations: [
                        ProposedMemoryMutationDTO(operation: "UPSERT", evidenceIDs: [event.id])
                    ]
                ),
                request: request
            )
        ) { error in
            XCTAssertEqual(error as? MemoryExtractionError, .unsupportedOperation("UPSERT"))
        }

        let unknownEvidenceID = UUID(uuidString: "00000000-0000-0000-0000-000000000999")!
        XCTAssertThrowsError(
            try MemoryExtractionContract.makeMutations(
                from: MemoryExtractionResponseDTO(
                    proposedMutations: [
                        makeAppendDTO(evidenceIDs: [unknownEvidenceID])
                    ]
                ),
                request: request
            )
        ) { error in
            XCTAssertEqual(error as? MemoryExtractionError, .unknownEvidenceID(unknownEvidenceID))
        }

        XCTAssertThrowsError(
            try MemoryExtractionContract.makeMutations(
                from: MemoryExtractionResponseDTO(
                    proposedMutations: [
                        makeAppendDTO(
                            evidenceIDs: [event.id],
                            validFrom: now,
                            validUntil: now
                        )
                    ]
                ),
                request: request
            )
        ) { error in
            XCTAssertEqual(error as? MemoryExtractionError, .impossibleValidityDates)
        }
    }

    func testBackendServicePostsRequestAndDecodesResponse() async throws {
        let event = makeEvent()
        let request = MemoryExtractionRequestDTO(
            events: [event],
            conflictingMemories: [],
            currentTimestamp: now,
            localeIdentifier: "en_US"
        )
        let response = MemoryExtractionResponseDTO(
            proposedMutations: [
                makeAppendDTO(evidenceIDs: [event.id])
            ]
        )
        let responseData = try makeEncoder().encode(response)
        MemoryExtractionURLProtocol.handler = { urlRequest in
            XCTAssertEqual(urlRequest.httpMethod, "POST")
            XCTAssertEqual(urlRequest.url?.path, "/v1/memory/extract")
            XCTAssertEqual(urlRequest.value(forHTTPHeaderField: "Content-Type"), "application/json")
            XCTAssertEqual(urlRequest.value(forHTTPHeaderField: "Accept"), "application/json")
            return (
                HTTPURLResponse(
                    url: urlRequest.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!,
                responseData
            )
        }

        let service = BackendMemoryExtractionService(
            baseURL: URL(string: "https://cyberpaw.example")!,
            session: makeURLSession()
        )
        let decoded = try await service.extract(request: request)

        XCTAssertEqual(decoded, response)
    }

    func testBackendServiceAddsAuthenticationHeadersWhenConfigured() async throws {
        let userID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let configuration = BackendClientConfiguration(
            baseURL: URL(string: "https://cyberpaw.example")!,
            userID: userID,
            bearerToken: "test-token"
        )
        let request = MemoryExtractionRequestDTO(
            userID: userID,
            events: [makeEvent()],
            conflictingMemories: [],
            currentTimestamp: now,
            localeIdentifier: "en_US"
        )
        MemoryExtractionURLProtocol.handler = { urlRequest in
            XCTAssertEqual(
                urlRequest.value(forHTTPHeaderField: "X-CyberPaw-User-ID"),
                userID.uuidString.lowercased()
            )
            XCTAssertEqual(
                urlRequest.value(forHTTPHeaderField: "Authorization"),
                "Bearer test-token"
            )
            return (
                HTTPURLResponse(
                    url: urlRequest.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!,
                try self.makeEncoder().encode(MemoryExtractionResponseDTO(proposedMutations: []))
            )
        }

        let service = BackendMemoryExtractionService(
            configuration: configuration,
            session: makeURLSession()
        )

        _ = try await service.extract(request: request)
    }

    func testBackendEmbeddingServicePostsTextAndDecodesEmbedding() async throws {
        let userID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let configuration = BackendClientConfiguration(
            baseURL: URL(string: "https://cyberpaw.example")!,
            userID: userID,
            bearerToken: "test-token"
        )
        MemoryExtractionURLProtocol.handler = { urlRequest in
            XCTAssertEqual(urlRequest.httpMethod, "POST")
            XCTAssertEqual(urlRequest.url?.path, "/v1/embeddings")
            XCTAssertEqual(
                urlRequest.value(forHTTPHeaderField: "X-CyberPaw-User-ID"),
                userID.uuidString.lowercased()
            )
            return (
                HTTPURLResponse(
                    url: urlRequest.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!,
                Data(#"{"embedding":[0.1,0.2,0.3],"model":"test"}"#.utf8)
            )
        }

        let service = BackendEmbeddingService(
            configuration: configuration,
            session: makeURLSession()
        )
        let embedding = try await service.embedding(for: "short focus")

        XCTAssertEqual(embedding, [0.1, 0.2, 0.3])
    }

    func testBackendServiceReportsHTTPAndDecodingFailures() async throws {
        let request = MemoryExtractionRequestDTO(
            events: [makeEvent()],
            conflictingMemories: [],
            currentTimestamp: now,
            localeIdentifier: "en_US"
        )
        MemoryExtractionURLProtocol.handler = { urlRequest in
            (
                HTTPURLResponse(
                    url: urlRequest.url!,
                    statusCode: 503,
                    httpVersion: nil,
                    headerFields: nil
                )!,
                Data()
            )
        }
        let statusService = BackendMemoryExtractionService(
            baseURL: URL(string: "https://cyberpaw.example")!,
            session: makeURLSession()
        )
        do {
            _ = try await statusService.extract(request: request)
            XCTFail("Expected bad status code.")
        } catch {
            XCTAssertEqual(error as? MemoryExtractionError, .badStatusCode(503))
        }

        MemoryExtractionURLProtocol.handler = { urlRequest in
            (
                HTTPURLResponse(
                    url: urlRequest.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!,
                Data("{".utf8)
            )
        }
        let decodingService = BackendMemoryExtractionService(
            baseURL: URL(string: "https://cyberpaw.example")!,
            session: makeURLSession()
        )
        do {
            _ = try await decodingService.extract(request: request)
            XCTFail("Expected decoding error.")
        } catch let error as MemoryExtractionError {
            if case .decoding = error {
                return
            }
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testCoordinatorAppliesValidatedAppendThroughMutationManager() async throws {
        let storage = makeStorage()
        let eventRepository = LocalMemoryEventRepository(storage: storage)
        let repository = LocalMemoryRepository(storage: storage, now: { self.now })
        let manager = MemoryMutationManager(repository: repository, now: { self.now })
        let event = makeEvent()
        try await eventRepository.saveEvent(event)
        let response = MemoryExtractionResponseDTO(
            proposedMutations: [
                makeAppendDTO(
                    canonicalKey: "prefers_short_planning",
                    evidenceIDs: [event.id]
                )
            ]
        )
        let coordinator = MemoryExtractionCoordinator(
            repository: repository,
            eventRepository: eventRepository,
            extractionService: MockMemoryExtractionService(response: response),
            mutationManager: manager,
            now: { self.now },
            locale: { Locale(identifier: "en_US") }
        )

        let results = try await coordinator.extractAndApplyRecentEvents(limit: 10)
        let profile = try await repository.fetchProfile(category: .preference, status: .candidate)

        XCTAssertEqual(results.count, 1)
        if case .applied = results[0].outcome {
            XCTAssertEqual(profile.count, 1)
            XCTAssertEqual(profile.first?.canonicalKey, "prefers_short_planning")
        } else {
            XCTFail("Expected applied outcome, got \(results[0].outcome)")
        }
    }

    func testCoordinatorDoesNotAllowAutomatedOverrideOfUserVerifiedMemory() async throws {
        let storage = makeStorage()
        let eventRepository = LocalMemoryEventRepository(storage: storage)
        let repository = LocalMemoryRepository(storage: storage, now: { self.now })
        let manager = MemoryMutationManager(repository: repository, now: { self.now })
        let event = makeEvent()
        try await eventRepository.saveEvent(event)
        let verified = MemoryRecord(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000301")!,
            kind: .preference,
            canonicalKey: "preferred_focus_duration",
            assertion: "User prefers 25-minute sessions.",
            createdAt: now.addingTimeInterval(-60),
            confidence: 1,
            importance: 1,
            status: .active,
            userVerified: true
        )
        try await repository.saveMemory(verified)
        let response = MemoryExtractionResponseDTO(
            proposedMutations: [
                makeAppendDTO(
                    operation: "REPLACE",
                    targetMemoryID: verified.id,
                    canonicalKey: verified.canonicalKey,
                    assertion: "User prefers 90-minute sessions.",
                    evidenceIDs: [event.id],
                    supersededMemoryID: verified.id
                )
            ]
        )
        let coordinator = MemoryExtractionCoordinator(
            repository: repository,
            eventRepository: eventRepository,
            extractionService: MockMemoryExtractionService(response: response),
            mutationManager: manager,
            now: { self.now },
            locale: { Locale(identifier: "en_US") }
        )

        let results = try await coordinator.extractAndApplyRecentEvents(limit: 10)
        let stored = try await repository.fetchMemory(id: verified.id)
        let active = try await repository.fetchProfile(category: .preference, status: .active)

        XCTAssertEqual(
            results.first?.outcome,
            .reviewRequired(
                memoryID: verified.id,
                reason: .userVerifiedMemoryRequiresApproval
            )
        )
        XCTAssertEqual(stored?.assertion, verified.assertion)
        XCTAssertEqual(active.map(\.id), [verified.id])
    }

    func testMockExtractionServiceSupportsCancellation() async throws {
        let service = MockMemoryExtractionService(
            response: MemoryExtractionResponseDTO(proposedMutations: []),
            delayNanoseconds: 2_000_000_000
        )
        let request = MemoryExtractionRequestDTO(
            events: [makeEvent()],
            conflictingMemories: [],
            currentTimestamp: now,
            localeIdentifier: "en_US"
        )

        let task = Task {
            try await service.extract(request: request)
        }
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("Expected cancellation.")
        } catch is CancellationError {
            return
        }
    }

    private func makeAppendDTO(
        operation: String = "APPEND",
        targetMemoryID: UUID? = nil,
        canonicalKey: String = "preferred_focus_duration",
        assertion: String = "User prefers short focus sessions.",
        confidence: Double = 0.8,
        evidenceIDs: [UUID],
        validFrom: Date? = nil,
        validUntil: Date? = nil,
        supersededMemoryID: UUID? = nil
    ) -> ProposedMemoryMutationDTO {
        ProposedMemoryMutationDTO(
            operation: operation,
            targetMemoryID: targetMemoryID,
            canonicalKey: canonicalKey,
            kind: "preference",
            assertion: assertion,
            confidence: confidence,
            validFrom: validFrom,
            validUntil: validUntil,
            evidenceIDs: evidenceIDs,
            supersededMemoryID: supersededMemoryID,
            sensitivity: "low",
            rationale: "test"
        )
    }

    private func makeEvent(id: UUID = UUID()) -> MemoryEvent {
        MemoryEvent(
            id: id,
            kind: .conversationMessage,
            sourceType: .conversationMessage,
            sourceObjectID: UUID(),
            occurredAt: now,
            payload: .conversationMessage(
                role: ChatRole.user.rawValue,
                textSnippet: "I prefer short focus sessions.",
                characterCount: 30
            ),
            sensitivity: .low
        )
    }

    private func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private func fixtureData(named name: String) throws -> Data {
        let testRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
        let url = testRoot
            .appendingPathComponent("Fixtures")
            .appendingPathComponent("\(name).json")
        return try Data(contentsOf: url)
    }

    private func makeURLSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MemoryExtractionURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    private func makeStorage() -> FileStorageStore {
        let baseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("CyberPawMemoryExtractionTests-\(UUID().uuidString)")
        addTeardownBlock {
            try? FileManager.default.removeItem(at: baseURL)
        }
        return FileStorageStore(directoryURL: baseURL)
    }
}

private final class MemoryExtractionURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(
                self,
                didFailWithError: MemoryExtractionError.transport("Missing test handler")
            )
            return
        }

        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
