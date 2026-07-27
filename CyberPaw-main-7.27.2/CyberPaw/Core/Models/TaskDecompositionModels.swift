import Foundation

nonisolated struct TaskDecompositionSuggestion: Identifiable, Equatable, Sendable {
    let id: UUID
    var title: String
    var details: String
    var deadline: Date
    var priority: TaskPriority
    var rationale: String

    init(
        id: UUID = UUID(),
        title: String,
        details: String,
        deadline: Date,
        priority: TaskPriority,
        rationale: String = ""
    ) {
        self.id = id
        self.title = title
        self.details = details
        self.deadline = deadline
        self.priority = priority
        self.rationale = rationale
    }

}
