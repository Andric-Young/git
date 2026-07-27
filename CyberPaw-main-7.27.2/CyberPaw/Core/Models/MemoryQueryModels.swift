import Foundation

nonisolated struct MemoryQuery: Codable, Equatable, Sendable {
    var text: String
    var kinds: [MemoryKind]
    var statuses: [MemoryStatus]
    var validAt: Date
    var userID: UUID?
    var relatedTaskID: UUID?
    var relatedFocusSessionID: UUID?
    private(set) var minimumConfidence: Double
    private(set) var limit: Int
    private(set) var tokenBudget: Int

    init(
        text: String,
        kinds: [MemoryKind] = [],
        statuses: [MemoryStatus] = [.active],
        validAt: Date = Date(),
        userID: UUID? = nil,
        relatedTaskID: UUID? = nil,
        relatedFocusSessionID: UUID? = nil,
        minimumConfidence: Double = 0,
        limit: Int = 10,
        tokenBudget: Int = 1_000
    ) {
        self.text = text
        self.kinds = kinds
        self.statuses = statuses
        self.validAt = validAt
        self.userID = userID
        self.relatedTaskID = relatedTaskID
        self.relatedFocusSessionID = relatedFocusSessionID
        self.minimumConfidence = MemoryValidation.clampedUnitInterval(minimumConfidence)
        self.limit = max(0, limit)
        self.tokenBudget = max(0, tokenBudget)
    }

    private enum CodingKeys: String, CodingKey {
        case text
        case kinds
        case statuses
        case validAt
        case userID
        case relatedTaskID
        case relatedFocusSessionID
        case minimumConfidence
        case limit
        case tokenBudget
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            text: try values.decode(String.self, forKey: .text),
            kinds: try values.decode([MemoryKind].self, forKey: .kinds),
            statuses: try values.decode([MemoryStatus].self, forKey: .statuses),
            validAt: try values.decode(Date.self, forKey: .validAt),
            userID: try values.decodeIfPresent(UUID.self, forKey: .userID),
            relatedTaskID: try values.decodeIfPresent(UUID.self, forKey: .relatedTaskID),
            relatedFocusSessionID: try values.decodeIfPresent(
                UUID.self,
                forKey: .relatedFocusSessionID
            ),
            minimumConfidence: try values.decode(Double.self, forKey: .minimumConfidence),
            limit: try values.decode(Int.self, forKey: .limit),
            tokenBudget: try values.decode(Int.self, forKey: .tokenBudget)
        )
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(text, forKey: .text)
        try values.encode(kinds, forKey: .kinds)
        try values.encode(statuses, forKey: .statuses)
        try values.encode(validAt, forKey: .validAt)
        try values.encodeIfPresent(userID, forKey: .userID)
        try values.encodeIfPresent(relatedTaskID, forKey: .relatedTaskID)
        try values.encodeIfPresent(relatedFocusSessionID, forKey: .relatedFocusSessionID)
        try values.encode(minimumConfidence, forKey: .minimumConfidence)
        try values.encode(limit, forKey: .limit)
        try values.encode(tokenBudget, forKey: .tokenBudget)
    }
}

nonisolated struct MemoryRetrievalScoreComponents: Codable, Equatable, Sendable {
    var semantic: Double
    var lexical: Double
    var recency: Double
    var importance: Double
    var verification: Double
    var taskRelevance: Double

    init(
        semantic: Double = 0,
        lexical: Double = 0,
        recency: Double = 0,
        importance: Double = 0,
        verification: Double = 0,
        taskRelevance: Double = 0
    ) {
        self.semantic = MemoryValidation.clampedUnitInterval(semantic)
        self.lexical = MemoryValidation.clampedUnitInterval(lexical)
        self.recency = MemoryValidation.clampedUnitInterval(recency)
        self.importance = MemoryValidation.clampedUnitInterval(importance)
        self.verification = MemoryValidation.clampedUnitInterval(verification)
        self.taskRelevance = MemoryValidation.clampedUnitInterval(taskRelevance)
    }
}

nonisolated struct MemoryRetrievalResult: Codable, Equatable, Sendable {
    var memory: MemoryRecord
    private(set) var score: Double
    var scoreComponents: MemoryRetrievalScoreComponents
    var matchedEvidenceIDs: [UUID]

    init(
        memory: MemoryRecord,
        score: Double,
        scoreComponents: MemoryRetrievalScoreComponents = MemoryRetrievalScoreComponents(),
        matchedEvidenceIDs: [UUID] = []
    ) {
        self.memory = memory
        self.score = MemoryValidation.clampedUnitInterval(score)
        self.scoreComponents = scoreComponents
        self.matchedEvidenceIDs = matchedEvidenceIDs
    }

    private enum CodingKeys: String, CodingKey {
        case memory
        case score
        case scoreComponents
        case matchedEvidenceIDs
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            memory: try values.decode(MemoryRecord.self, forKey: .memory),
            score: try values.decode(Double.self, forKey: .score),
            scoreComponents: try values.decode(
                MemoryRetrievalScoreComponents.self,
                forKey: .scoreComponents
            ),
            matchedEvidenceIDs: try values.decode([UUID].self, forKey: .matchedEvidenceIDs)
        )
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(memory, forKey: .memory)
        try values.encode(score, forKey: .score)
        try values.encode(scoreComponents, forKey: .scoreComponents)
        try values.encode(matchedEvidenceIDs, forKey: .matchedEvidenceIDs)
    }
}
