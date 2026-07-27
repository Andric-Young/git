import Foundation

nonisolated struct MockMemoryExtractionService: MemoryExtractionService {
    var response: MemoryExtractionResponseDTO
    var delayNanoseconds: UInt64

    init(
        response: MemoryExtractionResponseDTO = MemoryExtractionResponseDTO(proposedMutations: []),
        delayNanoseconds: UInt64 = 0
    ) {
        self.response = response
        self.delayNanoseconds = delayNanoseconds
    }

    func extract(
        request: MemoryExtractionRequestDTO
    ) async throws -> MemoryExtractionResponseDTO {
        if delayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: delayNanoseconds)
        }
        try Task.checkCancellation()
        return response
    }
}
