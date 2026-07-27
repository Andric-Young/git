import Foundation

nonisolated struct NoopMemoryDerivedArtifactStore: MemoryDerivedArtifactStore {
    func removeArtifacts(
        associatedWith memoryIDs: [UUID]
    ) async throws -> MemoryDerivedArtifactDeletionResult {
        MemoryDerivedArtifactDeletionResult()
    }

    func removeAllArtifacts() async throws -> MemoryDerivedArtifactDeletionResult {
        MemoryDerivedArtifactDeletionResult()
    }
}
