import Foundation

nonisolated enum MemoryEventKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case conversationMessage
    case taskCreated
    case taskUpdated
    case taskCompleted
    case taskDeadlineChanged
    case focusSessionCompleted
    case rewardStateChanged
    case rewardMilestone
    case memoryProfileConfirmed
    case memoryProfileEdited

    var id: String { rawValue }
}

nonisolated enum MemoryEventPayload: Codable, Equatable, Sendable {
    case conversationMessage(role: String, textSnippet: String, characterCount: Int)
    case taskSnapshot(
        title: String,
        descriptionSnippet: String?,
        deadline: Date,
        priority: TaskPriority,
        isCompleted: Bool
    )
    case taskUpdate(
        title: String,
        changedFields: [String],
        oldDeadline: Date?,
        newDeadline: Date?,
        isCompleted: Bool
    )
    case focusOutcome(taskID: UUID?, durationSeconds: Int, wasCompleted: Bool)
    case rewardState(totalCompletedTasks: Int, currentStreak: Int, milestone: String?)
    case memoryProfile(memoryID: UUID, kind: MemoryKind, canonicalKey: String)

    private enum CodingKeys: String, CodingKey {
        case type
        case role
        case textSnippet
        case characterCount
        case title
        case descriptionSnippet
        case deadline
        case priority
        case isCompleted
        case changedFields
        case oldDeadline
        case newDeadline
        case taskID
        case durationSeconds
        case wasCompleted
        case totalCompletedTasks
        case currentStreak
        case milestone
        case memoryID
        case kind
        case canonicalKey
    }

    private enum PayloadType: String, Codable {
        case conversationMessage
        case taskSnapshot
        case taskUpdate
        case focusOutcome
        case rewardState
        case memoryProfile
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        switch try values.decode(PayloadType.self, forKey: .type) {
        case .conversationMessage:
            self = .conversationMessage(
                role: try values.decode(String.self, forKey: .role),
                textSnippet: try values.decode(String.self, forKey: .textSnippet),
                characterCount: try values.decode(Int.self, forKey: .characterCount)
            )
        case .taskSnapshot:
            self = .taskSnapshot(
                title: try values.decode(String.self, forKey: .title),
                descriptionSnippet: try values.decodeIfPresent(String.self, forKey: .descriptionSnippet),
                deadline: try values.decode(Date.self, forKey: .deadline),
                priority: try values.decode(TaskPriority.self, forKey: .priority),
                isCompleted: try values.decode(Bool.self, forKey: .isCompleted)
            )
        case .taskUpdate:
            self = .taskUpdate(
                title: try values.decode(String.self, forKey: .title),
                changedFields: try values.decode([String].self, forKey: .changedFields),
                oldDeadline: try values.decodeIfPresent(Date.self, forKey: .oldDeadline),
                newDeadline: try values.decodeIfPresent(Date.self, forKey: .newDeadline),
                isCompleted: try values.decode(Bool.self, forKey: .isCompleted)
            )
        case .focusOutcome:
            self = .focusOutcome(
                taskID: try values.decodeIfPresent(UUID.self, forKey: .taskID),
                durationSeconds: try values.decode(Int.self, forKey: .durationSeconds),
                wasCompleted: try values.decode(Bool.self, forKey: .wasCompleted)
            )
        case .rewardState:
            self = .rewardState(
                totalCompletedTasks: try values.decode(Int.self, forKey: .totalCompletedTasks),
                currentStreak: try values.decode(Int.self, forKey: .currentStreak),
                milestone: try values.decodeIfPresent(String.self, forKey: .milestone)
            )
        case .memoryProfile:
            self = .memoryProfile(
                memoryID: try values.decode(UUID.self, forKey: .memoryID),
                kind: try values.decode(MemoryKind.self, forKey: .kind),
                canonicalKey: try values.decode(String.self, forKey: .canonicalKey)
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .conversationMessage(role, textSnippet, characterCount):
            try values.encode(PayloadType.conversationMessage, forKey: .type)
            try values.encode(role, forKey: .role)
            try values.encode(textSnippet, forKey: .textSnippet)
            try values.encode(characterCount, forKey: .characterCount)
        case let .taskSnapshot(title, descriptionSnippet, deadline, priority, isCompleted):
            try values.encode(PayloadType.taskSnapshot, forKey: .type)
            try values.encode(title, forKey: .title)
            try values.encodeIfPresent(descriptionSnippet, forKey: .descriptionSnippet)
            try values.encode(deadline, forKey: .deadline)
            try values.encode(priority, forKey: .priority)
            try values.encode(isCompleted, forKey: .isCompleted)
        case let .taskUpdate(title, changedFields, oldDeadline, newDeadline, isCompleted):
            try values.encode(PayloadType.taskUpdate, forKey: .type)
            try values.encode(title, forKey: .title)
            try values.encode(changedFields, forKey: .changedFields)
            try values.encodeIfPresent(oldDeadline, forKey: .oldDeadline)
            try values.encodeIfPresent(newDeadline, forKey: .newDeadline)
            try values.encode(isCompleted, forKey: .isCompleted)
        case let .focusOutcome(taskID, durationSeconds, wasCompleted):
            try values.encode(PayloadType.focusOutcome, forKey: .type)
            try values.encodeIfPresent(taskID, forKey: .taskID)
            try values.encode(durationSeconds, forKey: .durationSeconds)
            try values.encode(wasCompleted, forKey: .wasCompleted)
        case let .rewardState(totalCompletedTasks, currentStreak, milestone):
            try values.encode(PayloadType.rewardState, forKey: .type)
            try values.encode(totalCompletedTasks, forKey: .totalCompletedTasks)
            try values.encode(currentStreak, forKey: .currentStreak)
            try values.encodeIfPresent(milestone, forKey: .milestone)
        case let .memoryProfile(memoryID, kind, canonicalKey):
            try values.encode(PayloadType.memoryProfile, forKey: .type)
            try values.encode(memoryID, forKey: .memoryID)
            try values.encode(kind, forKey: .kind)
            try values.encode(canonicalKey, forKey: .canonicalKey)
        }
    }
}

nonisolated struct MemoryEvent: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let userID: UUID?
    let sessionID: UUID?
    let kind: MemoryEventKind
    let sourceType: MemorySourceType
    let sourceObjectID: UUID
    let occurredAt: Date
    let payload: MemoryEventPayload
    let sensitivity: MemorySensitivity

    init(
        id: UUID? = nil,
        userID: UUID? = nil,
        sessionID: UUID? = nil,
        kind: MemoryEventKind,
        sourceType: MemorySourceType,
        sourceObjectID: UUID,
        occurredAt: Date,
        payload: MemoryEventPayload,
        sensitivity: MemorySensitivity = .low
    ) {
        self.userID = userID
        self.sessionID = sessionID
        self.kind = kind
        self.sourceType = sourceType
        self.sourceObjectID = sourceObjectID
        self.occurredAt = occurredAt
        self.payload = payload
        self.sensitivity = sensitivity
        self.id = id ?? Self.stableID(
            kind: kind,
            sourceType: sourceType,
            sourceObjectID: sourceObjectID,
            occurredAt: occurredAt
        )
    }

    var sourceReference: MemorySourceReference {
        MemorySourceReference(
            sourceType: sourceType,
            sourceID: id,
            sessionID: sessionID,
            occurredAt: occurredAt
        )
    }

    static func stableID(
        kind: MemoryEventKind,
        sourceType: MemorySourceType,
        sourceObjectID: UUID,
        occurredAt: Date
    ) -> UUID {
        StableMemoryEventID.make(
            seed: "\(kind.rawValue)|\(sourceType.rawValue)|\(sourceObjectID.uuidString)|\(occurredAt.timeIntervalSince1970)"
        )
    }
}

