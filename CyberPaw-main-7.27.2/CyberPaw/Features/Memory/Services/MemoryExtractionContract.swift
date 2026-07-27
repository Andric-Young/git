import Foundation

nonisolated enum MemoryExtractionContract {
    static func makeMutations(
        from response: MemoryExtractionResponseDTO,
        request: MemoryExtractionRequestDTO
    ) throws -> [MemoryMutation] {
        let eventsByID = Dictionary(uniqueKeysWithValues: request.events.map { ($0.id, $0) })

        return try response.proposedMutations.map { proposed in
            try makeMutation(from: proposed, eventsByID: eventsByID, now: request.currentTimestamp)
        }
    }

    static func makeRequest(
        userID: UUID? = nil,
        sessionID: UUID? = nil,
        events: [MemoryEvent],
        activeMemories: [MemoryRecord],
        now: Date,
        locale: Locale = .current
    ) -> MemoryExtractionRequestDTO {
        MemoryExtractionRequestDTO(
            userID: userID,
            sessionID: sessionID,
            events: events,
            conflictingMemories: activeMemories
                .filter { $0.isActive(at: now) }
                .map(MemoryExtractionMemoryDTO.init(memory:)),
            currentTimestamp: now,
            localeIdentifier: locale.identifier
        )
    }

    private static func makeMutation(
        from proposed: ProposedMemoryMutationDTO,
        eventsByID: [UUID: MemoryEvent],
        now: Date
    ) throws -> MemoryMutation {
        guard let operation = MemoryMutationOperation(rawValue: proposed.operation) else {
            throw MemoryExtractionError.unsupportedOperation(proposed.operation)
        }

        let evidence = try proposed.evidenceIDs.map { evidenceID in
            guard let event = eventsByID[evidenceID] else {
                throw MemoryExtractionError.unknownEvidenceID(evidenceID)
            }
            return MemoryEvidence(
                id: MemoryEvent.stableID(
                    kind: event.kind,
                    sourceType: event.sourceType,
                    sourceObjectID: event.id,
                    occurredAt: event.occurredAt
                ),
                type: evidenceType(for: event),
                source: event.sourceReference,
                summary: evidenceSummary(for: event),
                createdAt: event.occurredAt
            )
        }

        let proposedMemory: MemoryRecord?
        switch operation {
        case .append, .replace:
            proposedMemory = try makeMemory(
                from: proposed,
                operation: operation,
                evidence: evidence,
                now: now
            )
        case .merge, .expire, .delete, .ignore:
            proposedMemory = nil
        }

        return MemoryMutation(
            id: proposed.id ?? UUID(),
            operation: operation,
            targetMemoryID: proposed.targetMemoryID ?? proposed.supersededMemoryID,
            proposedMemory: proposedMemory,
            evidence: evidence,
            rationale: proposed.rationale,
            createdAt: now
        )
    }

    private static func makeMemory(
        from proposed: ProposedMemoryMutationDTO,
        operation: MemoryMutationOperation,
        evidence: [MemoryEvidence],
        now: Date
    ) throws -> MemoryRecord {
        let canonicalKey = try requiredString(
            proposed.canonicalKey,
            field: "canonicalKey",
            operation: operation
        )
        let assertion = try requiredString(
            proposed.assertion,
            field: "assertion",
            operation: operation
        )
        let kindValue = try requiredString(
            proposed.kind,
            field: "kind",
            operation: operation
        )
        guard let kind = MemoryKind(rawValue: kindValue) else {
            throw MemoryExtractionError.unknownMemoryKind(kindValue)
        }
        let sensitivityValue = try requiredString(
            proposed.sensitivity,
            field: "sensitivity",
            operation: operation
        )
        guard let sensitivity = MemorySensitivity(rawValue: sensitivityValue) else {
            throw MemoryExtractionError.unknownSensitivity(sensitivityValue)
        }
        guard let confidence = proposed.confidence else {
            throw MemoryExtractionError.missingRequiredField(
                "confidence",
                operation: operation.rawValue
            )
        }
        guard MemoryValidation.isUnitInterval(confidence) else {
            throw MemoryExtractionError.invalidConfidence(confidence)
        }

        let validFrom = proposed.validFrom ?? now
        if let validUntil = proposed.validUntil, validUntil <= validFrom {
            throw MemoryExtractionError.impossibleValidityDates
        }

        return MemoryRecord(
            kind: kind,
            canonicalKey: canonicalKey,
            assertion: assertion,
            createdAt: now,
            validFrom: validFrom,
            validUntil: proposed.validUntil,
            confidence: confidence,
            importance: 0.50,
            status: .candidate,
            sensitivity: sensitivity,
            evidence: evidence,
            supersededMemoryID: proposed.supersededMemoryID
        )
    }

    private static func requiredString(
        _ value: String?,
        field: String,
        operation: MemoryMutationOperation
    ) throws -> String {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MemoryExtractionError.missingRequiredField(
                field,
                operation: operation.rawValue
            )
        }
        return value
    }

    private static func evidenceType(for event: MemoryEvent) -> MemoryEvidenceType {
        switch event.sourceType {
        case .conversationMessage:
            return .explicitStatement
        case .task:
            return .taskObservation
        case .focusSession:
            return .focusObservation
        case .rewardEvent:
            return .rewardObservation
        case .memoryProfile:
            return .userVerification
        case .legacyConversationSummary:
            return .conversationSummary
        }
    }

    private static func evidenceSummary(for event: MemoryEvent) -> String {
        switch event.payload {
        case let .conversationMessage(role, textSnippet, _):
            return "\(role) message: \(textSnippet)"
        case let .taskSnapshot(title, _, _, _, _):
            return "Task event for '\(title)'."
        case let .taskUpdate(title, changedFields, _, _, _):
            return "Task update for '\(title)': \(changedFields.sorted().joined(separator: ", "))."
        case let .focusOutcome(_, durationSeconds, wasCompleted):
            return wasCompleted
                ? "Completed focus session lasting \(durationSeconds) seconds."
                : "Incomplete focus session lasting \(durationSeconds) seconds."
        case let .rewardState(totalCompletedTasks, currentStreak, milestone):
            return milestone
                ?? "Reward state: \(totalCompletedTasks) completed tasks, \(currentStreak)-day streak."
        case let .memoryProfile(_, _, canonicalKey):
            return "Memory Profile event for '\(canonicalKey)'."
        }
    }
}
