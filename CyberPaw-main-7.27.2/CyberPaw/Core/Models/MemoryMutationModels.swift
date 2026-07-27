import Foundation

nonisolated enum MemoryMutationOperation: String, Codable, CaseIterable, Identifiable, Sendable {
    case ignore = "IGNORE"
    case append = "APPEND"
    case merge = "MERGE"
    case replace = "REPLACE"
    case expire = "EXPIRE"
    case delete = "DELETE"

    var id: String { rawValue }
}

nonisolated struct MemoryMutation: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var operation: MemoryMutationOperation
    var targetMemoryID: UUID?
    var proposedMemory: MemoryRecord?
    var evidence: [MemoryEvidence]
    var rationale: String?
    let createdAt: Date

    init(
        id: UUID = UUID(),
        operation: MemoryMutationOperation,
        targetMemoryID: UUID? = nil,
        proposedMemory: MemoryRecord? = nil,
        evidence: [MemoryEvidence] = [],
        rationale: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.operation = operation
        self.targetMemoryID = targetMemoryID
        self.proposedMemory = proposedMemory
        self.evidence = evidence
        self.rationale = rationale
        self.createdAt = createdAt
    }
}

nonisolated struct MemorySuppressionRule: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var kind: MemoryKind?
    var canonicalKey: String?
    var reason: String?
    let createdAt: Date
    var expiresAt: Date?

    init(
        id: UUID = UUID(),
        kind: MemoryKind? = nil,
        canonicalKey: String? = nil,
        reason: String? = nil,
        createdAt: Date = Date(),
        expiresAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.canonicalKey = canonicalKey
        self.reason = reason
        self.createdAt = createdAt
        self.expiresAt = expiresAt
    }

    var hasValidScope: Bool {
        kind != nil
            || !(canonicalKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    var hasValidTemporalInterval: Bool {
        MemoryValidation.isValidInterval(from: createdAt, until: expiresAt)
    }

    func isActive(at date: Date = Date()) -> Bool {
        guard hasValidScope, hasValidTemporalInterval, createdAt <= date else {
            return false
        }
        return expiresAt.map { date < $0 } ?? true
    }

    func suppresses(_ memory: MemoryRecord, at date: Date = Date()) -> Bool {
        guard isActive(at: date) else { return false }
        let kindMatches = kind.map { $0 == memory.kind } ?? true
        let keyMatches = canonicalKey.map { $0 == memory.canonicalKey } ?? true
        return kindMatches && keyMatches
    }
}
