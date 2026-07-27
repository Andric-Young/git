import Foundation
import CryptoKit

@MainActor
final class RemotePetGenerationService: PetGenerationService {
    nonisolated static let defaultPollingTimeout: TimeInterval = 15 * 60

    let supportsJobResumption = true

    private let baseURL: URL
    private let session: URLSession
    private let fileStore: PetAssetFileStore
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder
    private let pollingTimeout: TimeInterval
    private let pollingIntervalNanoseconds: UInt64

    init(
        baseURL: URL,
        session: URLSession = .shared,
        fileStore: PetAssetFileStore? = nil,
        pollingTimeout: TimeInterval = RemotePetGenerationService.defaultPollingTimeout,
        pollingIntervalNanoseconds: UInt64 = 1_000_000_000
    ) {
        self.baseURL = baseURL
        self.session = session
        self.fileStore = fileStore ?? PetAssetFileStore()
        self.pollingTimeout = pollingTimeout
        self.pollingIntervalNanoseconds = pollingIntervalNanoseconds
        self.decoder = JSONDecoder()
        self.decoder.dateDecodingStrategy = .iso8601
        self.encoder = JSONEncoder()
        self.encoder.dateEncodingStrategy = .iso8601
    }

    func createGeneration(request: PetGenerationRequest) async throws -> PetGenerationJob {
        let dto: RemoteGenerationJobDTO = try await send(
            path: "v1/pet-generations",
            method: "POST",
            body: request
        )
        return dto.clientJob(profileID: request.profileID)
    }

    func createRefinement(request: PetGenerationRequest) async throws -> PetGenerationJob {
        guard let previousVersion = request.previousVersion else {
            throw PetGenerationError.missingPreviousVersion
        }
        let escaped = previousVersion.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? previousVersion
        let dto: RemoteGenerationJobDTO = try await send(
            path: "v1/pet-generations/\(escaped)/refinements",
            method: "POST",
            body: request
        )
        return dto.clientJob(profileID: request.profileID)
    }

    func updates(for job: PetGenerationJob) -> AsyncThrowingStream<PetGenerationJob, Error> {
        AsyncThrowingStream { continuation in
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let deadline = Date().addingTimeInterval(pollingTimeout)
                    while Date() < deadline {
                        try Task.checkCancellation()
                        let dto: RemoteGenerationJobDTO = try await get(path: "v1/pet-generations/\(job.id)")
                        var clientJob = dto.clientJob(profileID: job.profileID)
                        if dto.status == .ready, let remoteManifest = dto.manifest {
                            let manifest = try await materialize(remoteManifest, profileID: job.profileID)
                            clientJob.manifest = manifest
                            clientJob.preview = manifest.thumbnail
                        }
                        continuation.yield(clientJob)
                        if dto.status == .ready || dto.status == .failed {
                            continuation.finish()
                            return
                        }
                        try await Task.sleep(nanoseconds: pollingIntervalNanoseconds)
                    }
                    throw RemoteGenerationError.timedOut(jobID: job.id)
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    func cancel(jobID: String) async {
        var request = URLRequest(url: endpoint("v1/pet-generations/\(jobID)"))
        request.httpMethod = "DELETE"
        _ = try? await session.data(for: request)
    }

    private func materialize(_ remote: RemoteManifestDTO, profileID: UUID) async throws -> PetAssetManifest {
        var assets: [PetMood: PetAssetDescriptor] = [:]
        for mood in PetMood.allCases {
            guard let remoteAsset = remote.assets[mood.rawValue], let url = URL(string: remoteAsset.url) else {
                throw PetAssetError.missingMood(mood)
            }
            let (data, response) = try await session.data(from: url)
            try validateHTTP(response)
            if let expected = remoteAsset.checksum {
                let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                guard actual.caseInsensitiveCompare(expected) == .orderedSame else {
                    throw RemoteGenerationError.checksumMismatch(mood)
                }
            }
            var descriptor = try fileStore.saveGIFData(
                data,
                profileID: profileID,
                version: remote.version,
                outputName: mood.rawValue
            )
            descriptor.checksum = remoteAsset.checksum
            assets[mood] = descriptor
        }
        guard let idle = assets[.idle] else { throw PetAssetError.missingMood(.idle) }
        let manifest = PetAssetManifest(
            version: remote.version,
            thumbnail: idle.source,
            assets: assets,
            sourcePrompt: remote.sourcePrompt,
            createdAt: remote.createdAt
        )
        try fileStore.validate(manifest: manifest)
        return manifest
    }

    private func get<Response: Decodable>(path: String) async throws -> Response {
        var request = URLRequest(url: endpoint(path))
        request.timeoutInterval = 20
        let (data, response) = try await session.data(for: request)
        try validateHTTP(response)
        return try decoder.decode(Response.self, from: data)
    }

    private func send<Body: Encodable, Response: Decodable>(path: String, method: String, body: Body) async throws -> Response {
        var request = URLRequest(url: endpoint(path))
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
        let (data, response) = try await session.data(for: request)
        try validateHTTP(response)
        return try decoder.decode(Response.self, from: data)
    }

    private func endpoint(_ path: String) -> URL {
        baseURL.appendingPathComponent(path)
    }

    private func validateHTTP(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw RemoteGenerationError.invalidResponse
        }
    }
}

private struct RemoteGenerationJobDTO: Decodable {
    var id: String
    var status: PetGenerationStatus
    var progress: Double
    var recoverableError: String?
    var manifest: RemoteManifestDTO?

    func clientJob(profileID: UUID) -> PetGenerationJob {
        PetGenerationJob(
            id: id,
            profileID: profileID,
            status: status,
            progress: progress,
            preview: nil,
            manifest: nil,
            recoverableError: recoverableError
        )
    }
}

private struct RemoteManifestDTO: Decodable {
    var version: String
    var assets: [String: RemoteAssetDTO]
    var sourcePrompt: String
    var createdAt: Date
}

private struct RemoteAssetDTO: Decodable {
    var url: String
    var checksum: String?
}

enum RemoteGenerationError: LocalizedError {
    case invalidResponse
    case timedOut(jobID: String)
    case checksumMismatch(PetMood)

    var errorDescription: String? {
        switch self {
        case .invalidResponse: return "The pet generation server returned an invalid response."
        case .timedOut:
            return "Checking paused after 15 minutes. The server job is still saved and can be checked again."
        case .checksumMismatch(let mood): return "The downloaded \(mood.rawValue) animation failed validation."
        }
    }
}