nonisolated enum MemoryEventSensitivityClassifier {
    static func classifyConversationText(_ text: String) -> MemorySensitivity {
        let lowercased = text.lowercased()
        let restrictedTokens = ["password", "ssn", "social security", "credit card", "bank account"]
        if restrictedTokens.contains(where: lowercased.contains) {
            return .restricted
        }

        let highTokens = ["diagnosis", "medication", "therapy", "salary", "address"]
        if highTokens.contains(where: lowercased.contains) {
            return .high
        }

        return text.count > 160 ? .moderate : .low
    }

    static func classifyTask(title: String, description: String) -> MemorySensitivity {
        classifyConversationText("\(title) \(description)")
    }

    static func snippet(_ text: String, limit: Int = 160) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(limit))
    }
}

private nonisolated enum StableMemoryEventID {
    static func make(seed: String) -> UUID {
        let bytes = Array(seed.utf8)
        let first = fnv1a64(bytes: bytes, offset: 0xcbf29ce484222325)
        let second = fnv1a64(bytes: bytes.reversed(), offset: 0x84222325cbf29ce4)
        var uuid = uuid_t(
            UInt8((first >> 56) & 0xff),
            UInt8((first >> 48) & 0xff),
            UInt8((first >> 40) & 0xff),
            UInt8((first >> 32) & 0xff),
            UInt8((first >> 24) & 0xff),
            UInt8((first >> 16) & 0xff),
            UInt8((first >> 8) & 0xff),
            UInt8(first & 0xff),
            UInt8((second >> 56) & 0xff),
            UInt8((second >> 48) & 0xff),
            UInt8((second >> 40) & 0xff),
            UInt8((second >> 32) & 0xff),
            UInt8((second >> 24) & 0xff),
            UInt8((second >> 16) & 0xff),
            UInt8((second >> 8) & 0xff),
            UInt8(second & 0xff)
        )
        uuid.6 = (uuid.6 & 0x0f) | 0x50
        uuid.8 = (uuid.8 & 0x3f) | 0x80
        return UUID(uuid: uuid)
    }

    private static func fnv1a64(bytes: some Sequence<UInt8>, offset: UInt64) -> UInt64 {
        var hash = offset
        for byte in bytes {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return hash
    }
}
