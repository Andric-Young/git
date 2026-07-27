import Foundation

nonisolated enum PetState: String, Codable, CaseIterable, Identifiable, Sendable {
    case idle
    case focused
    case paused
    case encouraging
    case celebrating
    case sleepy

    var id: String { rawValue }

    var mood: PetMood {
        switch self {
        case .idle: return .idle
        case .focused, .paused: return .focused
        case .encouraging: return .encouraging
        case .celebrating: return .celebrating
        case .sleepy: return .sleepy
        }
    }

    var emoji: String {
        switch self {
        case .idle: return "🐾"
        case .focused, .paused: return "😼"
        case .encouraging: return "🐱"
        case .celebrating: return "🎉"
        case .sleepy: return "😴"
        }
    }

    var label: String {
        switch self {
        case .idle: return "Ready"
        case .focused: return "Focused"
        case .paused: return "Paused"
        case .encouraging: return "Encouraging"
        case .celebrating: return "Celebrating"
        case .sleepy: return "Sleepy"
        }
    }

    var message: String {
        switch self {
        case .idle: return "CyberPaw is nearby and ready for a small win."
        case .focused: return "Focus mode is on. One task, one calm sprint."
        case .paused: return "Your focus session is paused. Ready when you are."
        case .encouraging: return "Something needs attention soon. CyberPaw believes in tiny starts."
        case .celebrating: return "Task complete. That deserves a happy paw bounce."
        case .sleepy: return "Quiet time. CyberPaw will perk up when you return."
        }
    }
}

nonisolated enum PetEvent: Sendable {
    case appOpened
    case focusStarted
    case focusPaused
    case taskDueSoon
    case taskCompleted
    case longInactive
}
