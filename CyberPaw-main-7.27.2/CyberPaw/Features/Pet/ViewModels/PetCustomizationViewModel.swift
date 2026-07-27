import Foundation
import Combine

enum MeetPetStep: Int, CaseIterable {
    case identity
    case dna
    case generating
    case preview
    case meet
}

@MainActor
final class PetCustomizationViewModel: ObservableObject {
    @Published var step: MeetPetStep = .identity
    @Published var petName = ""
    @Published var species: PetSpecies = .fantasy
    @Published var visualDescription = ""
    @Published var dna = PetDNA.balanced
    @Published private(set) var generationJob: PetGenerationJob?
    @Published private(set) var pendingProfile: PetProfile?
    @Published private(set) var pendingManifest: PetAssetManifest?
    @Published var refinementPrompt = ""
    @Published var errorMessage: String?
    @Published private(set) var isOnboardingComplete: Bool
    @Published private(set) var isStudioMode = false
    @Published private(set) var isGenerationPollingPaused = false

    private let repository: PetRepository
    private let generationService: PetGenerationService
    private let petManager: PetManager
    private let userDefaults: UserDefaults
    private let onboardingKey = "meet_your_pet_onboarding_complete_v1"
    private let pendingGenerationKey = "pending_pet_generation_v1"
    private var generationTask: Task<Void, Never>?
    private var workingProfileID = UUID()

    init(
        repository: PetRepository,
        generationService: PetGenerationService,
        petManager: PetManager,
        memoryRepository: MemoryRepository? = nil,
        userDefaults: UserDefaults = .standard
    ) {
        self.repository = repository
        self.generationService = generationService
        self.petManager = petManager
        self.userDefaults = userDefaults
        self.isOnboardingComplete = userDefaults.bool(forKey: onboardingKey)

        if let memoryRepository, userDefaults.data(forKey: pendingGenerationKey) == nil {
            Task { [weak self] in
                guard let preferences = try? await memoryRepository.fetchPreferences() else { return }
                self?.dna = PetDNA.from(encouragementStyle: preferences.encouragementStyle)
            }
        }

        if
            let data = userDefaults.data(forKey: pendingGenerationKey),
            let session = try? JSONDecoder().decode(PersistedGenerationSession.self, from: data)
        {
            generationTask = Task { [weak self] in
                await self?.resume(session)
            }
        }
    }

    deinit {
        generationTask?.cancel()
    }

    var canContinueIdentity: Bool {
        !petName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !visualDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        visualDescription.count <= 500
    }

    var personalityContext: PetPersonalityContext {
        PetPersonalityContext(
            name: petName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "CyberPaw" : petName,
            dna: dna
        )
    }

    func proceedToDNA() {
        guard canContinueIdentity else {
            errorMessage = "Give your pet a name and a visual description first."
            return
        }
        errorMessage = nil
        step = .dna
    }

    func generateInitialPet() {
        workingProfileID = UUID()
        pendingProfile = nil
        pendingManifest = nil
        startGeneration(previousVersion: nil, refinement: nil)
    }

    func beginStudio() {
        isStudioMode = true
        errorMessage = nil
        refinementPrompt = ""
        if pendingProfile != nil {
            if step == .generating, generationJob != nil {
                if isGenerationPollingPaused {
                    resumeGeneration()
                }
                return
            }
            if step == .preview, pendingManifest != nil {
                return
            }
        }
        generationTask?.cancel()
        if let profile = petManager.activeProfile {
            workingProfileID = profile.id
            petName = profile.name
            species = profile.species
            visualDescription = profile.visualDescription
            dna = profile.petDNA
            pendingProfile = profile
            pendingManifest = petManager.activeManifest
            step = .preview
        } else {
            workingProfileID = UUID()
            petName = petManager.displayName
            visualDescription = "A friendly productivity companion inspired by \(petManager.displayName)."
            dna = petManager.petDNA
            pendingProfile = nil
            pendingManifest = nil
            step = .identity
        }
    }

    func beginNewPet() {
        generationTask?.cancel()
        generationTask = nil
        clearPersistedGeneration()
        isStudioMode = true
        isGenerationPollingPaused = false
        errorMessage = nil
        refinementPrompt = ""
        workingProfileID = UUID()
        petName = ""
        species = .fantasy
        visualDescription = ""
        dna = .balanced
        pendingProfile = nil
        pendingManifest = nil
        generationJob = nil
        step = .identity
    }

