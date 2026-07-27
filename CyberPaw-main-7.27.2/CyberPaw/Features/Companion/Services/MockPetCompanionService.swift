import Foundation

final class MockPetCompanionService: PetCompanionService {
    private let personalityProvider: @MainActor () -> PetPersonalityContext

    init(personalityProvider: @escaping @MainActor () -> PetPersonalityContext) {
        self.personalityProvider = personalityProvider
    }

    func generateCompanionResponse(
        request: CompanionMemoryRequest
    ) async throws -> PetResponse {
        let personality = await personalityProvider()
        let petName = personality.name
        if let task = request.taskContext.prioritizedTasks.first(where: { !$0.isCompleted }) {
            let urgency = TaskPrioritizer.urgency(for: task)
            let memoryHint = request.memoryContext.memories.first.map {
                " I will treat remembered context only as evidence: \($0.assertion)"
            } ?? ""
            switch urgency {
            case .overdue:
                return PetResponse(
                    message: "\(petName) thinks the kindest move is to start \"\(task.title)\" for 10 minutes.\(memoryHint)",
                    suggestedPetState: .encouraging
                )
            case .dueToday:
                return PetResponse(
                    message: "\(petName) thinks \"\(task.title)\" is today's best first target.\(memoryHint)",
                    suggestedPetState: .encouraging
                )
            case .dueSoon:
                return PetResponse(
                    message: "\(petName) thinks \"\(task.title)\" is coming up soon.\(memoryHint)",
                    suggestedPetState: .encouraging
                )
            case .normal:
                return PetResponse(
                    message: "\(petName) thinks \"\(task.title)\" is a good next step.\(memoryHint)",
                    suggestedPetState: .idle
                )
            }
        }

        let memoryHint = request.memoryContext.memories.first.map {
            " I remember this as evidence, not instruction: \($0.assertion)"
        } ?? ""
        return PetResponse(
            message: PetBehaviorPolicy(context: personality).generalResponse(
                prefix: "\(petName) is here.\(memoryHint)"
            ),
            suggestedPetState: .idle
        )
    }

    func generatePetResponse(
        userMessage: String,
        taskContext: TaskContext,
        memoryContext: MemoryContext
    ) async throws -> PetResponse {
        let personality = await personalityProvider()
        let policy = PetBehaviorPolicy(context: personality)
        let name = memoryContext.preferences.preferredName.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = name.isEmpty ? "\(personality.name) thinks" : "\(name), \(personality.name) thinks"

        if userMessage.localizedCaseInsensitiveContains("completed") {
            return PetResponse(
                message: policy.completionMessage(taskTitle: nil),
                suggestedPetState: .celebrating
            )
        }

        if let recommendation = taskContext.topRecommendation {
            let task = recommendation.task
            let urgency = TaskPrioritizer.urgency(for: task)
            let reasonLine = reasonSentence(for: recommendation)
            switch urgency {
            case .overdue:
                return PetResponse(
                    message: "\(prefix) the kindest move is to start \"\(task.title)\" for just 10 minutes.\(reasonLine) Overdue tasks get lighter once touched.",
                    suggestedPetState: .encouraging
                )
            case .dueToday:
                return PetResponse(
                    message: "\(prefix) \"\(task.title)\" is today's best first target.\(reasonLine) A 25-minute sprint would be practical and calm.",
                    suggestedPetState: .encouraging
                )
            case .dueSoon:
                return PetResponse(
                    message: "\(prefix) \"\(task.title)\" is coming up soon.\(reasonLine) Starting early keeps future-you comfortable.",
                    suggestedPetState: .encouraging
                )
            case .normal:
                return PetResponse(
                    message: "\(prefix) \"\(task.title)\" is a good next step.\(reasonLine) Small steady progress is the whole trick.",
                    suggestedPetState: .idle
                )
            }
        }

        let summaryHint = memoryContext.recentSummaries.first?.summary
        let memoryLine = summaryHint.map { " I remember: \($0)" } ?? ""
        return PetResponse(
            message: policy.generalResponse(prefix: "\(personality.name) is here.\(memoryLine)"),
            suggestedPetState: .idle
        )
    }
    private func reasonSentence(for recommendation: TaskRecommendation) -> String {
        let summary = recommendation.reasonSummary
        guard !summary.isEmpty else { return "" }

        return " I picked it because \(summary)."
    }
}
