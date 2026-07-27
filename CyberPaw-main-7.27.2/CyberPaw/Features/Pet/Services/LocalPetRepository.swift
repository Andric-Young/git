import Foundation

@MainActor
final class LocalPetRepository: PetRepository {
    private let storage: FileStorageStore
    private let storageKey = "pet_profiles_v1"

    init(storage: FileStorageStore) {
        self.storage = storage
    }

    func fetchProfiles() async throws -> [PetProfile] {
        try load().profiles
    }

    func fetchProfile(id: UUID) async throws -> PetProfile? {
        try load().profiles.first { $0.id == id }
    }

    func saveProfile(_ profile: PetProfile) async throws {
        var snapshot = try load()
        if let index = snapshot.profiles.firstIndex(where: { $0.id == profile.id }) {
            snapshot.profiles[index] = profile
        } else {
            snapshot.profiles.append(profile)
        }
        try save(snapshot)
    }

    func fetchActiveProfile() async throws -> PetProfile? {
        let snapshot = try load()
        guard let id = snapshot.activeProfileID else { return nil }
        return snapshot.profiles.first { $0.id == id }
    }

    func setActiveProfile(id: UUID?) async throws {
        var snapshot = try load()
        snapshot.activeProfileID = id
        try save(snapshot)
    }

    func saveManifest(_ manifest: PetAssetManifest, for profileID: UUID) async throws {
        guard manifest.isComplete else { throw PetRepositoryError.incompleteManifest }
        var snapshot = try load()
        var manifests = snapshot.manifests[profileID] ?? []
        if let index = manifests.firstIndex(where: { $0.version == manifest.version }) {
            manifests[index] = manifest
        } else {
            manifests.append(manifest)
        }
        snapshot.manifests[profileID] = manifests
        try save(snapshot)
    }

    func fetchManifest(version: String, for profileID: UUID) async throws -> PetAssetManifest? {
        try load().manifests[profileID]?.first { $0.version == version }
    }

    func fetchActiveManifest(for profile: PetProfile) async throws -> PetAssetManifest? {
        guard let version = profile.activeAssetVersion else { return nil }
        return try await fetchManifest(version: version, for: profile.id)
    }

    private func load() throws -> PetStoreSnapshot {
        try storage.load(PetStoreSnapshot.self, key: storageKey, default: .empty)
    }

    private func save(_ snapshot: PetStoreSnapshot) throws {
        try storage.save(snapshot, key: storageKey)
    }
}

enum PetRepositoryError: LocalizedError {
    case incompleteManifest

    var errorDescription: String? {
        "The generated pet did not include all five required animations."
    }
}
