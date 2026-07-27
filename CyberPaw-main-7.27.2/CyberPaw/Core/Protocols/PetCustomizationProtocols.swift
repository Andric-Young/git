import Foundation

@MainActor
protocol PetRepository {
    func fetchProfiles() async throws -> [PetProfile]
    func fetchProfile(id: UUID) async throws -> PetProfile?
    func saveProfile(_ profile: PetProfile) async throws
    func fetchActiveProfile() async throws -> PetProfile?
    func setActiveProfile(id: UUID?) async throws
    func saveManifest(_ manifest: PetAssetManifest, for profileID: UUID) async throws
    func fetchManifest(version: String, for profileID: UUID) async throws -> PetAssetManifest?
    func fetchActiveManifest(for profile: PetProfile) async throws -> PetAssetManifest?
}

@MainActor
protocol PetGenerationService {
    var supportsJobResumption: Bool { get }
    func createGeneration(request: PetGenerationRequest) async throws -> PetGenerationJob
    func createRefinement(request: PetGenerationRequest) async throws -> PetGenerationJob
    func updates(for job: PetGenerationJob) -> AsyncThrowingStream<PetGenerationJob, Error>
    func cancel(jobID: String) async
}

extension PetGenerationService {
    var supportsJobResumption: Bool { false }
}
