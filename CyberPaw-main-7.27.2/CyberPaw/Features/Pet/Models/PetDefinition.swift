import Foundation

nonisolated struct PetDefinition: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let displayName: String

    let idleGIF: String
    let encouragingGIF: String
    let celebratingGIF: String
    let focusedGIF: String
    let sleepyGIF: String
}

nonisolated enum PetMood: String, Codable, CaseIterable, Identifiable, Sendable {
    case idle
    case focused
    case encouraging
    case celebrating
    case sleepy

    var id: String { rawValue }
}
