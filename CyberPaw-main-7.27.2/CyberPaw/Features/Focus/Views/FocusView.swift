import SwiftUI

struct FocusView: View {
    @ObservedObject var viewModel: FocusViewModel
    @ObservedObject var taskViewModel: TaskListViewModel
    @FocusState private var focusedDurationField: DurationField?
    @State private var isConfirmingCompletion = false
    @State private var isConfirmingEnd = false
    @State private var isCustomDurationSelected = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    timerHero

                    if viewModel.hasActiveSession {
                        activeSessionContent
                    } else {
                        setupContent
                    }
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Focus")
            .navigationBarTitleDisplayMode(.large)
            .task {
                await viewModel.loadTasks()
            }
            .alert("Focus Error", isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(viewModel.errorMessage ?? "")
            }
            .confirmationDialog(
                "Complete \"\(viewModel.selectedTask?.title ?? "this task")\"?",
                isPresented: $isConfirmingCompletion,
                titleVisibility: .visible
            ) {
                Button("Complete Task") {
                    completeSelectedTask()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The task will be marked complete and this focus session will end.")
            }
            .confirmationDialog(
                viewModel.session.isBreak ? "End break?" : "End focus session?",
                isPresented: $isConfirmingEnd,
                titleVisibility: .visible
            ) {
                Button("End Session", role: .destructive) {
                    viewModel.end()
                }
                Button("Keep Going", role: .cancel) {}
            }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        finishCustomDurationEditing()
                    }
                }
            }
        }
    }

    private var timerHero: some View {
        VStack(spacing: 8) {
            Text(CyberPawFormatters.timerString(seconds: viewModel.session.remainingSeconds))
                .font(.system(size: 64, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Text(viewModel.hasActiveSession ? viewModel.session.status.label : "Ready")
                .font(.headline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 150)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var activeSessionContent: some View {
        if let selectedTask = viewModel.selectedTask, !viewModel.session.isBreak {
            activeTaskCard(task: selectedTask)
        } else if viewModel.session.isBreak {
            sessionLabelCard(
                title: "Break in progress",
                message: "Take a short pause and return when you are ready."
            )
        } else {
            sessionLabelCard(
                title: "Untitled focus session",
                message: "Stay with one calm step until this session ends."
            )
        }

        if viewModel.shouldShowFocusCheck {
            FocusCheckCard(viewModel: viewModel)
        }

        activeControls
    }

    private var setupContent: some View {
        VStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Task")
                    .font(.headline)

                Picker("Task", selection: selectedTaskBinding) {
                    Text("No task").tag(UUID?.none)
                    ForEach(viewModel.activeTasks) { task in
                        Text(task.title).tag(Optional(task.id))
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)

                if let selectedTask = viewModel.selectedTask {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(selectedTask.title)
                            .font(.headline)
                        Text(selectedTask.description.isEmpty ? "Ready for a focused sprint." : selectedTask.description)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .cardStyle()

            durationCard

            VStack(spacing: 12) {
                Button {
                    focusedDurationField = nil
                    taskViewModel.clearCompletionFeedback()
                    viewModel.start()
                } label: {
                    Label("Start \(viewModel.workDurationMinutes)m Focus", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    focusedDurationField = nil
                    viewModel.start(isBreak: true)
                } label: {
                    Label("Start \(viewModel.breakDurationMinutes)m Break", systemImage: "cup.and.saucer.fill")
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var durationCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Duration")
                .font(.headline)

            Picker("Timer preset", selection: durationPresetBinding) {
                ForEach(FocusDurationPreset.allCases) { preset in
                    Text(preset.label).tag(preset)
                }
            }
            .pickerStyle(.segmented)

            durationInputRow(
                title: "Focus",
                systemImage: "timer",
                value: workDurationBinding,
                focusedField: .work
            )

            durationInputRow(
                title: "Break",
                systemImage: "cup.and.saucer.fill",
                value: breakDurationBinding,
                focusedField: .breakTime
            )
        }
        .cardStyle()
    }

    private func activeTaskCard(task: TaskItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Current task")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            Text(task.title)
                .font(.title3.bold())

            if !task.description.isEmpty {
                Text(task.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Button {
                isConfirmingCompletion = true
            } label: {
                Label("Done", systemImage: "checkmark.circle")
            }
            .buttonStyle(.bordered)
        }
        .cardStyle()
    }

    private func sessionLabelCard(title: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .cardStyle()
    }

    private var activeControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                pauseResumeButton
                endButton
            }

            VStack(spacing: 12) {
                pauseResumeButton
                endButton
            }
        }
    }

    private var pauseResumeButton: some View {
        Button {
            taskViewModel.clearCompletionFeedback()
            viewModel.session.status == .paused ? viewModel.resume() : viewModel.pause()
        } label: {
            Label(
                viewModel.session.status == .paused ? "Resume" : "Pause",
                systemImage: viewModel.session.status == .paused ? "play.fill" : "pause.fill"
            )
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
    }

    private var endButton: some View {
        Button(role: .destructive) {
            isConfirmingEnd = true
        } label: {
            Label("End", systemImage: "stop.fill")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
    }

    private func completeSelectedTask() {
        guard let selectedTask = viewModel.selectedTask else { return }
        taskViewModel.markComplete(for: selectedTask) {
            viewModel.finishSelectedTaskSession()
            Task {
                await viewModel.loadTasks()
            }
        }
    }

    private var workDurationBinding: Binding<Int> {
        Binding {
            viewModel.workDurationMinutes
        } set: { minutes in
            isCustomDurationSelected = true
            viewModel.updateWorkDuration(minutes: minutes)
        }
    }

    private var breakDurationBinding: Binding<Int> {
        Binding {
            viewModel.breakDurationMinutes
        } set: { minutes in
            isCustomDurationSelected = true
            viewModel.updateBreakDuration(minutes: minutes)
        }
    }

    private var durationPresetBinding: Binding<FocusDurationPreset> {
        Binding {
            if isCustomDurationSelected {
                return .custom
            }
            switch (viewModel.workDurationMinutes, viewModel.breakDurationMinutes) {
            case (25, 5): return .standard
            case (50, 10): return .long
            default: return .custom
            }
        } set: { preset in
            guard let durations = preset.durations else {
                isCustomDurationSelected = true
                focusedDurationField = .work
                return
            }
            isCustomDurationSelected = false
            focusedDurationField = nil
            viewModel.updateWorkDuration(minutes: durations.work)
            viewModel.updateBreakDuration(minutes: durations.breakTime)
        }
    }

    private func finishCustomDurationEditing() {
        focusedDurationField = nil
    }

    private var selectedTaskBinding: Binding<UUID?> {
        Binding {
            viewModel.session.selectedTaskId
        } set: { id in
            if let id {
                viewModel.select(task: viewModel.tasks.first { $0.id == id })
            } else {
                viewModel.select(task: nil)
            }
        }
    }

    private func durationInputRow(
        title: String,
        systemImage: String,
        value: Binding<Int>,
        focusedField: DurationField
    ) -> some View {
        HStack(spacing: 12) {
            Label(title, systemImage: systemImage)
                .frame(minWidth: 82, alignment: .leading)

            Spacer()

            TextField("25", value: value, format: .number)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .textFieldStyle(.roundedBorder)
                .frame(width: 76)
                .focused($focusedDurationField, equals: focusedField)
                .onSubmit {
                    finishCustomDurationEditing()
                }

            Text("min")
                .foregroundStyle(.secondary)

            Stepper(
                title,
                value: value,
                in: FocusDefaults.minimumDurationMinutes...FocusDefaults.maximumDurationMinutes
            )
            .labelsHidden()
        }
    }
}

private enum DurationField: Hashable {
    case work
    case breakTime
}

private enum FocusDurationPreset: String, CaseIterable, Identifiable {
    case standard
    case long
    case custom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .standard: return "25 / 5"
        case .long: return "50 / 10"
        case .custom: return "Custom"
        }
    }

    var durations: (work: Int, breakTime: Int)? {
        switch self {
        case .standard: return (25, 5)
        case .long: return (50, 10)
        case .custom: return nil
        }
    }
}

private struct FocusCheckCard: View {
    @ObservedObject var viewModel: FocusViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(viewModel.returnReminderMessage == nil ? "Focus check" : "Welcome back", systemImage: "eye")
                    .font(.headline)

                Spacer()

                Text(interruptionSummary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if let returnReminderMessage = viewModel.returnReminderMessage {
                Text(returnReminderMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Button("Continue") {
                    viewModel.clearReturnReminder()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            } else if viewModel.session.interruptionCount > 0 {
                Text("Away for \(viewModel.totalAwayDurationText) in total this session.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Text("No interruptions recorded in this session.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .cardStyle()
    }

    private var interruptionSummary: String {
        let count = viewModel.session.interruptionCount
        return "\(count) interruption\(count == 1 ? "" : "s")"
    }
}

private extension View {
    func cardStyle() -> some View {
        self
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(.thinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