    func refine() {
        let text = refinementPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            errorMessage = "Describe the change you want to make."
            return
        }
        guard let version = petManager.activeProfile?.activeAssetVersion ?? pendingProfile?.activeAssetVersion else {
            errorMessage = "Create and accept a pet before refining it."
            return
        }
        startGeneration(previousVersion: version, refinement: text)
    }

    func retry() {
        if isGenerationPollingPaused {
            resumeGeneration()
            return
        }
        if isStudioMode, !refinementPrompt.isEmpty {
            refine()
        } else {
            startGeneration(previousVersion: nil, refinement: nil)
        }
    }

    func cancelGeneration() {
        generationTask?.cancel()
        generationTask = nil
        if let id = generationJob?.id {
            Task { await generationService.cancel(jobID: id) }
        }
        clearPersistedGeneration()
        isGenerationPollingPaused = false
        errorMessage = nil
        step = isStudioMode ? .preview : .dna
    }

    func pauseGeneration() {
        guard step == .generating, generationJob != nil else { return }
        generationTask?.cancel()
        generationTask = nil
        isGenerationPollingPaused = true
    }

    func resumeGeneration() {
        guard
            let data = userDefaults.data(forKey: pendingGenerationKey),
            let session = try? JSONDecoder().decode(PersistedGenerationSession.self, from: data)
        else {
            errorMessage = "The saved generation job is unavailable. Cancel and start again."
            return
        }
        generationTask?.cancel()
        errorMessage = nil
        isGenerationPollingPaused = false
        generationTask = Task { [weak self] in
            await self?.resume(session)
        }
    }

    func acceptGenerated() async -> Bool {
        guard var profile = pendingProfile, let manifest = pendingManifest else {
            errorMessage = "The complete animation pack is not ready yet."
            return false
        }
        do {
            profile.activeAssetVersion = manifest.version
            profile.updatedAt = Date()
            try await petManager.activate(profile: profile, manifest: manifest)
            pendingProfile = profile
            errorMessage = nil
            if isStudioMode {
                return true
            }
            step = .meet
            return false
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func completeOnboarding() {
        userDefaults.set(true, forKey: onboardingKey)
        isOnboardingComplete = true
    }

    func resetOnboarding() {
        userDefaults.set(false, forKey: onboardingKey)
        isOnboardingComplete = false
        isStudioMode = false
        step = .identity
        petName = ""
        visualDescription = ""
        dna = .balanced
        pendingProfile = nil
        pendingManifest = nil
        generationJob = nil
        isGenerationPollingPaused = false
        workingProfileID = UUID()
    }

    private func startGeneration(previousVersion: String?, refinement: String?) {
        generationTask?.cancel()
        errorMessage = nil
        isGenerationPollingPaused = false
        generationJob = nil
        step = .generating

        let now = Date()
        let history = (pendingProfile?.promptHistory ?? []) + [PetPromptRevision(prompt: refinement ?? visualDescription)]
        let profile = PetProfile(
            id: workingProfileID,
            name: petName.trimmingCharacters(in: .whitespacesAndNewlines),
            species: species,
            visualDescription: visualDescription.trimmingCharacters(in: .whitespacesAndNewlines),
            petDNA: dna,
            activeAssetVersion: previousVersion,
            promptHistory: history,
            createdAt: pendingProfile?.createdAt ?? now,
            updatedAt: now
        )
        let request = PetGenerationRequest(
            profileID: profile.id,
            name: profile.name,
            species: profile.species,
            visualDescription: profile.visualDescription,
            petDNA: profile.petDNA,
            previousVersion: previousVersion,
            refinementPrompt: refinement
        )
        pendingProfile = profile

        generationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let initial: PetGenerationJob
                if previousVersion == nil {
                    initial = try await generationService.createGeneration(request: request)
                } else {
                    initial = try await generationService.createRefinement(request: request)
                }
                generationJob = initial
                persistGeneration(job: initial, request: request)
                await monitor(job: initial, request: request)
            } catch is CancellationError {
                return
            } catch {
                errorMessage = error.localizedDescription
                clearPersistedGeneration()
                isGenerationPollingPaused = false
                generationJob = PetGenerationJob(
                    id: generationJob?.id ?? UUID().uuidString,
                    profileID: profile.id,
                    status: .failed,
                    progress: generationJob?.progress ?? 0,
                    preview: nil,
                    manifest: nil,
                    recoverableError: error.localizedDescription
                )
            }
        }
    }

    private func resume(_ session: PersistedGenerationSession) async {
        workingProfileID = session.request.profileID
        petName = session.request.name
        species = session.request.species
        visualDescription = session.request.visualDescription
        dna = session.request.petDNA
        refinementPrompt = session.request.refinementPrompt ?? ""
        isStudioMode = session.isStudioMode
        step = .generating
        generationJob = session.job
        isGenerationPollingPaused = false
        let now = Date()
        pendingProfile = PetProfile(
            id: session.request.profileID,
            name: session.request.name,
            species: session.request.species,
            visualDescription: session.request.visualDescription,
            petDNA: session.request.petDNA,
            activeAssetVersion: session.request.previousVersion,
            promptHistory: [PetPromptRevision(prompt: session.request.refinementPrompt ?? session.request.visualDescription)],
            createdAt: now,
            updatedAt: now
        )

        await monitor(job: session.job, request: session.request)
    }

    private func monitor(job: PetGenerationJob, request: PetGenerationRequest) async {
        do {
            for try await update in generationService.updates(for: job) {
                guard !Task.isCancelled else { return }
                generationJob = update
                persistGeneration(job: update, request: request)
                if update.status == .ready, let manifest = update.manifest {
                    pendingManifest = manifest
                    step = .preview
                    clearPersistedGeneration()
                    isGenerationPollingPaused = false
                } else if update.status == .failed {
                    errorMessage = update.recoverableError ?? "Generation failed."
                    clearPersistedGeneration()
                    isGenerationPollingPaused = false
                }
            }
        } catch is CancellationError {
            return
        } catch {
            if generationService.supportsJobResumption {
                let latestJob = generationJob ?? job
                persistGeneration(job: latestJob, request: request)
                isGenerationPollingPaused = true
                errorMessage = "Checking paused: \(error.localizedDescription) Tap Continue Checking to resume this same job."
            } else {
                // In-process demo jobs do not survive process termination.
                clearPersistedGeneration()
                startGeneration(
                    previousVersion: request.previousVersion,
                    refinement: request.refinementPrompt
                )
            }
        }
    }

    private func persistGeneration(job: PetGenerationJob, request: PetGenerationRequest) {
        let session = PersistedGenerationSession(job: job, request: request, isStudioMode: isStudioMode)
        if let data = try? JSONEncoder().encode(session) {
            userDefaults.set(data, forKey: pendingGenerationKey)
        }
    }

    private func clearPersistedGeneration() {
        userDefaults.removeObject(forKey: pendingGenerationKey)
    }
}

private struct PersistedGenerationSession: Codable {
    var job: PetGenerationJob
    var request: PetGenerationRequest
    var isStudioMode: Bool
}
