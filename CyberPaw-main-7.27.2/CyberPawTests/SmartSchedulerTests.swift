import XCTest
@testable import CyberPaw

final class SmartSchedulerTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    func testPlanExcludesCompletedTasksAndKeepsBlocksInsideWindow() {
        let start = date(hour: 9)
        let end = date(hour: 11)
        let active = task(
            title: "Draft project report",
            deadline: date(hour: 17),
            priority: .high
        )
        let completed = TaskItem(
            title: "Email tutor",
            deadline: date(hour: 12),
            priority: .urgent,
            isCompleted: true
        )

        let plan = SmartScheduler.makePlan(
            tasks: [completed, active],
            windowStart: start,
            windowEnd: end,
            now: date(hour: 8),
            calendar: calendar
        )

        XCTAssertEqual(plan.blocks.map(\.taskID), [active.id])
        XCTAssertGreaterThanOrEqual(plan.blocks[0].startTime, start)
        XCTAssertLessThanOrEqual(plan.blocks[0].endTime, end)
        XCTAssertFalse(plan.unscheduledTaskIDs.contains(completed.id))
    }

    func testUrgentTaskIsScheduledBeforeNormalTask() {
        let urgent = task(
            title: "Submit assignment",
            deadline: date(hour: 10),
            priority: .urgent
        )
        let normal = task(
            title: "Read optional article",
            deadline: date(day: 3, hour: 17),
            priority: .low
        )

        let plan = SmartScheduler.makePlan(
            tasks: [normal, urgent],
            windowStart: date(hour: 9),
            windowEnd: date(hour: 12),
            now: date(hour: 8),
            calendar: calendar
        )

        XCTAssertEqual(plan.blocks.first?.taskID, urgent.id)
    }

    func testFiveMinuteBreakSeparatesConsecutiveBlocks() {
        let first = task(
            title: "Email project update",
            deadline: date(hour: 17),
            priority: .high
        )
        let second = task(
            title: "Review lecture notes",
            deadline: date(hour: 18),
            priority: .medium
        )

        let plan = SmartScheduler.makePlan(
            tasks: [first, second],
            windowStart: date(hour: 9),
            windowEnd: date(hour: 11),
            now: date(hour: 8),
            calendar: calendar
        )

        XCTAssertEqual(plan.blocks.count, 2)
        XCTAssertEqual(
            Int(plan.blocks[1].startTime.timeIntervalSince(plan.blocks[0].endTime) / 60),
            SmartScheduler.breakMinutes
        )
    }

    func testBlockIsShortenedToFinishBeforeUpcomingDeadline() {
        let task = task(
            title: "Finish project report",
            deadline: date(hour: 9, minute: 20),
            priority: .urgent
        )

        let plan = SmartScheduler.makePlan(
            tasks: [task],
            windowStart: date(hour: 9),
            windowEnd: date(hour: 11),
            now: date(hour: 8),
            calendar: calendar
        )

        XCTAssertEqual(plan.blocks.first?.durationMinutes, 20)
        XCTAssertEqual(plan.blocks.first?.endTime, task.deadline)
    }

    func testTasksThatDoNotFitAreReportedAsUnscheduled() {
        let task = task(
            title: "Implement project feature",
            deadline: date(hour: 17),
            priority: .high
        )

        let plan = SmartScheduler.makePlan(
            tasks: [task],
            windowStart: date(hour: 9),
            windowEnd: date(hour: 9, minute: 5),
            now: date(hour: 8),
            calendar: calendar
        )

        XCTAssertTrue(plan.blocks.isEmpty)
        XCTAssertEqual(plan.unscheduledTaskIDs, [task.id])
    }

    func testPlanSupportsAWindowThatCrossesMidnight() {
        let task = task(
            title: "Finish project report",
            deadline: date(day: 3, hour: 12),
            priority: .high
        )
        let start = date(hour: 22, minute: 45)
        let end = date(day: 3, hour: 0, minute: 45)

        let plan = SmartScheduler.makePlan(
            tasks: [task],
            windowStart: start,
            windowEnd: end,
            now: date(hour: 22),
            calendar: calendar
        )

        XCTAssertEqual(plan.blocks.count, 1)
        XCTAssertGreaterThan(plan.blocks[0].endTime, plan.blocks[0].startTime)
        XCTAssertLessThanOrEqual(plan.blocks[0].endTime, end)
    }

    private func task(
        title: String,
        deadline: Date,
        priority: TaskPriority
    ) -> TaskItem {
        TaskItem(
            title: title,
            deadline: deadline,
            priority: priority,
            createdAt: date(day: 1, hour: 8),
            updatedAt: date(day: 1, hour: 8)
        )
    }

    private func date(day: Int = 2, hour: Int, minute: Int = 0) -> Date {
        calendar.date(
            from: DateComponents(
                year: 2026,
                month: 7,
                day: day,
                hour: hour,
                minute: minute
            )
        )!
    }
}
