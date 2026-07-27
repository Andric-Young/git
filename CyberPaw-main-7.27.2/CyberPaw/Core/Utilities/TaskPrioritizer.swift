import Foundation

nonisolated enum TaskPrioritizer {
    static let defaultFocusDurationMinutes = 25

    static func urgency(for task: TaskItem, now: Date = Date(), calendar: Calendar = .current) -> DeadlineUrgency {
        if task.deadline < now {
            return .overdue
        }
        if calendar.isDate(task.deadline, inSameDayAs: now) {
            return .dueToday
        }
        let startOfToday = calendar.startOfDay(for: now)
        guard let soonLimit = calendar.date(byAdding: .day, value: 3, to: startOfToday) else {
            return .normal
        }
        return task.deadline <= soonLimit ? .dueSoon : .normal
    }

    static func prioritized(
        _ tasks: [TaskItem],
        signals: TaskRecommendationSignals = .standard,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [TaskItem] {
        let activeRecommendations = recommendations(
            for: tasks,
            signals: signals,
            now: now,
            calendar: calendar
        ).map { $0.task }

        let completedTasks = tasks
            .filter { $0.isCompleted }
            .sorted { $0.updatedAt > $1.updatedAt }

        return activeRecommendations + completedTasks
    }

    static func recommendations(
        for tasks: [TaskItem],
        signals: TaskRecommendationSignals = .standard,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [TaskRecommendation] {
        tasks
            .filter { !$0.isCompleted }
            .map { recommendation(for: $0, signals: signals, now: now, calendar: calendar) }
            .sorted { lhs, rhs in
                let lhsUrgency = urgency(for: lhs.task, now: now, calendar: calendar)
                let rhsUrgency = urgency(for: rhs.task, now: now, calendar: calendar)

                if lhsUrgency.sortRank != rhsUrgency.sortRank {
                    return lhsUrgency.sortRank < rhsUrgency.sortRank
                }

                if lhs.task.priority.rawValue != rhs.task.priority.rawValue {
                    return lhs.task.priority.rawValue > rhs.task.priority.rawValue
                }

                if lhs.task.deadline != rhs.task.deadline {
                    return lhs.task.deadline < rhs.task.deadline
                }

                if lhs.score != rhs.score {
                    return lhs.score > rhs.score
                }

                return lhs.task.createdAt < rhs.task.createdAt
            }
    }

    static func makeContext(from tasks: [TaskItem]) -> TaskContext {
        let completedToday = tasks.filter {
            $0.isCompleted && Calendar.current.isDateInToday($0.updatedAt)
        }.count
        let signals = TaskRecommendationSignals(completedTodayCount: completedToday)
        let rankedRecommendations = recommendations(for: tasks, signals: signals)
        let prioritized = prioritized(tasks, signals: signals)

        return TaskContext(
            prioritizedTasks: prioritized,
            topUrgency: rankedRecommendations.first.map { urgency(for: $0.task) },
            completedTodayCount: completedToday,
            topRecommendation: rankedRecommendations.first
        )
    }

    private static func recommendation(
        for task: TaskItem,
        signals: TaskRecommendationSignals,
        now: Date,
        calendar: Calendar
    ) -> TaskRecommendation {
        let components = [
            deadlineComponent(for: task, now: now, calendar: calendar),
            priorityComponent(for: task),
            procrastinationComponent(for: task, now: now, calendar: calendar),
            focusFitComponent(for: task, focusDurationMinutes: signals.focusDurationMinutes),
            momentumComponent(for: task, completedTodayCount: signals.completedTodayCount),
            recentFocusComponent(for: task, recentlyFocusedTaskIds: signals.recentlyFocusedTaskIds),
        ].compactMap { $0 }

        let score = components.reduce(0) { $0 + $1.value }
        let reasons = components
            .filter { !$0.reason.isEmpty }
            .sorted { $0.value > $1.value }
            .map { $0.reason }

        return TaskRecommendation(
            task: task,
            score: score,
            components: components,
            reasons: reasons
        )
    }

    private static func deadlineComponent(
        for task: TaskItem,
        now: Date,
        calendar: Calendar
    ) -> TaskRecommendationComponent {
        let urgency = urgency(for: task, now: now, calendar: calendar)
        let value: Int
        let reason: String

        switch urgency {
        case .overdue:
            let overdueHours = max(1, Int(now.timeIntervalSince(task.deadline) / 3600))
            value = 38 + min(18, overdueHours / 6)
            reason = "it is overdue"
        case .dueToday:
            value = 34
            reason = "deadline is today"
        case .dueSoon:
            value = 22
            reason = "deadline is within 3 days"
        case .normal:
            let daysUntilDeadline = max(0, calendar.dateComponents([.day], from: now, to: task.deadline).day ?? 0)
            value = max(4, 12 - min(daysUntilDeadline, 8))
            reason = daysUntilDeadline <= 7 ? "deadline is still visible this week" : ""
        }

        return TaskRecommendationComponent(
            name: "deadline_urgency",
            value: value,
            reason: reason
        )
    }

    private static func priorityComponent(for task: TaskItem) -> TaskRecommendationComponent {
        TaskRecommendationComponent(
            name: "priority_weight",
            value: task.priority.rawValue * 12,
            reason: task.priority == .low ? "" : "priority is \(task.priority.label.lowercased())"
        )
    }

    private static func procrastinationComponent(
        for task: TaskItem,
        now: Date,
        calendar: Calendar
    ) -> TaskRecommendationComponent? {
        let age = calendar.dateComponents([.day], from: task.createdAt, to: now).day ?? 0
        guard age >= 2 else { return nil }

        return TaskRecommendationComponent(
            name: "procrastination_boost",
            value: min(18, age * 2),
            reason: "it has been open for \(age) days"
        )
    }

    private static func focusFitComponent(
        for task: TaskItem,
        focusDurationMinutes: Int
    ) -> TaskRecommendationComponent {
        let text = "\(task.title) \(task.description)".lowercased()
        let smallTaskKeywords = ["review", "draft", "email", "reply", "fix", "small", "quick", "outline", "read"]
        let hasSmallTaskKeyword = smallTaskKeywords.contains { text.contains($0) }
        let wordCount = text.split { $0.isWhitespace }.count

        let value: Int
        if focusDurationMinutes <= 15 {
            value = hasSmallTaskKeyword || wordCount <= 8 ? 16 : 8
        } else if hasSmallTaskKeyword || wordCount <= 12 {
            value = 14
        } else {
            value = 8
        }

        return TaskRecommendationComponent(
            name: "focus_fit",
            value: value,
            reason: "it fits a \(focusDurationMinutes)-minute focus sprint"
        )
    }

    private static func momentumComponent(
        for task: TaskItem,
        completedTodayCount: Int?
    ) -> TaskRecommendationComponent? {
        guard let completedTodayCount = completedTodayCount else { return nil }

        if completedTodayCount == 0 && (task.priority == .high || task.priority == .urgent) {
            return TaskRecommendationComponent(
                name: "completion_momentum",
                value: 8,
                reason: "it is a strong first win for today"
            )
        }

        if completedTodayCount >= 3 && (task.priority == .low || task.priority == .medium) {
            return TaskRecommendationComponent(
                name: "completion_momentum",
                value: 6,
                reason: "it keeps momentum without adding heavy pressure"
            )
        }

        return nil
    }

    private static func recentFocusComponent(
        for task: TaskItem,
        recentlyFocusedTaskIds: [UUID]
    ) -> TaskRecommendationComponent? {
        guard recentlyFocusedTaskIds.contains(task.id) else { return nil }

        return TaskRecommendationComponent(
            name: "recent_focus_followup",
            value: 10,
            reason: "you recently focused on it but it is still open"
        )
    }
}

nonisolated struct TaskRecommendationSignals: Equatable {
    var focusDurationMinutes: Int
    var completedTodayCount: Int?
    var recentlyFocusedTaskIds: [UUID]

    static let standard = TaskRecommendationSignals()

    init(
        focusDurationMinutes: Int = TaskPrioritizer.defaultFocusDurationMinutes,
        completedTodayCount: Int? = nil,
        recentlyFocusedTaskIds: [UUID] = []
    ) {
        self.focusDurationMinutes = focusDurationMinutes
        self.completedTodayCount = completedTodayCount
        self.recentlyFocusedTaskIds = recentlyFocusedTaskIds
    }
}

nonisolated struct TaskRecommendation: Identifiable, Codable, Equatable {
    var task: TaskItem
    var score: Int
    var components: [TaskRecommendationComponent]
    var reasons: [String]

    var id: UUID { task.id }

    var reasonSummary: String {
        reasons.prefix(3).joined(separator: ", ")
    }
}

nonisolated struct TaskRecommendationComponent: Identifiable, Codable, Equatable {
    var name: String
    var value: Int
    var reason: String

    var id: String { name }
}
