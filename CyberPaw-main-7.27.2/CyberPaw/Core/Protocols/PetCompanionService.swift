import Foundation

protocol PetCompanionService {
    func generatePetResponse(
        userMessage: String,
        taskContext: TaskContext,
        memoryContext: MemoryContext
    ) async throws -> PetResponse

    func generateCompanionResponse(
        request: CompanionMemoryRequest
    ) async throws -> PetResponse

    func fetchStickers() async throws -> [CompanionStickerDTO]
}

extension PetCompanionService {
    func fetchStickers() async throws -> [CompanionStickerDTO] { [] }
    func generateCompanionResponse(
        request: CompanionMemoryRequest
    ) async throws -> PetResponse {
        try await generatePetResponse(
            userMessage: request.userMessage,
            taskContext: request.taskContext,
            memoryContext: .empty
        )
    }
}
