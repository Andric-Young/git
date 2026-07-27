import Foundation

enum MockDataFactory {
    static func demoTasks(now: Date = Date()) -> [TaskItem] {
        let calendar = Calendar.current
        return [
            TaskItem(
                title: "Draft project story map",
                description: "Capture the skeleton scope and defer MVP extras.",
                deadline: calendar.date(byAdding: .hour, value: 5, to: now) ?? now,
                priority: .urgent
            ),
            TaskItem(
                title: "Review focus session flow",
                description: "Make sure start, pause, resume, and end feel simple.",
                deadline: calendar.date(byAdding: .day, value: 2, to: now) ?? now,
                priority: .high
            ),
            TaskItem(
                title: "Name pet celebration states",
                description: "Keep the placeholder expressive without real animation.",
                deadline: calendar.date(byAdding: .day, value: 6, to: now) ?? now,
                priority: .medium
            )
        ]
    }
}

