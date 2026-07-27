import Foundation
import Testing
@testable import CyberPaw

@Suite @MainActor
struct PetCustomizationTests {
    @Test func petDNAClampsValuesAndProducesArchetype() {
        let dna = PetDNA(
            warmth: 2,
            energy: -1,
            firmness: 0.8,
            playfulness: 0.4,
            interruptionTolerance: 0.5
        )

        #expect(dna.warmth == 1)
        #expect(dna.energy == 0)
        #expect(dna.archetype == "Warm but disciplined study partner")
    }

    @Test func personalityChangesTapResponse() {
        let playful = PetBehaviorPolicy(context: PetPersonalityContext(
            name: "Moss",
            dna: PetDNA(warmth: 0.5, energy: 0.9, firmness: 0.4, playfulness: 0.9, interruptionTolerance: 0.5)
        ))
        let firm = PetBehaviorPolicy(context: PetPersonalityContext(
            name: "Moss",
            dna: PetDNA(warmth: 0.4, energy: 0.4, firmness: 0.9, playfulness: 0.2, interruptionTolerance: 0.5)
        ))

        #expect(playful.tapResponse() != firm.tapResponse())
    }

    @Test func legacyEncouragementStyleMapsToPetDNA() {
        let gentle = PetDNA.from(encouragementStyle: .gentle)
        let energetic = PetDNA.from(encouragementStyle: .energetic)

        #expect(gentle.warmth > energetic.warmth)
        #expect(gentle.firmness < energetic.firmness)
        #expect(energetic.energy > gentle.energy)
    }

    @Test func legacySelectedPetIDStillLoads() {
        let suiteName = "PetCustomizationTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("cloudpuff", forKey: "selected_pet_id")
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = LocalPetRepository(storage: FileStorageStore(directoryURL: directory))

        let manager = PetManager(petRepository: repository, userDefaults: defaults)

        #expect(manager.selectedPet.id == "cloudpuff")
    }

    @Test func profileAndManifestRoundTrip() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = LocalPetRepository(storage: FileStorageStore(directoryURL: directory))
        let profileID = UUID()
        let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
        var profile = PetProfile(
            id: profileID,
            name: "Moss",
            species: .fantasy,
            visualDescription: "A small moss titan",
            petDNA: .balanced,
            activeAssetVersion: "v1",
            promptHistory: [PetPromptRevision(prompt: "A small moss titan", createdAt: timestamp)],
            createdAt: timestamp,
            updatedAt: timestamp
        )
        let assets = Dictionary(uniqueKeysWithValues: PetMood.allCases.map {
            ($0, PetAssetDescriptor(source: .bundled(name: "fixture-\($0.rawValue)"), checksum: nil, frameCount: 1))
        })
        let manifest = PetAssetManifest(
            version: "v1",
            thumbnail: .bundled(name: "fixture-idle"),
            assets: assets,
            sourcePrompt: profile.visualDescription,
            createdAt: timestamp
        )

        try await repository.saveManifest(manifest, for: profileID)
        try await repository.saveProfile(profile)
        try await repository.setActiveProfile(id: profileID)

        let activeProfile = try await repository.fetchActiveProfile()
        let activeManifest = try await repository.fetchActiveManifest(for: profile)
        #expect(activeProfile == profile)
        #expect(activeManifest == manifest)

