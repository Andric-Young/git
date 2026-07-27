import Foundation
import Combine

enum PetSelectionOption: Identifiable, Equatable {
    case builtIn(PetDefinition)
    case custom(profile: PetProfile, manifest: PetAssetManifest)

    var id: String {
        switch self {
        case .builtIn(let pet):
            return "built-in-\(pet.id)"
        case .custom(let profile, _):
            return "custom-\(profile.id.uuidString)"
        }
    }

    var displayName: String {
        switch self {
        case .builtIn(let pet): return pet.displayName
        case .custom(let profile, _): return profile.name
        }
    }

    var previewSource: PetAssetSource {
        switch self {
        case .builtIn(let pet): return .bundled(name: pet.idleGIF)
        case .custom(_, let manifest): return manifest.thumbnail
        }
    }

    var isCustom: Bool {
        if case .custom = self { return true }
        return false
    }
}

@MainActor
final class PetManager: ObservableObject {
    @Published var selectedPet: PetDefinition
    @Published private(set) var activeProfile: PetProfile?
    @Published private(set) var activeManifest: PetAssetManifest?
    @Published private(set) var customPetOptions: [PetSelectionOption] = []

    let availablePets: [PetDefinition]

    private let selectedPetIDKey = "selected_pet_id"
    private let userDefaults: UserDefaults
    private let petRepository: PetRepository

    init(petRepository: PetRepository, userDefaults: UserDefaults = .standard) {
        self.petRepository = petRepository
        self.userDefaults = userDefaults
        self.availablePets = [
            PetDefinition(
                id: "clawd",
                displayName: "Clawd",
                idleGIF: "clawd-idle",
                encouragingGIF: "clawd-waving",
                celebratingGIF: "clawd-jumping",
                focusedGIF: "clawd-review",
                sleepyGIF: "clawd-waiting"
            ),
            PetDefinition(
                id: "nailong",
                displayName: "Nailong",
                idleGIF: "nailong512-idle",
                encouragingGIF: "nailong512-waving",
                celebratingGIF: "nailong512-jumping",
                focusedGIF: "nailong512-review",
                sleepyGIF: "nailong512-waiting"
            ),
            PetDefinition(
                id: "cyberpaw-cat",
                displayName: "CyberPaw Cat",
                idleGIF: "cyberpaw-cat-idle",
                encouragingGIF: "cyberpaw-cat-waving",
                celebratingGIF: "cyberpaw-cat-jumping",
                focusedGIF: "cyberpaw-cat-review",
                sleepyGIF: "cyberpaw-cat-waiting"
            ),
            PetDefinition(
                id: "ultimate-earth-titan",
                displayName: "Ultimate Earth Titan",
                idleGIF: "ultimate-earth-titan-idle",
                encouragingGIF: "ultimate-earth-titan-waving",
                celebratingGIF: "ultimate-earth-titan-jumping",
                focusedGIF: "ultimate-earth-titan-review",
                sleepyGIF: "ultimate-earth-titan-waiting"
            ),
            PetDefinition(
                id: "cloudpuff",
                displayName: "Cloudpuff",
                idleGIF: "cloudpuff-idle",
                encouragingGIF: "cloudpuff-waving",
                celebratingGIF: "cloudpuff-jumping",
                focusedGIF: "cloudpuff-review",
                sleepyGIF: "cloudpuff-waiting"
            )
        ]

        let savedPetID = userDefaults.string(forKey: selectedPetIDKey)
        self.selectedPet = availablePets.first { $0.id == savedPetID } ?? availablePets[0]
        self.activeProfile = nil
        self.activeManifest = nil

        Task { await reloadPetLibrary() }
    }

    var selectionOptions: [PetSelectionOption] {
        availablePets.map(PetSelectionOption.builtIn) + customPetOptions
    }

    func isSelected(_ option: PetSelectionOption) -> Bool {
        switch option {
        case .builtIn(let pet):
            return activeProfile == nil && pet.id == selectedPet.id
        case .custom(let profile, _):
            return activeProfile?.id == profile.id
        }
    }

    func select(_ option: PetSelectionOption) async throws {
        switch option {
        case .builtIn(let pet):
            try await petRepository.setActiveProfile(id: nil)
            selectedPet = pet
            activeProfile = nil
            activeManifest = nil
            userDefaults.set(pet.id, forKey: selectedPetIDKey)
        case .custom(let profile, let manifest):
            try await petRepository.setActiveProfile(id: profile.id)
            activeProfile = profile
            activeManifest = manifest
        }
    }

    func activate(profile: PetProfile, manifest: PetAssetManifest) async throws {
        try await petRepository.saveManifest(manifest, for: profile.id)
        try await petRepository.saveProfile(profile)
        try await petRepository.setActiveProfile(id: profile.id)
        activeProfile = profile
        activeManifest = manifest
        upsertCustomOption(profile: profile, manifest: manifest)
    }

    func reloadPetLibrary() async {
        do {
            let profiles = try await petRepository.fetchProfiles()
            var options: [PetSelectionOption] = []
            for profile in profiles {
                if let manifest = try await petRepository.fetchActiveManifest(for: profile) {
                    options.append(.custom(profile: profile, manifest: manifest))
                }
            }
            customPetOptions = options.sorted { lhs, rhs in
                guard
                    case .custom(let leftProfile, _) = lhs,
                    case .custom(let rightProfile, _) = rhs
                else { return false }
                return leftProfile.updatedAt > rightProfile.updatedAt
            }

            let profile = try await petRepository.fetchActiveProfile()
            activeProfile = profile
            activeManifest = if let profile {
                try await petRepository.fetchActiveManifest(for: profile)
            } else {
                nil
            }
        } catch {
            activeProfile = nil
            activeManifest = nil
            customPetOptions = []
        }
    }

    func reloadActiveProfile() async {
        await reloadPetLibrary()
    }

    var displayName: String {
        activeProfile?.name ?? selectedPet.displayName
    }

    var petDNA: PetDNA {
        activeProfile?.petDNA ?? .balanced
    }

    func assetSource(for mood: PetMood) -> PetAssetSource {
        if let descriptor = activeManifest?.assets[mood] {
            return descriptor.source
        }
        return .bundled(name: gifName(for: mood))
    }

    func gifName(for mood: PetMood) -> String {
        switch mood {
        case .idle:
            return selectedPet.idleGIF
        case .focused:
            return selectedPet.focusedGIF
        case .encouraging:
            return selectedPet.encouragingGIF
        case .celebrating:
            return selectedPet.celebratingGIF
        case .sleepy:
            return selectedPet.sleepyGIF
        }
    }

    private func upsertCustomOption(profile: PetProfile, manifest: PetAssetManifest) {
        let option = PetSelectionOption.custom(profile: profile, manifest: manifest)
        if let index = customPetOptions.firstIndex(where: { $0.id == option.id }) {
            customPetOptions[index] = option
        } else {
            customPetOptions.insert(option, at: 0)
        }
    }
}
