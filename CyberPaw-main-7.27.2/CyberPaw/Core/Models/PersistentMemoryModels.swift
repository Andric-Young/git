import Foundation

nonisolated enum MemoryKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case preference
    case goal
    case productivityPattern
    case personalContext
    case sharedMilestone
    case conversation

    var id: String { rawValue }
}

nonisolated enum MemoryStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case candidate
    case active
    case superseded
    case expired
    case deleted

    var id: String { rawValue }
}

nonisolated enum MemorySensitivity: String, Codable, CaseIterable, Identifiable, Sendable {
    case low
    case moderate
    case high
    case restricted

    var id: String { rawValue }
}

nonisolated enum MemoryEvidenceType: String, Codable, CaseIterable, Identifiable, Sendable {
    case explicitStatement
    case taskObservation
    case focusObservation
    case rewardObservation
    case userVerification
    case conversationSummary

    var id: String { rawValue }
}

nonisolated enum MemorySourceType: String, Codable, CaseIterable, Identifiable, Sendable {
    case conversationMessage
    case task
    case focusSession
    case rewardEvent
    case memoryProfile
    case legacyConversationSummary

    var id: String { rawValue }
}

nonisolated struct MemorySourceReference: Codable, Equatable, Sendable {
    let sourceType: MemorySourceType
    let sourceID: UUID
    let sessionID: UUID?
    let occurredAt: Date

    init(
        sourceType: MemorySourceType,
        sourceID: UUID,
        sessionID: UUID? = nil,
        occurredAt: Date
    ) {
        self.sourceType = sourceType
        self.sourceID = sourceID
        self.sessionID = sessionID
        self.occurredAt = occurredAt
    }
}

nonisolated struct MemoryEvidence: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let type: MemoryEvidenceType
    let source: MemorySourceReference
    var summary: String?
    let createdAt: Date

    init(
        id: UUID = UUID(),
        type: MemoryEvidenceType,
        source: MemorySourceReference,
        summary: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.type = type
        self.source = source
        self.summary = summary
        self.createdAt = createdAt
    }
}

nonisolated struct MemoryEmbeddingMetadata: Codable, Equatable, Sendable {
    var spaceIdentifier: String
    var dimensions: Int
    var indexKey: String?
    var generatedAt: Date

    init(
        spaceIdentifier: String,
        dimensions: Int,
        indexKey: String? = nil,
        generatedAt: Date = Date()
    ) {
        self.spaceIdentifier = spaceIdentifier
        self.dimensions = dimensions
        self.indexKey = indexKey
        self.generatedAt = generatedAt
    }

    var isValid: Bool {
        !spaceIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && dimensions > 0
    }
}

nonisolated enum MemoryValidation {
    static func clampedUnitInterval(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }

    static func isUnitInterval(_ value: Double) -> Bool {
        value.isFinite && (0...1).contains(value)
    }

    static func isValidInterval(from validFrom: Date, until validUntil: Date?) -> Bool {
        guard let validUntil else { return true }
        return validUntil > validFrom
    }
}