        profile.activeAssetVersion = "not-ready"
        try await repository.saveProfile(profile)
        let missingManifest = try await repository.fetchActiveManifest(for: profile)
        #expect(missingManifest == nil)
    }

    @Test func remoteGenerationDeadlineMatchesBackendTimeout() {
        #expect(RemotePetGenerationService.defaultPollingTimeout == 900)
    }

    @Test func beginNewPetStartsWithBlankIdentity() {
        let suiteName = "PetCustomizationNewPetTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = LocalPetRepository(storage: FileStorageStore(directoryURL: directory))
        let manager = PetManager(petRepository: repository, userDefaults: defaults)
        let viewModel = PetCustomizationViewModel(
            repository: repository,
            generationService: DemoPetGenerationService(),
            petManager: manager,
            userDefaults: defaults
        )

        viewModel.petName = "Existing Pet"
        viewModel.visualDescription = "An existing companion"
        viewModel.step = .preview

        viewModel.beginNewPet()

        #expect(viewModel.isStudioMode)
        #expect(viewModel.step == .identity)
        #expect(viewModel.petName.isEmpty)
        #expect(viewModel.visualDescription.isEmpty)
        #expect(viewModel.pendingProfile == nil)
        #expect(viewModel.pendingManifest == nil)
    }

    @Test func pollingInterruptionResumesTheSameRemoteJob() async throws {
        let suiteName = "PetCustomizationResumeTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = LocalPetRepository(storage: FileStorageStore(directoryURL: directory))
        let manager = PetManager(petRepository: repository, userDefaults: defaults)
        let generationService = ResumableInterruptedGenerationService()
        let viewModel = PetCustomizationViewModel(
            repository: repository,
            generationService: generationService,
            petManager: manager,
            userDefaults: defaults
        )

        viewModel.petName = "Moss"
        viewModel.visualDescription = "A tiny moss-covered study companion"
        viewModel.generateInitialPet()
        await waitUntil { viewModel.isGenerationPollingPaused }

        #expect(viewModel.generationJob?.id == generationService.jobID)
        #expect(defaults.data(forKey: "pending_pet_generation_v1") != nil)
        #expect(generationService.createCount == 1)

        viewModel.retry()
        await waitUntil { generationService.monitoredJobIDs.count == 2 }

        #expect(generationService.createCount == 1)
        #expect(generationService.monitoredJobIDs == [generationService.jobID, generationService.jobID])
    }

    @Test func generatedPetAppearsInLibraryAndCanBeReselected() async throws {
        let suiteName = "PetLibraryTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = LocalPetRepository(storage: FileStorageStore(directoryURL: directory))
        let manager = PetManager(petRepository: repository, userDefaults: defaults)
        let profile = makeCustomProfile()
        let manifest = makeCustomManifest()

        try await manager.activate(profile: profile, manifest: manifest)

        let customOption = try #require(manager.selectionOptions.first { option in
            if case .custom(let candidate, _) = option { return candidate.id == profile.id }
            return false
        })
        #expect(manager.isSelected(customOption))
        #expect(manager.selectionOptions.count == manager.availablePets.count + 1)

        try await manager.select(.builtIn(manager.availablePets[0]))
        #expect(manager.activeProfile == nil)
        #expect(manager.selectionOptions.contains(customOption))

        try await manager.select(customOption)
        #expect(manager.activeProfile?.id == profile.id)
        #expect(manager.activeManifest == manifest)

        let reloadedManager = PetManager(petRepository: repository, userDefaults: defaults)
        await reloadedManager.reloadPetLibrary()
        #expect(reloadedManager.selectionOptions.contains(customOption))
        #expect(reloadedManager.activeProfile?.id == profile.id)
    }

    private func waitUntil(
        attempts: Int = 100,
        condition: @escaping @MainActor () -> Bool
    ) async {
        for _ in 0..<attempts {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    private func makeCustomProfile() -> PetProfile {
        let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
        return PetProfile(
            id: UUID(),
            name: "Sprout",
            species: .fantasy,
            visualDescription: "A hand-drawn purple study companion",
            petDNA: .balanced,
            activeAssetVersion: "custom-v1",
            promptHistory: [PetPromptRevision(prompt: "A hand-drawn purple study companion", createdAt: timestamp)],
            createdAt: timestamp,
            updatedAt: timestamp
        )
    }

    private func makeCustomManifest() -> PetAssetManifest {
        let assets = Dictionary(uniqueKeysWithValues: PetMood.allCases.map {
            ($0, PetAssetDescriptor(source: .bundled(name: "fixture-\($0.rawValue)"), checksum: nil, frameCount: 1))
        })
        return PetAssetManifest(
            version: "custom-v1",
            thumbnail: .bundled(name: "fixture-idle"),
            assets: assets,
            sourcePrompt: "A hand-drawn purple study companion",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }
}

@MainActor
private final class ResumableInterruptedGenerationService: PetGenerationService {
    let supportsJobResumption = true
    let jobID = "remote-job"
    private(set) var createCount = 0
    private(set) var monitoredJobIDs: [String] = []

    func createGeneration(request: PetGenerationRequest) async throws -> PetGenerationJob {
        createCount += 1
        return PetGenerationJob(
            id: jobID,
            profileID: request.profileID,
            status: .queued,
            progress: 0.05,
            preview: nil,
            manifest: nil,
            recoverableError: nil
        )
    }

    func createRefinement(request: PetGenerationRequest) async throws -> PetGenerationJob {
        try await createGeneration(request: request)
    }

    func updates(for job: PetGenerationJob) -> AsyncThrowingStream<PetGenerationJob, Error> {
        monitoredJobIDs.append(job.id)
        return AsyncThrowingStream { continuation in
            continuation.yield(PetGenerationJob(
                id: job.id,
                profileID: job.profileID,
                status: .animating,
                progress: 0.58,
                preview: nil,
                manifest: nil,
                recoverableError: nil
            ))
            continuation.finish(throwing: URLError(.timedOut))
        }
    }

    func cancel(jobID: String) async {}
}
