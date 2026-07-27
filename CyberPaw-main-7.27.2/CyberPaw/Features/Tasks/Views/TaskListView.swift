import SwiftUI

struct TaskListView: View {
    @ObservedObject var viewModel: TaskListViewModel
    @ObservedObject var focusViewModel: FocusViewModel
    let openFocus: () -> Void
    @State private var isAddingTask = false
    @State private var isShowingSmartSchedule = false
    @State private var decomposingTask: TaskItem?
    @State private var editingTask: TaskItem?

    private var activeTasks: [TaskItem] {
        viewModel.prioritizedTasks.filter { !$0.isCompleted }
    }

    private var completedTasks: [TaskItem] {
        viewModel.prioritizedTasks.filter { $0.isCompleted }
    }

    private var currentScheduleBlock: SmartScheduleBlock? {
        guard
            let plan = viewModel.smartSchedule,
            Calendar.current.isDateInToday(plan.windowStart)
        else {
            return nil
        }
        let activeTaskIDs = Set(activeTasks.map(\.id))
        return plan.blocks.first {
            activeTaskIDs.contains($0.taskID) && $0.endTime > Date()
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if let block = currentScheduleBlock {
                    Section("Smart Schedule") {
                        Button {
                            isShowingSmartSchedule = true
                        } label: {
                            SmartScheduleSummaryRow(block: block)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if !activeTasks.isEmpty {
                    Section("Active") {
                        ForEach(Array(activeTasks.enumerated()), id: \.element.id) { index, task in
                            TaskRow(
                                task: task,
                                urgency: TaskPrioritizer.urgency(for: task),
                                isRecommended: index == 0,
                                toggleCompletion: { viewModel.toggleCompletion(for: task) },
                                decompose: { decomposingTask = task }
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                editingTask = task
                            }
                            .listRowBackground(index == 0 ? Color.accentColor.opacity(0.10) : Color.clear)
                        }
                        .onDelete { offsets in
                            viewModel.delete(activeTasks, at: offsets)
                        }
                    }
                }

                if !completedTasks.isEmpty {
                    Section("Completed") {
                        ForEach(completedTasks) { task in
                            TaskRow(
                                task: task,
                                urgency: nil,
                                isRecommended: false,
                                toggleCompletion: { viewModel.toggleCompletion(for: task) },
                                decompose: nil
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                editingTask = task
                            }
                        }
                        .onDelete { offsets in
                            viewModel.delete(completedTasks, at: offsets)
                        }
                    }
                }
            }
            .navigationTitle("Tasks")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        isShowingSmartSchedule = true
                    } label: {
                        Image(systemName: "calendar.badge.clock")
                    }
                    .accessibilityLabel("Open Smart Schedule")

                    Button {
                        isAddingTask = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add task")
                }
            }
            .refreshable {
                await viewModel.loadTasks()
                await viewModel.loadSmartSchedule()
            }
            .overlay {
                if viewModel.tasks.isEmpty {
                    EmptyStateView(title: "No tasks yet", message: "Add your first task to wake CyberPaw up.")
                }
            }
            .alert("Task Error", isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(viewModel.errorMessage ?? "")
            }
            .sheet(isPresented: $isAddingTask) {
                TaskEditorView(title: "New Task", draft: .empty()) { draft in
                    viewModel.save(draft: draft)
                }
            }
            .sheet(isPresented: $isShowingSmartSchedule) {
                SmartScheduleView(
                    taskViewModel: viewModel,
                    focusViewModel: focusViewModel,
                    openFocus: openFocus
                )
            }
            .sheet(item: $decomposingTask) { task in
                TaskDecompositionView(viewModel: viewModel, sourceTask: task)
            }
            .sheet(item: $editingTask) { task in
                TaskEditorView(title: "Edit Task", draft: TaskDraft(task: task)) { draft in
                    viewModel.save(draft: draft)
                }
            }
        }
    }
}

private struct SmartScheduleSummaryRow: View {
    let block: SmartScheduleBlock

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "calendar.badge.clock")
                .font(.title2)
                .foregroundStyle(Color.accentColor)
                .frame(width: 32)

            VStack(alignment: .leading, spacing: 4) {
                Text(block.taskTitle)
                    .font(.headline)
                Text(
                    "\(block.startTime.formatted(date: .omitted, time: .shortened)) - \(block.endTime.formatted(date: .omitted, time: .shortened))"
                )
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

private struct TaskRow: View {
    let task: TaskItem
    let urgency: DeadlineUrgency?
    let isRecommended: Bool
    let toggleCompletion: () -> Void
    let decompose: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            Button(action: toggleCompletion) {
                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
            }
            .buttonStyle(.plain)
            .foregroundStyle(task.isCompleted ? .green : .secondary)
            .accessibilityLabel(task.isCompleted ? "Mark incomplete" : "Mark complete")

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(task.title)
                        .strikethrough(task.isCompleted)
                        .font(isRecommended ? .title3.bold() : .headline)
                        .foregroundStyle(isRecommended ? Color.accentColor : Color.primary)
                    Spacer()
                    if let urgency {
                        UrgencyBadge(urgency: urgency)
                    }
                    if let decompose {
                        Button(action: decompose) {
                            Image(systemName: "wand.and.stars")
                                .font(.body.weight(.semibold))
                                .frame(width: 30, height: 30)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityLabel("Break down \(task.title)")
                    }
                }

                if isRecommended {
                    Label("Recommended", systemImage: "sparkles")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .foregroundStyle(.white)
                        .background(Color.accentColor)
                        .clipShape(Capsule())
                }

                Text(task.description.isEmpty ? "No description" : task.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                HStack {
                    Label(task.deadline.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
                    Text(task.priority.label)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, isRecommended ? 10 : 6)
        .padding(.horizontal, isRecommended ? 8 : 0)
        .background {
            if isRecommended {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.accentColor.opacity(0.08))
            }
        }
        .overlay {
            if isRecommended {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.accentColor.opacity(0.35), lineWidth: 1)
            }
        }
    }
}

struct UrgencyBadge: View {
    let urgency: DeadlineUrgency

    var body: some View {
        Text(urgency.label)
            .font(.caption.bold())
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(color)
            .background(color.opacity(0.14))
            .clipShape(Capsule())
    }

    private var color: Color {
        switch urgency {
        case .overdue: return .red
        case .dueToday: return .orange
        case .dueSoon: return .blue
        case .normal: return .secondary
        }
    }
}
