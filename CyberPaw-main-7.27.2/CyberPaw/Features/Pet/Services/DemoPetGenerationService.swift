import Foundation

@MainActor
final class DemoPetGenerationService: PetGenerationService {
    private let fileStore: PetAssetFileStore
    private var requests: [String: PetGenerationRequest] = [:]
    private var cancelledJobs: Set<String> = []

    init(fileStore: PetAssetFileStore? = nil) {
        self.fileStore = fileStore ?? PetAssetFileStore()
    }

    func createGeneration(request: PetGenerationRequest) async throws -> PetGenerationJob {
        try validate(request)
        return makeJob(request: request)
    }

    func createRefinement(request: PetGenerationRequest) async throws -> PetGenerationJob {
        try validate(request)
        guard request.previousVersion != nil else {
            throw PetGenerationError.missingPreviousVersion
        }
        return makeJob(request: request)
    }

    func updates(for job: PetGenerationJob) -> AsyncThrowingStream<PetGenerationJob, Error> {
        AsyncThrowingStream { continuation in
            Task { @MainActor [weak self] in
                guard let self, let request = requests[job.id] else {
                    continuation.finish(throwing: PetGenerationError.unknownJob)
                    return
                }
                do {
                    for (status, progress) in [
                        (PetGenerationStatus.generating, 0.28),
                        (.animating, 0.58),
                        (.validating, 0.86)
                    ] {
                        try await Task.sleep(nanoseconds: 450_000_000)
                        try checkCancellation(job.id)
                        continuation.yield(PetGenerationJob(
                            id: job.id,
                            profileID: request.profileID,
                            status: status,
                            progress: progress,
                            preview: nil,
                            manifest: nil,
                            recoverableError: nil
                        ))
                    }

                    let manifest = try makeManifest(for: request)
                    try fileStore.validate(manifest: manifest)
                    continuation.yield(PetGenerationJob(
                        id: job.id,
                        profileID: request.profileID,
                        status: .ready,
                        progress: 1,
                        preview: manifest.thumbnail,
                        manifest: manifest,
                        recoverableError: nil
                    ))
                    requests.removeValue(forKey: job.id)
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.yield(PetGenerationJob(
                        id: job.id,
                        profileID: request.profileID,
                        status: .failed,
                        progress: job.progress,
                        preview: nil,
                        manifest: nil,
                        recoverableError: error.localizedDescription
                    ))
                    continuation.finish()
                }
            }
        }
    }

    func cancel(jobID: String) async {
        cancelledJobs.insert(jobID)
        requests.removeValue(forKey: jobID)
    }

    private func makeJob(request: PetGenerationRequest) -> PetGenerationJob {
        let id = UUID().uuidString
        requests[id] = request
        return PetGenerationJob(
            id: id,
            profileID: request.profileID,
            status: .queued,
            progress: 0.05,
            preview: nil,
            manifest: nil,
            recoverableError: nil
        )
    }

    private func validate(_ request: PetGenerationRequest) throws {
        let prompt = request.visualDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { throw PetGenerationError.emptyPrompt }
        guard prompt.count <= 500 else { throw PetGenerationError.promptTooLong }
    }

    private func checkCancellation(_ id: String) throws {
        guard !cancelledJobs.contains(id) else { throw CancellationError() }
    }

    private func makeManifest(for request: PetGenerationRequest) throws -> PetAssetManifest {
        let version = "v-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(6))"
        let prefix = bundledPrefix(for: request.species)
        let mapping: [PetMood: String] = [
            .idle: "\(prefix)-idle",
            .focused: "\(prefix)-review",
            .encouraging: "\(prefix)-waving",
            .celebrating: "\(prefix)-jumping",
            .sleepy: "\(prefix)-waiting"
        ]
        var assets: [PetMood: PetAssetDescriptor] = [:]
        for mood in PetMood.allCases {
            guard let bundledName = mapping[mood] else { continue }
            assets[mood] = try fileStore.copyBundledGIF(
                named: bundledName,
                profileID: request.profileID,
                version: version,
                outputName: mood.rawValue
            )
        }
        guard let idle = assets[.idle] else { throw PetAssetError.missingMood(.idle) }
        let refinement = request.refinementPrompt?.trimmingCharacters(in: .whitespacesAndNewlines)
        let combinedPrompt = [request.visualDescription, refinement].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " Refinement: ")
        return PetAssetManifest(
            version: version,
            thumbnail: idle.source,
            assets: assets,
            sourcePrompt: combinedPrompt,
            createdAt: Date()
        )
    }

    private func bundledPrefix(for species: PetSpecies) -> String {
        switch species {
        case .cat: return "cyberpaw-cat"
        case .dog: return "clawd"
        case .rabbit, .bird: return "cloudpuff"
        case .fantasy: return "ultimate-earth-titan"
        case .letAIDecide: return "nailong512"
        }
    }
}

enum PetGenerationError: LocalizedError {
    case emptyPrompt
    case promptTooLong
    case missingPreviousVersion
    case unknownJob

    var errorDescription: String? {
        switch self {
        case .emptyPrompt: return "Describe how your pet should look."
        case .promptTooLong: return "Keep the description under 500 characters."
        case .missingPreviousVersion: return "Create the first version before refining it."
        case .unknownJob: return "This generation job is no longer available."
        }
    }
}
