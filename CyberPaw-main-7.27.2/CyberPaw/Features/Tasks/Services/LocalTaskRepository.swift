import Foundation

final class LocalTaskRepository: TaskRepository {
    private let storage: FileStorageStore
    private let memoryEventRepository: MemoryEventRepository?
    private let key = "tasks"

    init(storage: FileStorageStore, memoryEventRepository: MemoryEventRepository? = nil) {
        self.storage = storage
        self.memoryEventRepository = memoryEventRepository
    }

    func fetchTasks() async throws -> [TaskItem] {
        let tasks = try storage.load([TaskItem].self, key: key, default: [])
        if tasks.isEmpty {
            let demoTasks = MockDataFactory.demoTasks()
            try storage.save(demoTasks, key: key)
            return demoTasks
        }
        return tasks
    }

    func saveTask(_ task: TaskItem) async throws {
        var tasks = try await fetchTasks()
        let previous = tasks.first { $0.id == task.id }
        if let index = tasks.firstIndex(where: { $0.id == task.id }) {
            tasks[index] = task
        } else {
            tasks.append(task)
        }
        try storage.save(tasks, key: key)
        try await emitMemoryEvents(for: task, previous: previous)
    }

    func deleteTask(id: UUID) async throws {
        var tasks = try await fetchTasks()
        tasks.removeAll { $0.id == id }
        try storage.save(tasks, key: key)
    }

    private func emitMemoryEvents(for task: TaskItem, previous: TaskItem?) async throws {
        guard let memoryEventRepository else { return }

        if let previous {
            var changedFields: [String] = []
            if previous.title != task.title { changedFields.append("title") }
            if previous.description != task.description { changedFields.append("description") }
            if previous.priority != task.priority { changedFields.append("priority") }
            if previous.isCompleted != task.isCompleted { changedFields.append("completion") }

            if previous.deadline != task.deadline {
                try await memoryEventRepository.saveEvent(
                    makeTaskEvent(
                        kind: .taskDeadlineChanged,
                        task: task,
                        payload: .taskUpdate(
                            title: task.title,
                            changedFields: ["deadline"],
                            oldDeadline: previous.deadline,
                            newDeadline: task.deadline,
                            isCompleted: task.isCompleted
                        )
                    )
                )
            }

            if !previous.isCompleted && task.isCompleted {
                try await memoryEventRepository.saveEvent(
                    makeTaskEvent(
                        kind: .taskCompleted,
                        task: task,
                        payload: taskSnapshotPayload(for: task)
                    )
                )
            } else if !changedFields.isEmpty {
                try await memoryEventRepository.saveEvent(
                    makeTaskEvent(
                        kind: .taskUpdated,
                        task: task,
                        payload: .taskUpdate(
                            title: task.title,
                            changedFields: changedFields,
                            oldDeadline: previous.deadline,
                            newDeadline: task.deadline,
                            isCompleted: task.isCompleted
                        )
                    )
                )
            }
        } else {
            try await memoryEventRepository.saveEvent(
                makeTaskEvent(
                    kind: .taskCreated,
                    task: task,
                    payload: taskSnapshotPayload(for: task)
                )
            )
        }
    }

    private func makeTaskEvent(
        kind: MemoryEventKind,
        task: TaskItem,
        payload: MemoryEventPayload
    ) -> MemoryEvent {
        MemoryEvent(
            kind: kind,
            sourceType: .task,
            sourceObjectID: task.id,
            occurredAt: task.updatedAt,
            payload: payload,
            sensitivity: MemoryEventSensitivityClassifier.classifyTask(
                title: task.title,
                description: task.description
            )
        )
    }

    private func taskSnapshotPayload(for task: TaskItem) -> MemoryEventPayload {
        .taskSnapshot(
            title: task.title,
            descriptionSnippet: MemoryEventSensitivityClassifier.snippet(task.description),
            deadline: task.deadline,
            priority: task.priority,
            isCompleted: task.isCompleted
        )
    }
}
