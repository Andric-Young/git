import Foundation

enum PetSpecies: String, Codable, CaseIterable, Identifiable {
    case cat
    case dog
    case rabbit
    case bird
    case fantasy
    case letAIDecide

    var id: String { rawValue }

    var label: String {
        switch self {
        case .cat: return "Cat"
        case .dog: return "Dog"
        case .rabbit: return "Rabbit"
        case .bird: return "Bird"
        case .fantasy: return "Fantasy"
        case .letAIDecide: return "Let AI Decide"
        }
    }
}

struct PetDNA: Codable, Equatable {
    var warmth: Double
    var energy: Double
    var firmness: Double
    var playfulness: Double
    var interruptionTolerance: Double

    init(
        warmth: Double,
        energy: Double,
        firmness: Double,
        playfulness: Double,
        interruptionTolerance: Double
    ) {
        self.warmth = Self.clamp(warmth)
        self.energy = Self.clamp(energy)
        self.firmness = Self.clamp(firmness)
        self.playfulness = Self.clamp(playfulness)
        self.interruptionTolerance = Self.clamp(interruptionTolerance)
    }

    static let balanced = PetDNA(
        warmth: 0.65,
        energy: 0.55,
        firmness: 0.50,
        playfulness: 0.55,
        interruptionTolerance: 0.50
    )

    var archetype: String {
        if warmth >= 0.7, firmness >= 0.6 {
            return "Warm but disciplined study partner"
        }
        if energy >= 0.7, playfulness >= 0.65 {
            return "Energetic and playful motivator"
        }
        if firmness >= 0.72 {
            return "Direct and dependable focus coach"
        }
        if warmth >= 0.72 {
            return "Calm and emotionally supportive companion"
        }
        return "Balanced and adaptable productivity partner"
    }

    static func from(encouragementStyle: EncouragementStyle) -> PetDNA {
        switch encouragementStyle {
        case .gentle:
            return PetDNA(warmth: 0.88, energy: 0.35, firmness: 0.25, playfulness: 0.45, interruptionTolerance: 0.35)
        case .balanced:
            return .balanced
        case .energetic:
            return PetDNA(warmth: 0.65, energy: 0.88, firmness: 0.58, playfulness: 0.82, interruptionTolerance: 0.62)
        }
    }

    private static func clamp(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }
}

enum PetAssetSource: Codable, Equatable {
    case bundled(name: String)
    case localFile(relativePath: String)
}

struct PetAssetDescriptor: Codable, Equatable {
    var source: PetAssetSource
    var checksum: String?
    var frameCount: Int?
}

struct PetAssetManifest: Codable, Identifiable, Equatable {
    var id: String { version }
    var version: String
    var thumbnail: PetAssetSource
    var assets: [PetMood: PetAssetDescriptor]
    var sourcePrompt: String
    var createdAt: Date

    var isComplete: Bool {
        Set(assets.keys) == Set(PetMood.allCases)
    }
}

struct PetPromptRevision: Codable, Identifiable, Equatable {
    var id: UUID
    var prompt: String
    var createdAt: Date

    init(id: UUID = UUID(), prompt: String, createdAt: Date = Date()) {
        self.id = id
        self.prompt = prompt
        self.createdAt = createdAt
    }
}

struct PetProfile: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var species: PetSpecies
    var visualDescription: String
    var petDNA: PetDNA
    var activeAssetVersion: String?
    var promptHistory: [PetPromptRevision]
    var createdAt: Date
    var updatedAt: Date
}

enum PetGenerationStatus: String, Codable, CaseIterable {
    case queued
    case generating
    case animating
    case validating
    case ready
    case failed

    var label: String {
        switch self {
        case .queued: return "Queued"
        case .generating: return "Creating your pet"
        case .animating: return "Bringing it to life"
        case .validating: return "Checking every animation"
        case .ready: return "Ready to meet"
        case .failed: return "Generation failed"
        }
    }
}

struct PetGenerationJob: Codable, Identifiable, Equatable {
    var id: String
    var profileID: UUID
    var status: PetGenerationStatus
    var progress: Double
    var preview: PetAssetSource?
    var manifest: PetAssetManifest?
    var recoverableError: String?
}

struct PetGenerationRequest: Codable, Equatable {
    var profileID: UUID
    var name: String
    var species: PetSpecies
    var visualDescription: String
    var petDNA: PetDNA
    var previousVersion: String?
    var refinementPrompt: String?
}

struct PetStoreSnapshot: Codable, Equatable {
    var profiles: [PetProfile]
    var manifests: [UUID: [PetAssetManifest]]
    var activeProfileID: UUID?

    static let empty = PetStoreSnapshot(profiles: [], manifests: [:], activeProfileID: nil)
}
