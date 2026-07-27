import Foundation

nonisolated enum SmartScheduler {
    static let breakMinutes = 5
    static let minimumBlockMinutes = 10

    static func makePlan(
        tasks: [TaskItem],
        windowStart: Date,
        windowEnd: Date,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> SmartSchedulePlan {
        let activeTasks = tasks.filter { !$0.isCompleted }
        let effectiveStart = adjustedStart(
            windowStart: windowStart,
            now: now,
            calendar: calendar
        )

        guard effectiveStart < windowEnd else {
            return SmartSchedulePlan(
                createdAt: now,
                windowStart: windowStart,
                windowEnd: windowEnd,
                blocks: [],
                unscheduledTaskIDs: activeTasks.map(\.id)
            )
        }

        let planningReference = max(now, effectiveStart)
        let completedTodayCount = tasks.filter {
            $0.isCompleted && calendar.isDate($0.updatedAt, inSameDayAs: planningReference)
        }.count
        let recommendations = TaskPrioritizer.recommendations(
            for: activeTasks,
            signals: TaskRecommendationSignals(completedTodayCount: completedTodayCount),
            now: planningReference,
            calendar: calendar
        )

        var cursor = effectiveStart
        var blocks: [SmartScheduleBlock] = []
        var unscheduledTaskIDs: [UUID] = []

        for recommendation in recommendations {
            let task = recommendation.task
            let deadlineLimit: Date
            if task.deadline > cursor {
                deadlineLimit = min(task.deadline, windowEnd)
            } else {
                deadlineLimit = windowEnd
            }

            let capacityMinutes = Int(deadlineLimit.timeIntervalSince(cursor) / 60)
            let estimatedMinutes = estimatedDurationMinutes(for: task)
            let plannedMinutes = roundedBlockMinutes(
                min(estimatedMinutes, capacityMinutes)
            )

            guard plannedMinutes >= minimumBlockMinutes else {
                unscheduledTaskIDs.append(task.id)
                continue
            }

            let endTime = calendar.date(
                byAdding: .minute,
                value: plannedMinutes,
                to: cursor
            ) ?? cursor.addingTimeInterval(TimeInterval(plannedMinutes * 60))
            blocks.append(
                SmartScheduleBlock(
                    taskID: task.id,
                    taskTitle: task.title,
                    startTime: cursor,
                    endTime: endTime,
                    reason: scheduleReason(
                        recommendation: recommendation,
                        plannedMinutes: plannedMinutes,
                        estimatedMinutes: estimatedMinutes
                    )
                )
            )

            cursor = calendar.date(
                byAdding: .minute,
                value: breakMinutes,
                to: endTime
            ) ?? endTime.addingTimeInterval(TimeInterval(breakMinutes * 60))
        }

        let scheduledTaskIDs = Set(blocks.map(\.taskID))
        for recommendation in recommendations
        where !scheduledTaskIDs.contains(recommendation.task.id)
            && !unscheduledTaskIDs.contains(recommendation.task.id) {
            unscheduledTaskIDs.append(recommendation.task.id)
        }

        return SmartSchedulePlan(
            createdAt: now,
            windowStart: windowStart,
            windowEnd: windowEnd,
            blocks: blocks,
            unscheduledTaskIDs: unscheduledTaskIDs
        )
    }

    static func estimatedDurationMinutes(for task: TaskItem) -> Int {
        let text = "\(task.title) \(task.description)".lowercased()
        let wordCount = text.split { $0.isWhitespace }.count
        let quickKeywords = [
            "email", "reply", "call", "submit", "upload", "check",
            "fix", "book", "confirm", "review",
        ]
        let deepWorkKeywords = [
            "thesis", "report", "research", "project", "implement",
            "develop", "assignment", "presentation", "study",
        ]

        if quickKeywords.contains(where: { text.contains($0) }) && wordCount <= 18 {
            return 15
        }
        if deepWorkKeywords.contains(where: { text.contains($0) })
            || task.description.count > 160
            || task.priority == .urgent {
            return 45
        }
        return 25
    }

    private static func adjustedStart(
        windowStart: Date,
        now: Date,
        calendar: Calendar
    ) -> Date {
        guard calendar.isDate(windowStart, inSameDayAs: now) else {
            return windowStart
        }
        return roundedUpToFiveMinutes(max(windowStart, now), calendar: calendar)
    }

    private static func roundedUpToFiveMinutes(
        _ date: Date,
        calendar: Calendar
    ) -> Date {
        let minute = calendar.component(.minute, from: date)
        let remainder = minute % 5
        let seconds = calendar.component(.second, from: date)
        guard remainder != 0 || seconds != 0 else { return date }
        let minutesToAdd = remainder == 0 ? 5 : 5 - remainder
        let withoutSeconds = calendar.date(
            bySettingHour: calendar.component(.hour, from: date),
            minute: minute,
            second: 0,
            of: date
        ) ?? date
        return calendar.date(
            byAdding: .minute,
            value: minutesToAdd,
            to: withoutSeconds
        ) ?? date
    }

    private static func roundedBlockMinutes(_ minutes: Int) -> Int {
        max(0, minutes - minutes % 5)
    }

    private static func scheduleReason(
        recommendation: TaskRecommendation,
        plannedMinutes: Int,
        estimatedMinutes: Int
    ) -> String {
        let rankingReason = recommendation.reasons.prefix(2).joined(separator: " and ")
        let timingReason = plannedMinutes < estimatedMinutes
            ? "A \(plannedMinutes)-minute first block fits before the next limit."
            : "The app estimates one \(plannedMinutes)-minute focus block."

        guard !rankingReason.isEmpty else { return timingReason }
        return "Scheduled here because \(rankingReason). \(timingReason)"
    }
}
