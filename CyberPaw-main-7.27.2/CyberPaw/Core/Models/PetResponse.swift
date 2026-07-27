import Foundation

nonisolated struct PetResponse: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var message: String
    var suggestedPetState: PetState
    var createdAt: Date
    var sections: [CompanionSectionDTO]
    var turn: CompanionTurnDTO
    var sticker: CompanionStickerDTO?

    init(
        id: UUID = UUID(),
        message: String,
        suggestedPetState: PetState = .idle,
        createdAt: Date = Date(),
        sections: [CompanionSectionDTO] = [],
        turn: CompanionTurnDTO = CompanionTurnDTO(isComplete: true, reason: "complete", pendingMessage: ""),
        sticker: CompanionStickerDTO? = nil
    ) {
        self.id = id
        self.message = message
        self.suggestedPetState = suggestedPetState
        self.createdAt = createdAt
        self.sections = sections
        self.turn = turn
        self.sticker = sticker
    }
}
