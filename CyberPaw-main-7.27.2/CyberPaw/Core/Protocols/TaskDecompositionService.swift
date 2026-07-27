import Foundation

nonisolated protocol TaskDecompositionService: Sendable {
    func decompose(
        goal: String,
        deadline: Date,
        priority: TaskPriority,
        maxSubtasks: Int
    ) async throws -> [TaskDecompositionSuggestion]
}

nonisolated enum TaskDecompositionServiceError: LocalizedError, Sendable {
    case notConfigured
    case invalidRequest
    case nonHTTPResponse
    case badStatusCode(Int)
    case invalidResponse
    case transport

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Connect CyberPaw to the backend before using AI task breakdown."
        case .invalidRequest:
            return "Enter a goal and a future deadline."
        case .nonHTTPResponse, .badStatusCode, .invalidResponse, .transport:
            return "CyberPaw could not break down this task. Try again."
        }
    }
}