nonisolated struct MemoryRecord: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var kind: MemoryKind
    var canonicalKey: String
    var assertion: String
    var createdAt: Date
    var updatedAt: Date
    var validFrom: Date
    var validUntil: Date?
    private(set) var confidence: Double
    private(set) var importance: Double
    var status: MemoryStatus
    var sensitivity: MemorySensitivity
    var evidence: [MemoryEvidence]
    var supersededMemoryID: UUID?
    var relatedTaskID: UUID?
    var relatedFocusSessionID: UUID?
    var relatedRewardID: UUID?
    var userVerified: Bool
    private(set) var accessCount: Int
    private(set) var lastAccessedAt: Date?
    var embeddingMetadata: MemoryEmbeddingMetadata?

    init(
        id: UUID = UUID(),
        kind: MemoryKind,
        canonicalKey: String,
        assertion: String,
        createdAt: Date = Date(),
        updatedAt: Date? = nil,
        validFrom: Date? = nil,
        validUntil: Date? = nil,
        confidence: Double,
        importance: Double,
        status: MemoryStatus = .candidate,
        sensitivity: MemorySensitivity = .low,
        evidence: [MemoryEvidence] = [],
        supersededMemoryID: UUID? = nil,
        relatedTaskID: UUID? = nil,
        relatedFocusSessionID: UUID? = nil,
        relatedRewardID: UUID? = nil,
        userVerified: Bool = false,
        accessCount: Int = 0,
        lastAccessedAt: Date? = nil,
        embeddingMetadata: MemoryEmbeddingMetadata? = nil
    ) {
        self.id = id
        self.kind = kind
        self.canonicalKey = canonicalKey
        self.assertion = assertion
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.validFrom = validFrom ?? createdAt
        self.validUntil = validUntil
        self.confidence = MemoryValidation.clampedUnitInterval(confidence)
        self.importance = MemoryValidation.clampedUnitInterval(importance)
        self.status = status
        self.sensitivity = sensitivity
        self.evidence = evidence
        self.supersededMemoryID = supersededMemoryID
        self.relatedTaskID = relatedTaskID
        self.relatedFocusSessionID = relatedFocusSessionID
        self.relatedRewardID = relatedRewardID
        self.userVerified = userVerified
        self.accessCount = max(0, accessCount)
        self.lastAccessedAt = lastAccessedAt
        self.embeddingMetadata = embeddingMetadata
    }

    var hasValidTemporalInterval: Bool {
        MemoryValidation.isValidInterval(from: validFrom, until: validUntil)
    }

    var hasValidContent: Bool {
        !canonicalKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !assertion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var isValid: Bool {
        hasValidContent
            && hasValidTemporalInterval
            && accessCount >= 0
            && (embeddingMetadata?.isValid ?? true)
    }

    func isActive(at date: Date = Date()) -> Bool {
        guard status == .active, hasValidTemporalInterval, validFrom <= date else {
            return false
        }
        return validUntil.map { date < $0 } ?? true
    }

    mutating func updateConfidence(_ value: Double, at date: Date = Date()) {
        confidence = MemoryValidation.clampedUnitInterval(value)
        updatedAt = date
    }

    mutating func updateImportance(_ value: Double, at date: Date = Date()) {
        importance = MemoryValidation.clampedUnitInterval(value)
        updatedAt = date
    }

    mutating func recordAccess(at date: Date = Date()) {
        if accessCount < Int.max {
            accessCount += 1
        }
        lastAccessedAt = date
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case kind
        case canonicalKey
        case assertion
        case createdAt
        case updatedAt
        case validFrom
        case validUntil
        case confidence
        case importance
        case status
        case sensitivity
        case evidence
        case supersededMemoryID
        case relatedTaskID
        case relatedFocusSessionID
        case relatedRewardID
        case userVerified
        case accessCount
        case lastAccessedAt
        case embeddingMetadata
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try values.decode(UUID.self, forKey: .id),
            kind: try values.decode(MemoryKind.self, forKey: .kind),
            canonicalKey: try values.decode(String.self, forKey: .canonicalKey),
            assertion: try values.decode(String.self, forKey: .assertion),
            createdAt: try values.decode(Date.self, forKey: .createdAt),
            updatedAt: try values.decode(Date.self, forKey: .updatedAt),
            validFrom: try values.decode(Date.self, forKey: .validFrom),
            validUntil: try values.decodeIfPresent(Date.self, forKey: .validUntil),
            confidence: try values.decode(Double.self, forKey: .confidence),
            importance: try values.decode(Double.self, forKey: .importance),
            status: try values.decode(MemoryStatus.self, forKey: .status),
            sensitivity: try values.decode(MemorySensitivity.self, forKey: .sensitivity),
            evidence: try values.decode([MemoryEvidence].self, forKey: .evidence),
            supersededMemoryID: try values.decodeIfPresent(UUID.self, forKey: .supersededMemoryID),
            relatedTaskID: try values.decodeIfPresent(UUID.self, forKey: .relatedTaskID),
            relatedFocusSessionID: try values.decodeIfPresent(UUID.self, forKey: .relatedFocusSessionID),
            relatedRewardID: try values.decodeIfPresent(UUID.self, forKey: .relatedRewardID),
            userVerified: try values.decode(Bool.self, forKey: .userVerified),
            accessCount: try values.decode(Int.self, forKey: .accessCount),
            lastAccessedAt: try values.decodeIfPresent(Date.self, forKey: .lastAccessedAt),
            embeddingMetadata: try values.decodeIfPresent(
                MemoryEmbeddingMetadata.self,
                forKey: .embeddingMetadata
            )
        )
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(kind, forKey: .kind)
        try values.encode(canonicalKey, forKey: .canonicalKey)
        try values.encode(assertion, forKey: .assertion)
        try values.encode(createdAt, forKey: .createdAt)
        try values.encode(updatedAt, forKey: .updatedAt)
        try values.encode(validFrom, forKey: .validFrom)
        try values.encodeIfPresent(validUntil, forKey: .validUntil)
        try values.encode(confidence, forKey: .confidence)
        try values.encode(importance, forKey: .importance)
        try values.encode(status, forKey: .status)
        try values.encode(sensitivity, forKey: .sensitivity)
        try values.encode(evidence, forKey: .evidence)
        try values.encodeIfPresent(supersededMemoryID, forKey: .supersededMemoryID)
        try values.encodeIfPresent(relatedTaskID, forKey: .relatedTaskID)
        try values.encodeIfPresent(relatedFocusSessionID, forKey: .relatedFocusSessionID)
        try values.encodeIfPresent(relatedRewardID, forKey: .relatedRewardID)
        try values.encode(userVerified, forKey: .userVerified)
        try values.encode(accessCount, forKey: .accessCount)
        try values.encodeIfPresent(lastAccessedAt, forKey: .lastAccessedAt)
        try values.encodeIfPresent(embeddingMetadata, forKey: .embeddingMetadata)
    }
}
