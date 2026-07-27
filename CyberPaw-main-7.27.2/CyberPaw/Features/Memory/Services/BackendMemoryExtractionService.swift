import Foundation

nonisolated final class BackendMemoryExtractionService: MemoryExtractionService, @unchecked Sendable {
    private let endpointURL: URL
    private let session: URLSession
    private let timeout: TimeInterval
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let configuration: BackendClientConfiguration?

    init(
        baseURL: URL,
        session: URLSession = .shared,
        timeout: TimeInterval = 12,
        configuration: BackendClientConfiguration? = nil
    ) {
        self.endpointURL = baseURL.appendingPathComponent("v1/memory/extract")
        self.session = session
        self.timeout = timeout
        self.configuration = configuration

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    convenience init(
        configuration: BackendClientConfiguration,
        session: URLSession = .shared,
        timeout: TimeInterval = 12
    ) {
        self.init(
            baseURL: configuration.baseURL,
            session: session,
            timeout: timeout,
            configuration: configuration
        )
    }

    func extract(
        request: MemoryExtractionRequestDTO
    ) async throws -> MemoryExtractionResponseDTO {
        try Task.checkCancellation()

        var urlRequest = URLRequest(url: endpointURL)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = timeout
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        configuration?.applyHeaders(to: &urlRequest)
        urlRequest.httpBody = try encoder.encode(request)

        do {
            let (data, response) = try await session.data(for: urlRequest)
            try Task.checkCancellation()

            guard let httpResponse = response as? HTTPURLResponse else {
                throw MemoryExtractionError.nonHTTPResponse
            }
            guard (200..<300).contains(httpResponse.statusCode) else {
                throw MemoryExtractionError.badStatusCode(httpResponse.statusCode)
            }

            do {
                return try decoder.decode(MemoryExtractionResponseDTO.self, from: data)
            } catch {
                throw MemoryExtractionError.decoding(String(describing: error))
            }
        } catch is CancellationError {
            throw MemoryExtractionError.cancelled
        } catch let error as MemoryExtractionError {
            throw error
        } catch let error as URLError where error.code == .cancelled {
            throw MemoryExtractionError.cancelled
        } catch {
            throw MemoryExtractionError.transport(String(describing: error))
        }
    }
}
