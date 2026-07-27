import Foundation

nonisolated final class BackendTaskDecompositionService: TaskDecompositionService, @unchecked Sendable {
    private struct RequestDTO: Encodable {
        let userID: UUID?
        let goal: String
        let deadline: Date
        let priority: String
        let maxSubtasks: Int
        let currentTimestamp: Date
        let localeIdentifier: String
    }

    private struct ResponseDTO: Decodable {
        let subtasks: [SubtaskDTO]
    }

    private struct SubtaskDTO: Decodable {
        let title: String
        let description: String
        let suggestedDeadline: Date
        let priority: String
        let rationale: String
    }

    private let endpointURL: URL
    private let session: URLSession
    private let timeout: TimeInterval
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let configuration: BackendClientConfiguration

    init(
        configuration: BackendClientConfiguration,
        session: URLSession = .shared,
        timeout: TimeInterval = 30
    ) {
        self.endpointURL = configuration.baseURL.appendingPathComponent("v1/tasks/decompose")
        self.session = session
        self.timeout = timeout
        self.configuration = configuration

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    func decompose(
        goal: String,
        deadline: Date,
        priority: TaskPriority,
        maxSubtasks: Int
    ) async throws -> [TaskDecompositionSuggestion] {
        let normalizedGoal = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalizedGoal.count >= 3, deadline > Date() else {
            throw TaskDecompositionServiceError.invalidRequest
        }

        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        configuration.applyHeaders(to: &request)
        request.httpBody = try encoder.encode(
            RequestDTO(
                userID: configuration.userID,
                goal: normalizedGoal,
                deadline: deadline,
                priority: apiValue(for: priority),
                maxSubtasks: min(max(maxSubtasks, 2), 8),
                currentTimestamp: Date(),
                localeIdentifier: Locale.current.identifier
            )
        )

        do {
            let (data, response) = try await session.data(for: request)
            try Task.checkCancellation()

            guard let httpResponse = response as? HTTPURLResponse else {
                throw TaskDecompositionServiceError.nonHTTPResponse
            }
            guard (200..<300).contains(httpResponse.statusCode) else {
                throw TaskDecompositionServiceError.badStatusCode(httpResponse.statusCode)
            }

            let responseDTO = try decoder.decode(ResponseDTO.self, from: data)
            let suggestions = try responseDTO.subtasks.map { item in
                guard let mappedPriority = taskPriority(for: item.priority) else {
                    throw TaskDecompositionServiceError.invalidResponse
                }
                return TaskDecompositionSuggestion(
                    title: item.title,
                    details: item.description,
                    deadline: item.suggestedDeadline,
                    priority: mappedPriority,
                    rationale: item.rationale
                )
            }
            guard !suggestions.isEmpty else {
                throw TaskDecompositionServiceError.invalidResponse
            }
            return suggestions
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as TaskDecompositionServiceError {
            throw error
        } catch is DecodingError {
            throw TaskDecompositionServiceError.invalidResponse
        } catch {
            throw TaskDecompositionServiceError.transport
        }
    }

    private func apiValue(for priority: TaskPriority) -> String {
        switch priority {
        case .low: return "low"
        case .medium: return "medium"
        case .high: return "high"
        case .urgent: return "urgent"
        }
    }

    private func taskPriority(for value: String) -> TaskPriority? {
        switch value.lowercased() {
        case "low": return .low
        case "medium": return .medium
        case "high": return .high
        case "urgent": return .urgent
        default: return nil
        }
    }
}

nonisolated struct UnavailableTaskDecompositionService: TaskDecompositionService {
    func decompose(
        goal: String,
        deadline: Date,
        priority: TaskPriority,
        maxSubtasks: Int
    ) async throws -> [TaskDecompositionSuggestion] {
        throw TaskDecompositionServiceError.notConfigured
    }
}
