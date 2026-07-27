import Foundation

nonisolated enum MemoryMutationAuthority: String, Codable, Equatable, Sendable {
    case automated
    case user
}

nonisolated enum MemoryMutationReviewReason: String, Codable, Equatable, Sendable {
    case userVerifiedMemoryRequiresApproval
}

nonisolated enum MemoryMutationValidationError: Error, Equatable, Sendable {
    case missingTargetID(MemoryMutationOperation)
    case missingProposedMemory(MemoryMutationOperation)
    case missingEvidence(MemoryMutationOperation)
    case invalidRecord(UUID)
    case invalidConfidence(Double)
    case invalidImportance(Double)
    case impossibleTemporalInterval(UUID)
    case targetNotFound(UUID)
    case identityConflict(UUID)
    case sameKeyConflict(canonicalKey: String, existingMemoryID: UUID)
    case incompatibleMerge(targetMemoryID: UUID)
    case incompatibleReplacement(targetMemoryID: UUID)
    case repositoryFailure(String)
}

nonisolated enum MemoryMutationOutcome: Equatable, Sendable {
    case applied(MemoryMutationPersistenceResult)
    case ignored(reason: String?)
    case reviewRequired(memoryID: UUID, reason: MemoryMutationReviewReason)
    case suppressed(ruleID: UUID)
    case invalid(MemoryMutationValidationError)
}
