import Foundation

actor LocalMemoryEventRepository: MemoryEventRepository {
    private let storage: FileStorageStore
    private let key = "memory_events"

    init(storage: FileStorageStore) {
        self.storage = storage
    }

    func saveEvent(_ event: MemoryEvent) async throws {
        var events = try loadEvents()
        if let index = events.firstIndex(where: { $0.id == event.id }) {
            events[index] = event
        } else {
            events.append(event)
        }
        events.sort(by: Self.eventOrdering)
        try storage.save(events, key: key)
    }

    func fetchEvents(limit: Int? = nil) async throws -> [MemoryEvent] {
        let events = try loadEvents().sorted(by: Self.eventOrdering)
        guard let limit else { return events }
        return Array(events.suffix(max(0, limit)))
    }

    func fetchEvents(
        sourceType: MemorySourceType,
        sourceObjectID: UUID
    ) async throws -> [MemoryEvent] {
        try loadEvents()
            .filter { $0.sourceType == sourceType && $0.sourceObjectID == sourceObjectID }
            .sorted(by: Self.eventOrdering)
    }

    func deleteEvents(occurredIn range: DateInterval) async throws -> MemoryEventDeletionResult {
        let timestamp = Date()
        var events = try loadEvents()
        let deletedIDs = events
            .filter { range.contains($0.occurredAt) }
            .map(\.id)
            .sorted { $0.uuidString < $1.uuidString }
        guard !deletedIDs.isEmpty else {
            return MemoryEventDeletionResult(deletedEventIDs: [], performedAt: timestamp)
        }
        let deletedSet = Set(deletedIDs)
        events.removeAll { deletedSet.contains($0.id) }
        try storage.save(events.sorted(by: Self.eventOrdering), key: key)
        return MemoryEventDeletionResult(deletedEventIDs: deletedIDs, performedAt: timestamp)
    }

    private func loadEvents() throws -> [MemoryEvent] {
        try storage.load([MemoryEvent].self, key: key, default: [])
    }

    private static func eventOrdering(_ lhs: MemoryEvent, _ rhs: MemoryEvent) -> Bool {
        if lhs.occurredAt != rhs.occurredAt {
            return lhs.occurredAt < rhs.occurredAt
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}
