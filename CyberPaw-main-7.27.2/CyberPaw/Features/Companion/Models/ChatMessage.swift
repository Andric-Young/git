import Foundation

nonisolated enum ChatRole: String, Codable, Sendable {
    case user
    case cyberPaw
}

nonisolated struct ChatMessage: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var role: ChatRole
    var text: String
    var createdAt: Date
    var sticker: CompanionStickerDTO?

    init(id: UUID = UUID(), role: ChatRole, text: String, createdAt: Date = Date(), sticker: CompanionStickerDTO? = nil) {
        self.id = id
        self.role = role
        self.text = text
        self.createdAt = createdAt
        self.sticker = sticker
    }
}
