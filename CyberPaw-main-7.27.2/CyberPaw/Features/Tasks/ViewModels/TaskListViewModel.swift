import Foundation
import Combine

@MainActor
final class TaskListViewModel: ObservableObject {
    @Published private(set) var tasks: [TaskItem] = []
    @Published private(set) var isDecomposing = false
    @Published private(set) var smartSchedule: SmartSchedulePlan?
    @Published var errorMessage: String?
    @Published var decompositionErrorMessage: String?
    @Published var scheduleErrorMessage: String?
    @Published var latestCompletionMessage: String?

    private let repository: TaskRepository
    private let smartScheduleRepository: SmartScheduleRepository
    private let rewardRepository: RewardRepository
    private let companionService: PetCompanionService
    private let decompositionService: TaskDecompositionService
    private let petEngine: PetEngine

    init(
        repository: TaskRepository,
        smartScheduleRepository: SmartScheduleRepository,
        rewardRepository: RewardRepository,
        companionService: PetCompanionService,
        decompositionService: TaskDecompositionService,
        petEngine: PetEngine
    ) {
        self.repository = repository
        self.smartScheduleRepository = smartScheduleRepository
        self.rewardRepository = rewardRepository
        self.companionService = companionService
        self.decompositionService = decompositionService
        self.petEngine = petEngine
        Task {
            await loadTasks()
            await loadSmartSchedule()
        }
    }

    var prioritizedTasks: [TaskItem] {
        TaskPrioritizer.prioritized(tasks)
    }

    func clearCompletionFeedback() {
        latestCompletionMessage = nil
    }

    func loadTasks() async {
        do {
            tasks = try await repository.fetchTasks()
            errorMessage = nil
        } catch {
            errorMessage = "Could not load tasks."
        }
    }

    func save(draft: TaskDraft) {
        Task {
            do {
                let now = Date()
                let task = TaskItem(
                    id: draft.id ?? UUID(),
                    title: draft.title.trimmingCharacters(in: .whitespacesAndNewlines),
                    description: draft.description.trimmingCharacters(in: .whitespacesAndNewlines),
                    deadline: draft.deadline,
                    priority: draft.priority,
                    isCompleted: draft.isCompleted,
                    createdAt: draft.createdAt ?? now,
                    updatedAt: now
                )
                try await repository.saveTask(task)
                latestCompletionMessage = nil
                await loadTasks()
            } catch {
                errorMessage = "Could not save task."
            }
        }
    }

    func decomposeTask(_ task: TaskItem) async -> [TaskDecompositionSuggestion] {
        guard task.deadline > Date() else {
            decompositionErrorMessage = "Update this task with a future deadline before breaking it down."
            return []
        }

        isDecomposing = true
        decompositionErrorMessage = nil
        defer { isDecomposing = false }

        let goal = task.description.isEmpty
            ? task.title
            : "\(task.title)\nDetails: \(task.description)"

        do {
            return try await decompositionService.decompose(
                goal: String(goal.prefix(1000)),
                deadline: task.deadline,
                priority: task.priority,
                maxSubtasks: 8
            )
        } catch is CancellationError {
            return []
        } catch let error as LocalizedError {
            decompositionErrorMessage = error.errorDescription ?? "CyberPaw could not break down this task."
            return []
        } catch {
            decompositionErrorMessage = "CyberPaw could not break down this task. Try again."
            return []
        }
    }

    func saveDecomposedTasks(_ suggestions: [TaskDecompositionSuggestion]) async -> Bool {
        guard !suggestions.isEmpty else { return false }

        do {
            let now = Date()
            for suggestion in suggestions {
                let task = TaskItem(
                    id: suggestion.id,
                    title: suggestion.title,
                    description: suggestion.details,
                    deadline: suggestion.deadline,
                    priority: suggestion.priority,
                    isCompleted: false,
                    createdAt: now,
                    updatedAt: now
                )
                try await repository.saveTask(task)
            }
            latestCompletionMessage = nil
            await loadTasks()
            return true
        } catch {
            decompositionErrorMessage = "Could not save all task steps. Try again."
            return false
        }
    }

    func loadSmartSchedule() async {
        do {
            smartSchedule = try await smartScheduleRepository.fetchPlan()
            scheduleErrorMessage = nil
        } catch {
            scheduleErrorMessage = "Could not load the saved schedule."
        }
    }

    func saveSmartSchedule(_ plan: SmartSchedulePlan) async -> Bool {
        do {
            try await smartScheduleRepository.savePlan(plan)
            smartSchedule = plan
            scheduleErrorMessage = nil
            return true
        } catch {
            scheduleErrorMessage = "Could not save this schedule."
            return false
        }
    }

    func delete(at offsets: IndexSet) {
        delete(prioritizedTasks, at: offsets)
    }

    func delete(_ visibleTasks: [TaskItem], at offsets: IndexSet) {
        Task {
            do {
                for index in offsets {
                    try await repository.deleteTask(id: visibleTasks[index].id)
                }
                await loadTasks()
            } catch {
                errorMessage = "Could not delete task."
            }
        }
    }

    func toggleCompletion(for task: TaskItem) {
        updateCompletion(for: task, isCompleted: !task.isCompleted)
    }

    func markComplete(for task: TaskItem, completion: (() -> Void)? = nil) {
        updateCompletion(for: task, isCompleted: true, completion: completion)
    }

    private func updateCompletion(for task: TaskItem, isCompleted: Bool, completion: (() -> Void)? = nil) {
        guard task.isCompleted != isCompleted else {
            completion?()
            return
        }

        Task {
            do {
                var updated = task
                updated.isCompleted = isCompleted
                updated.updatedAt = Date()
                try await repository.saveTask(updated)

                if updated.isCompleted {
                    _ = try await rewardRepository.recordTaskCompletion(taskId: updated.id, completedAt: updated.updatedAt)
                    petEngine.handle(.taskCompleted)
                    latestCompletionMessage = try await companionService.generatePetResponse(
                        userMessage: "I completed \(updated.title)",
                        taskContext: TaskPrioritizer.makeContext(from: tasks),
                        memoryContext: .empty
                    ).message
                } else {
                    latestCompletionMessage = nil
                }
                await loadTasks()
                completion?()
            } catch {
                errorMessage = "Could not update task."
            }
        }
    }
}

struct TaskDraft: Equatable {
    var id: UUID?
    var title: String
    var description: String
    var deadline: Date
    var priority: TaskPriority
    var isCompleted: Bool
    var createdAt: Date?

    static func empty() -> TaskDraft {
        TaskDraft(
            id: nil,
            title: "",
            description: "",
            deadline: Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date(),
            priority: .medium,
            isCompleted: false,
            createdAt: nil
        )
    }

    init(task: TaskItem) {
        self.id = task.id
        self.title = task.title
        self.description = task.description
        self.deadline = task.deadline
        self.priority = task.priority
        self.isCompleted = task.isCompleted
        self.createdAt = task.createdAt
    }

    init(
        id: UUID?,
        title: String,
        description: String,
        deadline: Date,
        priority: TaskPriority,
        isCompleted: Bool,
        createdAt: Date?
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.deadline = deadline
        self.priority = priority
        self.isCompleted = isCompleted
        self.createdAt = createdAt
    }
}
