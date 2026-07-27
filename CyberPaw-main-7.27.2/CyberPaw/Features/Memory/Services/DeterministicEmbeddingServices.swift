import Foundation

nonisolated struct DeterministicEmbeddingService: EmbeddingService {
    private let dimensions: Int

    init(dimensions: Int = 16) {
        self.dimensions = max(1, dimensions)
    }

    func embedding(for text: String) async throws -> [Double] {
        var vector = Array(repeating: 0.0, count: dimensions)
        for token in MemoryTextFeatures.tokens(in: text) {
            let index = Int(MemoryTextFeatures.stableHash(token) % UInt64(dimensions))
            vector[index] += 1
        }
        return MemoryVectorMath.normalized(vector)
    }
}

actor InMemoryEmbeddingIndex: EmbeddingIndex {
    private var vectors: [UUID: [Double]]

    init(vectors: [UUID: [Double]] = [:]) {
        self.vectors = vectors
    }

    func setEmbedding(_ embedding: [Double], for memoryID: UUID) {
        vectors[memoryID] = MemoryVectorMath.normalized(embedding)
    }

    func similarity(for memoryID: UUID, queryEmbedding: [Double]) async throws -> Double? {
        guard let vector = vectors[memoryID] else { return nil }
        return MemoryVectorMath.cosineSimilarity(
            lhs: vector,
            rhs: MemoryVectorMath.normalized(queryEmbedding)
        )
    }

    func deleteEmbeddings(for memoryIDs: [UUID]) async throws -> MemoryEmbeddingDeletionResult {
        let uniqueIDs = Array(Set(memoryIDs)).sorted { $0.uuidString < $1.uuidString }
        var deleted: [UUID] = []
        var missing: [UUID] = []
        for id in uniqueIDs {
            if vectors.removeValue(forKey: id) == nil {
                missing.append(id)
            } else {
                deleted.append(id)
            }
        }
        return MemoryEmbeddingDeletionResult(
            requestedMemoryIDs: uniqueIDs,
            deletedMemoryIDs: deleted,
            missingMemoryIDs: missing
        )
    }
}

nonisolated struct BackendEmbeddingService: EmbeddingService {
    private struct RequestDTO: Codable {
        var userID: UUID?
        var text: String
    }

    private struct ResponseDTO: Codable {
        var embedding: [Double]
        var model: String
    }

    private let endpointURL: URL
    private let session: URLSession
    private let configuration: BackendClientConfiguration?

    init(
        baseURL: URL,
        session: URLSession = .shared,
        configuration: BackendClientConfiguration? = nil
    ) {
        self.endpointURL = baseURL.appendingPathComponent("v1/embeddings")
        self.session = session
        self.configuration = configuration
    }

    init(
        configuration: BackendClientConfiguration,
        session: URLSession = .shared
    ) {
        self.init(
            baseURL: configuration.baseURL,
            session: session,
            configuration: configuration
        )
    }

    func embedding(for text: String) async throws -> [Double] {
        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        configuration?.applyHeaders(to: &request)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        request.httpBody = try encoder.encode(
            RequestDTO(userID: configuration?.userID, text: text)
        )

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw MemoryExtractionError.nonHTTPResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw MemoryExtractionError.badStatusCode(httpResponse.statusCode)
        }

        let decoder = JSONDecoder()
        let dto = try decoder.decode(ResponseDTO.self, from: data)
        return dto.embedding
    }
}

nonisolated enum MemoryVectorMath {
    static func normalized(_ vector: [Double]) -> [Double] {
        let magnitude = sqrt(vector.reduce(0) { $0 + ($1 * $1) })
        guard magnitude > 0 else { return vector }
        return vector.map { $0 / magnitude }
    }

    static func cosineSimilarity(lhs: [Double], rhs: [Double]) -> Double {
        let count = min(lhs.count, rhs.count)
        guard count > 0 else { return 0 }
        let dot = (0..<count).reduce(0) { $0 + lhs[$1] * rhs[$1] }
        return MemoryValidation.clampedUnitInterval((dot + 1) / 2)
    }
}

nonisolated enum MemoryTextFeatures {
    static func tokens(in text: String) -> [String] {
        text.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }

    static func lexicalOverlap(query: String, memory: MemoryRecord) -> Double {
        let queryTokens = Set(tokens(in: query))
        guard !queryTokens.isEmpty else { return 0 }
        let memoryTokens = Set(tokens(in: "\(memory.canonicalKey) \(memory.assertion)"))
        guard !memoryTokens.isEmpty else { return 0 }
        let intersection = queryTokens.intersection(memoryTokens).count
        let union = queryTokens.union(memoryTokens).count
        return MemoryValidation.clampedUnitInterval(Double(intersection) / Double(max(1, union)))
    }

    static func duplicateSimilarity(_ lhs: MemoryRecord, _ rhs: MemoryRecord) -> Double {
        let lhsTokens = Set(tokens(in: "\(lhs.canonicalKey) \(lhs.assertion)"))
        let rhsTokens = Set(tokens(in: "\(rhs.canonicalKey) \(rhs.assertion)"))
        guard !lhsTokens.isEmpty, !rhsTokens.isEmpty else { return 0 }
        let overlap = lhsTokens.intersection(rhsTokens).count
        let smaller = min(lhsTokens.count, rhsTokens.count)
        return MemoryValidation.clampedUnitInterval(Double(overlap) / Double(max(1, smaller)))
    }

    static func stableHash(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return hash
    }
}
