import Foundation

final class BackendPetCompanionService: PetCompanionService {
    private let endpointURL: URL
    private let session: URLSession
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let timeout: TimeInterval
    private let configuration: BackendClientConfiguration?

    private struct StickerCatalogDTO: Decodable {
        var id: String
        var label: String
        var alt: String
        var emotion: String
        var assetURL: String

        enum CodingKeys: String, CodingKey {
            case id, label, alt, emotion
            case assetURL = "asset_url"
        }
    }

    init(
        baseURL: URL,
        session: URLSession = .shared,
        timeout: TimeInterval = 20,
        configuration: BackendClientConfiguration? = nil
    ) {
        self.endpointURL = baseURL.appendingPathComponent("v1/companion/respond")
        self.session = session
        self.encoder = JSONEncoder()
        self.encoder.dateEncodingStrategy = .iso8601
        self.decoder = JSONDecoder()
        self.decoder.dateDecodingStrategy = .iso8601
        self.timeout = timeout
        self.configuration = configuration
    }

    convenience init(
        configuration: BackendClientConfiguration,
        session: URLSession = .shared,
        timeout: TimeInterval = 20
    ) {
        self.init(
            baseURL: configuration.baseURL,
            session: session,
            timeout: timeout,
            configuration: configuration
        )
    }

    func generatePetResponse(
        userMessage: String,
        taskContext: TaskContext,
        memoryContext: MemoryContext
    ) async throws -> PetResponse {
        let request = CompanionMemoryRequest(
            userID: nil,
            sessionID: nil,
            userMessage: userMessage,
            recentTurns: [],
            taskContext: taskContext,
            focusContext: .empty,
            memoryContext: MemoryContextEnvelope(
                memories: [],
                retrievalGeneratedAt: Date(),
                estimatedTokenBudget: 0
            ),
            currentTimestamp: Date(),
            localeIdentifier: Locale.current.identifier
        )
        return try await generateCompanionResponse(request: request)
    }

    func generateCompanionResponse(
        request companionRequest: CompanionMemoryRequest
    ) async throws -> PetResponse {
        try Task.checkCancellation()

        var urlRequest = URLRequest(url: endpointURL)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = timeout
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        configuration?.applyHeaders(to: &urlRequest)
        urlRequest.httpBody = try encoder.encode(companionRequest)

        do {
            let (data, response) = try await session.data(for: urlRequest)
            try Task.checkCancellation()
            guard let httpResponse = response as? HTTPURLResponse else {
                throw CompanionBackendError.nonHTTPResponse
            }
            guard (200..<300).contains(httpResponse.statusCode) else {
                throw CompanionBackendError.badStatusCode(httpResponse.statusCode)
            }
            let dto = try decoder.decode(CompanionBackendResponseDTO.self, from: data)
            return PetResponse(
                message: dto.message,
                suggestedPetState: dto.suggestedPetState,
                sections: dto.sections ?? [],
                turn: dto.turn ?? CompanionTurnDTO(isComplete: true, reason: "legacy_response", pendingMessage: ""),
                sticker: dto.sticker
            )
        } catch is CancellationError {
            throw CompanionBackendError.cancelled
        } catch let error as CompanionBackendError {
            throw error
        } catch let error as DecodingError {
            throw CompanionBackendError.decoding(String(describing: error))
        } catch {
            throw CompanionBackendError.transport(error.localizedDescription)
        }
    }

    func fetchStickers() async throws -> [CompanionStickerDTO] {
        let url = endpointURL.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("stickers")
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        configuration?.applyHeaders(to: &request)
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode) else {
            throw CompanionBackendError.nonHTTPResponse
        }
        return try decoder.decode([StickerCatalogDTO].self, from: data).map {
            CompanionStickerDTO(
                id: $0.id,
                label: $0.label,
                alt: $0.alt,
                emotion: $0.emotion,
                assetURL: $0.assetURL
            )
        }
    }
}
