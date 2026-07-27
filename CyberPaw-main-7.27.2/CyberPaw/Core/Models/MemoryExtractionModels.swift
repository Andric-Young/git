import Foundation

nonisolated struct MemoryExtractionRequestDTO: Codable, Equatable, Sendable {
    var userID: UUID?
    var sessionID: UUID?
    var events: [MemoryEvent]
    var conflictingMemories: [MemoryExtractionMemoryDTO]
    var currentTimestamp: Date
    var localeIdentifier: String

    init(
        userID: UUID? = nil,
        sessionID: UUID? = nil,
        events: [MemoryEvent],
        conflictingMemories: [MemoryExtractionMemoryDTO],
        currentTimestamp: Date,
        localeIdentifier: String
    ) {
        self.userID = userID
        self.sessionID = sessionID
        self.events = events
        self.conflictingMemories = conflictingMemories
        self.currentTimestamp = currentTimestamp
        self.localeIdentifier = localeIdentifier
    }
}

nonisolated struct MemoryExtractionMemoryDTO: Codable, Equatable, Sendable {
    var id: UUID
    var kind: MemoryKind
    var canonicalKey: String
    var assertion: String
    var confidence: Double
    var validFrom: Date
    var validUntil: Date?
    var sensitivity: MemorySensitivity
    var userVerified: Bool

    init(memory: MemoryRecord) {
        self.id = memory.id
        self.kind = memory.kind
        self.canonicalKey = memory.canonicalKey
        self.assertion = memory.assertion
        self.confidence = memory.confidence
        self.validFrom = memory.validFrom
        self.validUntil = memory.validUntil
        self.sensitivity = memory.sensitivity
        self.userVerified = memory.userVerified
    }
}

nonisolated struct MemoryExtractionResponseDTO: Codable, Equatable, Sendable {
    var proposedMutations: [ProposedMemoryMutationDTO]

    init(proposedMutations: [ProposedMemoryMutationDTO]) {
        self.proposedMutations = proposedMutations
    }
}

nonisolated struct ProposedMemoryMutationDTO: Codable, Equatable, Sendable {
    var id: UUID?
    var operation: String
    var targetMemoryID: UUID?
    var canonicalKey: String?
    var kind: String?
    var assertion: String?
    var confidence: Double?
    var validFrom: Date?
    var validUntil: Date?
    var evidenceIDs: [UUID]
    var supersededMemoryID: UUID?
    var sensitivity: String?
    var rationale: String?

    init(
        id: UUID? = nil,
        operation: String,
        targetMemoryID: UUID? = nil,
        canonicalKey: String? = nil,
        kind: String? = nil,
        assertion: String? = nil,
        confidence: Double? = nil,
        validFrom: Date? = nil,
        validUntil: Date? = nil,
        evidenceIDs: [UUID] = [],
        supersededMemoryID: UUID? = nil,
        sensitivity: String? = nil,
        rationale: String? = nil
    ) {
        self.id = id
        self.operation = operation
        self.targetMemoryID = targetMemoryID
        self.canonicalKey = canonicalKey
        self.kind = kind
        self.assertion = assertion
        self.confidence = confidence
        self.validFrom = validFrom
        self.validUntil = validUntil
        self.evidenceIDs = evidenceIDs
        self.supersededMemoryID = supersededMemoryID
        self.sensitivity = sensitivity
        self.rationale = rationale
    }
}

nonisolated struct MemoryExtractionApplicationResult: Equatable, Sendable {
    var mutationID: UUID
    var outcome: MemoryMutationOutcome
}

nonisolated enum MemoryExtractionError: Error, Equatable, Sendable {
    case unsupportedOperation(String)
    case missingRequiredField(String, operation: String)
    case unknownMemoryKind(String)
    case unknownSensitivity(String)
    case unknownEvidenceID(UUID)
    case impossibleValidityDates
    case invalidConfidence(Double)
    case invalidRequest(String)
    case cancelled
    case transport(String)
    case nonHTTPResponse
    case badStatusCode(Int)
    case decoding(String)
}
