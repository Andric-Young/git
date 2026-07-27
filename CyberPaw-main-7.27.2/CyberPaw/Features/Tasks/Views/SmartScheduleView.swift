import SwiftUI

struct SmartScheduleView: View {
    @ObservedObject var taskViewModel: TaskListViewModel
    @ObservedObject var focusViewModel: FocusViewModel
    let openFocus: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedDay: Date
    @State private var availabilityStart: Date
    @State private var availabilityEnd: Date
    @State private var draftPlan: SmartSchedulePlan?
    @State private var isSaving = false
    @State private var isSaved = false
    @State private var validationMessage: String?

    init(
        taskViewModel: TaskListViewModel,
        focusViewModel: FocusViewModel,
        openFocus: @escaping () -> Void
    ) {
        self.taskViewModel = taskViewModel
        self.focusViewModel = focusViewModel
        self.openFocus = openFocus

        let now = Date()
        let start = Self.defaultStartTime(from: now)
        self._selectedDay = State(initialValue: now)
        self._availabilityStart = State(initialValue: start)
        self._availabilityEnd = State(initialValue: Self.defaultEndTime(after: start))
    }

    var body: some View {
        NavigationStack {
            Form {
                availabilitySection
                planSection

                if let draftPlan, !unscheduledTasks(for: draftPlan).isEmpty {
                    unscheduledSection(plan: draftPlan)
                }

                actionSection
            }
            .navigationTitle("Smart Schedule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") {
                        dismiss()
                    }
                }
            }
            .task {
                await taskViewModel.loadSmartSchedule()
                restoreOrGeneratePlan()
            }
            .alert("Schedule Error", isPresented: Binding(
                get: {
                    validationMessage != nil
                        || taskViewModel.scheduleErrorMessage != nil
                },
                set: {
                    if !$0 {
                        validationMessage = nil
                        taskViewModel.scheduleErrorMessage = nil
                    }
                }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(
                    validationMessage
                        ?? taskViewModel.scheduleErrorMessage
                        ?? "The schedule could not be updated."
                )
            }
        }
    }

    private var availabilitySection: some View {
        Section {
            DatePicker(
                "Day",
                selection: $selectedDay,
                in: Calendar.current.startOfDay(for: Date())...,
                displayedComponents: .date
            )
            DatePicker(
                "Start",
                selection: $availabilityStart,
                displayedComponents: .hourAndMinute
            )
            DatePicker(
                isOvernightSelection ? "End (Next Day)" : "End",
                selection: $availabilityEnd,
                displayedComponents: .hourAndMinute
            )

            Button {
                generatePlan()
            } label: {
                Label("Generate Schedule", systemImage: "calendar.badge.clock")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        } header: {
            Text("Available Time")
        } footer: {
            if isOvernightSelection {
                Text("The end time is treated as the following day.")
            }
        }
    }

    @ViewBuilder
    private var planSection: some View {
        Section {
            if taskViewModel.tasks.filter({ !$0.isCompleted }).isEmpty {
                ContentUnavailableView(
                    "No Active Tasks",
                    systemImage: "checkmark.circle",
                    description: Text("Add a task or save a task breakdown first.")
                )
            } else if let draftPlan, !draftPlan.blocks.isEmpty {
                ForEach(draftPlan.blocks) { block in
                    scheduleRow(block)
                }
            } else {
                ContentUnavailableView(
                    "No Time Blocks",
                    systemImage: "calendar.badge.exclamationmark",
                    description: Text("Choose a longer time window and generate again.")
                )
            }
        } header: {
            HStack {
                Text("Suggested Plan")
                Spacer()
                if let draftPlan, !draftPlan.blocks.isEmpty {
                    Text("\(draftPlan.totalFocusMinutes) min")
                }
            }
        } footer: {
            Text("A five-minute transition is left between consecutive focus blocks.")
        }
    }

    private func scheduleRow(_ block: SmartScheduleBlock) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(timeRange(for: block))
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Spacer()
                Text("\(block.durationMinutes) min")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(block.taskTitle)
                .font(.headline)

            Text(block.reason)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Button {
                useInFocus(block)
            } label: {
                Label(
                    focusViewModel.hasActiveSession ? "Focus in Progress" : "Use in Focus",
                    systemImage: "timer"
                )
            }
            .disabled(focusViewModel.hasActiveSession || task(for: block) == nil)
        }
        .padding(.vertical, 4)
    }

    private func unscheduledSection(plan: SmartSchedulePlan) -> some View {
        Section("Not Fitted Into This Window") {
            ForEach(unscheduledTasks(for: plan)) { task in
                Label(task.title, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var actionSection: some View {
        Section {
            Button {
                guard let draftPlan else { return }
                isSaving = true
                Task {
                    isSaved = await taskViewModel.saveSmartSchedule(draftPlan)
                    isSaving = false
                }
            } label: {
                HStack {
                    Label(
                        isSaved ? "Schedule Saved" : "Apply Schedule",
                        systemImage: isSaved ? "checkmark.circle.fill" : "checkmark.circle"
                    )
                    Spacer()
                    if isSaving {
                        ProgressView()
                    }
                }
            }
            .disabled(draftPlan?.blocks.isEmpty != false || isSaving || isSaved)
        } footer: {
            Text("Applying saves the plan locally. Starting a block still requires your confirmation in Focus.")
        }
    }

    private func restoreOrGeneratePlan() {
        if
            let savedPlan = taskViewModel.smartSchedule,
            Calendar.current.isDate(savedPlan.windowStart, inSameDayAs: selectedDay),
            !savedPlan.blocks.isEmpty,
            savedPlan.blocks.allSatisfy({ task(for: $0) != nil }),
            savedPlan.blocks.contains(where: { $0.endTime > Date() })
        {
            selectedDay = savedPlan.windowStart
            availabilityStart = savedPlan.windowStart
            availabilityEnd = savedPlan.windowEnd
            draftPlan = savedPlan
            isSaved = true
        } else {
            generatePlan()
        }
    }

    private func generatePlan() {
        guard let window = selectedWindow else {
            validationMessage = "The end time must be later than the start time."
            return
        }

        let plan = SmartScheduler.makePlan(
            tasks: taskViewModel.tasks,
            windowStart: window.start,
            windowEnd: window.end
        )
        draftPlan = plan
        isSaved = false
        validationMessage = plan.blocks.isEmpty && !plan.unscheduledTaskIDs.isEmpty
            ? "No task fits this time window. Choose a later end time."
            : nil
    }

    private var selectedWindow: (start: Date, end: Date)? {
        let calendar = Calendar.current
        let startComponents = calendar.dateComponents(
            [.hour, .minute],
            from: availabilityStart
        )
        let endComponents = calendar.dateComponents(
            [.hour, .minute],
            from: availabilityEnd
        )
        guard
            let start = calendar.date(
                bySettingHour: startComponents.hour ?? 9,
                minute: startComponents.minute ?? 0,
                second: 0,
                of: selectedDay
            ),
            let sameDayEnd = calendar.date(
                bySettingHour: endComponents.hour ?? 17,
                minute: endComponents.minute ?? 0,
                second: 0,
                of: selectedDay
            )
        else {
            return nil
        }

        let end: Date
        if sameDayEnd <= start {
            guard let nextDayEnd = calendar.date(
                byAdding: .day,
                value: 1,
                to: sameDayEnd
            ) else {
                return nil
            }
            end = nextDayEnd
        } else {
            end = sameDayEnd
        }
        return (start, end)
    }

    private var isOvernightSelection: Bool {
        let calendar = Calendar.current
        let startMinutes = calendar.component(.hour, from: availabilityStart) * 60
            + calendar.component(.minute, from: availabilityStart)
        let endMinutes = calendar.component(.hour, from: availabilityEnd) * 60
            + calendar.component(.minute, from: availabilityEnd)
        return endMinutes <= startMinutes
    }

    private func task(for block: SmartScheduleBlock) -> TaskItem? {
        taskViewModel.tasks.first {
            $0.id == block.taskID && !$0.isCompleted
        }
    }

    private func unscheduledTasks(for plan: SmartSchedulePlan) -> [TaskItem] {
        let ids = Set(plan.unscheduledTaskIDs)
        return taskViewModel.prioritizedTasks.filter {
            ids.contains($0.id) && !$0.isCompleted
        }
    }

    private func useInFocus(_ block: SmartScheduleBlock) {
        guard !focusViewModel.hasActiveSession, let task = task(for: block) else {
            return
        }
        focusViewModel.select(task: task)
        focusViewModel.updateWorkDuration(minutes: block.durationMinutes)
        openFocus()
        dismiss()
    }

    private func timeRange(for block: SmartScheduleBlock) -> String {
        "\(block.startTime.formatted(date: .omitted, time: .shortened)) - \(block.endTime.formatted(date: .omitted, time: .shortened))"
    }

    private static func defaultStartTime(from now: Date) -> Date {
        Calendar.current.date(byAdding: .minute, value: 15, to: now) ?? now
    }

    private static func defaultEndTime(after start: Date) -> Date {
        let calendar = Calendar.current
        let sixPM = calendar.date(
            bySettingHour: 18,
            minute: 0,
            second: 0,
            of: start
        ) ?? start
        if sixPM > start.addingTimeInterval(60 * 60) {
            return sixPM
        }
        return calendar.date(byAdding: .hour, value: 2, to: start)
            ?? start.addingTimeInterval(2 * 60 * 60)
    }
}
