import Foundation

actor MemoryMutationManager {
    private struct EvidenceSourceKey: Hashable {
        let sourceType: String
        let sourceID: UUID
    }

    private let repository: any MemoryRepository
    private let now: @Sendable () -> Date

    init(
        repository: any MemoryRepository,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.repository = repository
        self.now = now
    }

    nonisolated static func validateScores(
        confidence: Double,
        importance: Double
    ) -> MemoryMutationValidationError? {
        guard MemoryValidation.isUnitInterval(confidence) else {
            return .invalidConfidence(confidence)
        }
        guard MemoryValidation.isUnitInterval(importance) else {
            return .invalidImportance(importance)
        }
        return nil
    }

    func apply(
        _ mutation: MemoryMutation,
        authority: MemoryMutationAuthority = .automated
    ) async -> MemoryMutationOutcome {
        do {
            switch mutation.operation {
            case .ignore:
                return .ignored(reason: mutation.rationale)

            case .append:
                return try await applyAppend(mutation)

            case .merge:
                return try await applyMerge(mutation)

            case .replace:
                return try await applyReplace(mutation, authority: authority)

            case .expire:
                return try await applyExpire(mutation, authority: authority)

            case .delete:
                return try await applyDelete(mutation, authority: authority)
            }
        } catch let error as MemoryMutationValidationError {
            return .invalid(error)
        } catch let error as MemoryRepositoryError {
            return .invalid(Self.validationError(for: error))
        } catch {
            return .invalid(.repositoryFailure(String(describing: error)))
        }
    }

    private func applyAppend(
        _ mutation: MemoryMutation
    ) async throws -> MemoryMutationOutcome {
        guard var proposed = mutation.proposedMemory else {
            throw MemoryMutationValidationError.missingProposedMemory(.append)
        }
        try validate(proposed)

        if try await repository.fetchMemory(id: proposed.id) != nil {
            throw MemoryMutationValidationError.identityConflict(proposed.id)
        }

        let activeSameKey = try await activeMemory(
            canonicalKey: proposed.canonicalKey,
            excluding: nil
        )
        if let activeSameKey {
            throw MemoryMutationValidationError.sameKeyConflict(
                canonicalKey: proposed.canonicalKey,
                existingMemoryID: activeSameKey.id
            )
        }

        let evidence = Self.uniqueEvidence(
            proposed.evidence + mutation.evidence,
            excluding: []
        )
        guard !evidence.isEmpty else {
            throw MemoryMutationValidationError.missingEvidence(.append)
        }
        proposed.evidence = evidence

        if let ruleID = try await suppressingRuleID(for: proposed) {
            return .suppressed(ruleID: ruleID)
        }

        let sanitized = MemoryMutation(
            id: mutation.id,
            operation: .append,
            proposedMemory: proposed,
            rationale: mutation.rationale,
            createdAt: mutation.createdAt
        )
        return .applied(try await repository.applyMutation(sanitized))
    }

    private func applyMerge(
        _ mutation: MemoryMutation
    ) async throws -> MemoryMutationOutcome {
        let targetID = try requiredTargetID(for: mutation)
        let target = try await requiredMemory(id: targetID)

        if let proposed = mutation.proposedMemory {
            try validate(proposed)
            guard proposed.kind == target.kind,
                  proposed.canonicalKey == target.canonicalKey else {
                throw MemoryMutationValidationError.incompatibleMerge(
                    targetMemoryID: targetID
                )
            }
        }

        if let ruleID = try await suppressingRuleID(for: target) {
            return .suppressed(ruleID: ruleID)
        }

        let proposedEvidence = mutation.proposedMemory?.evidence ?? []
        let additions = Self.uniqueEvidence(
            proposedEvidence + mutation.evidence,
            excluding: target.evidence
        )
        guard !additions.isEmpty else {
            if proposedEvidence.isEmpty && mutation.evidence.isEmpty {
                throw MemoryMutationValidationError.missingEvidence(.merge)
            }
            return .ignored(reason: "MERGE contains no new source references")
        }

        let sanitized = MemoryMutation(
            id: mutation.id,
            operation: .merge,
            targetMemoryID: targetID,
            evidence: additions,
            rationale: mutation.rationale,
            createdAt: mutation.createdAt
        )
        return .applied(try await repository.applyMutation(sanitized))
    }

    private func applyReplace(
        _ mutation: MemoryMutation,
        authority: MemoryMutationAuthority
    ) async throws -> MemoryMutationOutcome {
        let targetID = try requiredTargetID(for: mutation)
        let target = try await requiredMemory(id: targetID)

        if target.userVerified && authority == .automated {
            return .reviewRequired(
                memoryID: targetID,
                reason: .userVerifiedMemoryRequiresApproval
            )
        }

        guard var replacement = mutation.proposedMemory else {
            throw MemoryMutationValidationError.missingProposedMemory(.replace)
        }
        try validate(replacement)
        guard replacement.id != targetID else {
            throw MemoryMutationValidationError.identityConflict(targetID)
        }
        guard replacement.kind == target.kind,
              replacement.canonicalKey == target.canonicalKey else {
            throw MemoryMutationValidationError.incompatibleReplacement(
                targetMemoryID: targetID
            )
        }

        if let existing = try await repository.fetchMemory(id: replacement.id) {
            throw MemoryMutationValidationError.identityConflict(existing.id)
        }

        let evidence = Self.uniqueEvidence(
            replacement.evidence + mutation.evidence,
            excluding: []
        )
        guard !evidence.isEmpty else {
            throw MemoryMutationValidationError.missingEvidence(.replace)
        }
        replacement.evidence = evidence
        replacement.validFrom = max(
            now(),
            target.validFrom.addingTimeInterval(0.001)
        )
        guard replacement.hasValidTemporalInterval else {
            throw MemoryMutationValidationError.impossibleTemporalInterval(
                replacement.id
            )
        }

        if let ruleID = try await suppressingRuleID(for: replacement) {
            return .suppressed(ruleID: ruleID)
        }

        let sanitized = MemoryMutation(
            id: mutation.id,
            operation: .replace,
            targetMemoryID: targetID,
            proposedMemory: replacement,
            rationale: mutation.rationale,
            createdAt: mutation.createdAt
        )
        return .applied(try await repository.applyMutation(sanitized))
    }

    private func applyExpire(
        _ mutation: MemoryMutation,
        authority: MemoryMutationAuthority
    ) async throws -> MemoryMutationOutcome {
        let targetID = try requiredTargetID(for: mutation)
        let target = try await requiredMemory(id: targetID)
        if target.userVerified && authority == .automated {
            return .reviewRequired(
                memoryID: targetID,
                reason: .userVerifiedMemoryRequiresApproval
            )
        }

        return .applied(try await repository.applyMutation(mutation))
    }

    private func applyDelete(
        _ mutation: MemoryMutation,
        authority: MemoryMutationAuthority
    ) async throws -> MemoryMutationOutcome {
        let targetID = try requiredTargetID(for: mutation)
        let target = try await requiredMemory(id: targetID)
        if target.userVerified && authority == .automated {
            return .reviewRequired(
                memoryID: targetID,
                reason: .userVerifiedMemoryRequiresApproval
            )
        }

        return .applied(try await repository.applyMutation(mutation))
    }

    private func validate(_ memory: MemoryRecord) throws {
        if let scoreError = Self.validateScores(
            confidence: memory.confidence,
            importance: memory.importance
        ) {
            throw scoreError
        }
        guard memory.hasValidTemporalInterval else {
            throw MemoryMutationValidationError.impossibleTemporalInterval(memory.id)
        }
        guard memory.isValid else {
            throw MemoryMutationValidationError.invalidRecord(memory.id)
        }
    }

    private func requiredTargetID(for mutation: MemoryMutation) throws -> UUID {
        guard let targetID = mutation.targetMemoryID else {
            throw MemoryMutationValidationError.missingTargetID(mutation.operation)
        }
        return targetID
    }

    private func requiredMemory(id: UUID) async throws -> MemoryRecord {
        guard let memory = try await repository.fetchMemory(id: id) else {
            throw MemoryMutationValidationError.targetNotFound(id)
        }
        return memory
    }

    private func suppressingRuleID(for memory: MemoryRecord) async throws -> UUID? {
        let timestamp = now()
        return try await repository.fetchSuppressionRules()
            .first { $0.suppresses(memory, at: timestamp) }?
            .id
    }

    private func activeMemory(
        canonicalKey: String,
        excluding excludedID: UUID?
    ) async throws -> MemoryRecord? {
        let timestamp = now()
        return try await repository.fetchProfile(category: nil, status: .active)
            .first {
                $0.id != excludedID
                    && $0.canonicalKey == canonicalKey
                    && $0.isActive(at: timestamp)
            }
    }

    private static func uniqueEvidence(
        _ evidence: [MemoryEvidence],
        excluding existing: [MemoryEvidence]
    ) -> [MemoryEvidence] {
        var seen = Set(existing.map(Self.sourceKey))
        return evidence.filter { seen.insert(sourceKey($0)).inserted }
    }

    private static func sourceKey(_ evidence: MemoryEvidence) -> EvidenceSourceKey {
        EvidenceSourceKey(
            sourceType: evidence.source.sourceType.rawValue,
            sourceID: evidence.source.sourceID
        )
    }

    private static func validationError(
        for repositoryError: MemoryRepositoryError
    ) -> MemoryMutationValidationError {
        switch repositoryError {
        case .memoryNotFound(let id):
            return .targetNotFound(id)
        case .invalidRecord:
            return .repositoryFailure("Repository rejected an invalid record")
        case .suppressedMemory:
            return .repositoryFailure("Repository rejected a suppressed memory")
        case .invalidMutation(let reason):
            return .repositoryFailure(reason)
        case .suppressionRuleNotFound(let id):
            return .repositoryFailure("Suppression rule not found: \(id.uuidString)")
        case .invalidSuppressionRule:
            return .repositoryFailure("Repository rejected an invalid suppression rule")
        }
    }
}
