import Foundation

actor MemoryExtractionCoordinator {
    private let repository: any MemoryRepository
    private let eventRepository: any MemoryEventRepository
    private let extractionService: any MemoryExtractionService
    private let mutationManager: MemoryMutationManager
    private let now: @Sendable () -> Date
    private let locale: @Sendable () -> Locale

    init(
        repository: any MemoryRepository,
        eventRepository: any MemoryEventRepository,
        extractionService: any MemoryExtractionService,
        mutationManager: MemoryMutationManager,
        now: @escaping @Sendable () -> Date = { Date() },
        locale: @escaping @Sendable () -> Locale = { .current }
    ) {
        self.repository = repository
        self.eventRepository = eventRepository
        self.extractionService = extractionService
        self.mutationManager = mutationManager
        self.now = now
        self.locale = locale
    }

    func extractAndApplyRecentEvents(
        limit: Int,
        userID: UUID? = nil,
        sessionID: UUID? = nil
    ) async throws -> [MemoryExtractionApplicationResult] {
        let events = try await eventRepository.fetchEvents(limit: limit)
        return try await extractAndApply(
            events: events,
            userID: userID,
            sessionID: sessionID
        )
    }

    func extractAndApply(
        events: [MemoryEvent],
        userID: UUID? = nil,
        sessionID: UUID? = nil
    ) async throws -> [MemoryExtractionApplicationResult] {
        guard !events.isEmpty else { return [] }

        let timestamp = now()
        let activeMemories = try await repository.fetchProfile(
            category: nil,
            status: .active
        )
        let request = MemoryExtractionContract.makeRequest(
            userID: userID,
            sessionID: sessionID,
            events: events,
            activeMemories: activeMemories,
            now: timestamp,
            locale: locale()
        )
        let response = try await extractionService.extract(request: request)
        let mutations = try MemoryExtractionContract.makeMutations(
            from: response,
            request: request
        )

        var results: [MemoryExtractionApplicationResult] = []
        for mutation in mutations {
            let outcome = await mutationManager.apply(
                mutation,
                authority: .automated
            )
            results.append(
                MemoryExtractionApplicationResult(
                    mutationID: mutation.id,
                    outcome: outcome
                )
            )
        }
        return results
    }
}
