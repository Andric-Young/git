import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct HomeView: View {
    @ObservedObject var taskViewModel: TaskListViewModel
    @ObservedObject var focusViewModel: FocusViewModel
    @ObservedObject var petEngine: PetEngine
    @ObservedObject var petManager: PetManager
    let rewardRepository: RewardRepository
    @ObservedObject var customizationViewModel: PetCustomizationViewModel
    let openFocus: () -> Void

    @State private var rewardState = RewardState()
    @State private var presentedSheet: HomeSheet?
    @State private var interactionMessage: String?
    @State private var taskPendingCompletion: TaskItem?

    private var recommendedTask: TaskItem? {
        taskViewModel.prioritizedTasks.first { !$0.isCompleted }
    }

    private var currentFocusTask: TaskItem? {
        guard focusViewModel.hasActiveSession,
              let selectedTaskId = focusViewModel.session.selectedTaskId else {
            return nil
        }
        return taskViewModel.tasks.first { $0.id == selectedTaskId }
            ?? focusViewModel.tasks.first { $0.id == selectedTaskId }
    }

    private var upNextTask: TaskItem? {
        guard let currentFocusTask,
              let recommendedTask,
              currentFocusTask.id != recommendedTask.id else {
            return nil
        }
        return recommendedTask
    }

    private var displayedPetState: PetState {
        switch focusViewModel.session.status {
        case .running:
            return .focused
        case .paused:
            return .paused
        case .idle, .completed, .ended:
            return petEngine.currentState
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    PetView(
                        state: displayedPetState,
                        rewardState: rewardState,
                        petManager: petManager,
                        onAvatarTapped: {
                            interactWithPet()
                        }
                    )
                    .padding(.top, 12)

                    if let interactionMessage {
                        Text(interactionMessage)
                            .font(.callout)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                            .transition(.opacity.combined(with: .scale))
                    }

                    HStack {
                        Button {
                            presentedSheet = .studio
                        } label: {
                            Label("Customize", systemImage: "wand.and.stars")
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            presentedSheet = .library
                        } label: {
                            Label("Switch Pet", systemImage: "square.grid.2x2")
                        }
                        .buttonStyle(.bordered)
                    }

                    taskSection

                    Text(homeEncouragement)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
            }
            .navigationTitle("CyberPaw")
            .task {
                rewardState = (try? await rewardRepository.fetchRewardState()) ?? RewardState()
                await taskViewModel.loadTasks()
                await focusViewModel.loadTasks()
                updatePetForRecommendedTaskIfNeeded()
            }
            .onChange(of: taskViewModel.tasks) { _, _ in
                updatePetForRecommendedTaskIfNeeded()
            }
            .sheet(item: $presentedSheet) { sheet in
                switch sheet {
                case .studio:
                    PetStudioView(viewModel: customizationViewModel)
                case .library:
                    PetSelectionView(
                        petManager: petManager,
                        customizationViewModel: customizationViewModel
                    )
                }
            }
            .alert(
                "Complete task?",
                isPresented: Binding(
                    get: { taskPendingCompletion != nil },
                    set: { if !$0 { taskPendingCompletion = nil } }
                ),
                presenting: taskPendingCompletion
            ) { task in
                Button("Complete") {
                    complete(task: task)
                }
                Button("Cancel", role: .cancel) {
                    taskPendingCompletion = nil
                }
            } message: { task in
                Text("Mark \"\(task.title)\" complete?")
            }
        }
    }

    private func interactWithPet() {
        #if canImport(UIKit)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
        let context = PetPersonalityContext(name: petManager.displayName, dna: petManager.petDNA)
        withAnimation {
            interactionMessage = PetBehaviorPolicy(context: context).tapResponse()
            petEngine.apply(context.dna.playfulness >= 0.65 ? .celebrating : .encouraging)
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation {
                petEngine.apply(.idle)
                interactionMessage = nil
            }
        }
    }

    @ViewBuilder
    private var taskSection: some View {
        if focusViewModel.hasActiveSession {
            activeFocusSection
        } else {
            recommendedTaskSection
        }
    }

    private var activeFocusSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Current focus")
                .font(.title2.bold())

            CurrentFocusCard(
                task: currentFocusTask,
                status: focusViewModel.session.status,
                remainingSeconds: focusViewModel.session.remainingSeconds,
                interruptionCount: focusViewModel.session.interruptionCount,
                openFocus: resumeOrOpenFocus,
                complete: currentFocusCompletionAction
            )

            if let upNextTask {
                Text("Up next")
                    .font(.headline)
                    .padding(.top, 4)

                UpNextTaskCard(
                    task: upNextTask,
                    urgency: TaskPrioritizer.urgency(for: upNextTask)
                )
            }
        }
    }

    private var recommendedTaskSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recommended next task")
                .font(.title2.bold())

            if let recommendedTask {
                TopTaskCard(
                    task: recommendedTask,
                    urgency: TaskPrioritizer.urgency(for: recommendedTask),
                    startFocus: {
                        taskViewModel.clearCompletionFeedback()
                        focusViewModel.select(task: recommendedTask)
                        openFocus()
                    },
                    complete: {
                        taskPendingCompletion = recommendedTask
                    }
                )
            } else {
                EmptyStateView(
                    title: "All clear",
                    message: "CyberPaw is happily idle. Add a task when you are ready."
                )
            }
        }
    }

    private func resumeOrOpenFocus() {
        taskViewModel.clearCompletionFeedback()
        if focusViewModel.session.status == .paused {
            focusViewModel.resume()
        }
        openFocus()
    }

    private var currentFocusCompletionAction: (() -> Void)? {
        guard let currentFocusTask else { return nil }
        return {
            taskPendingCompletion = currentFocusTask
        }
    }

    private func complete(task: TaskItem) {
        taskPendingCompletion = nil

        if currentFocusTask?.id == task.id {
            taskViewModel.markComplete(for: task) {
                focusViewModel.finishSelectedTaskSession()
                Task {
                    await focusViewModel.loadTasks()
                }
            }
        } else {
            taskViewModel.markComplete(for: task)
        }
    }

    private func updatePetForRecommendedTaskIfNeeded() {
        guard !focusViewModel.hasActiveSession else {
            return
        }

        if petEngine.currentState == .celebrating,
           taskViewModel.latestCompletionMessage != nil {
            return
        }

        petEngine.handle(.appOpened)
        if let recommendedTask,
           TaskPrioritizer.urgency(for: recommendedTask).isAttentionWorthy {
            petEngine.handle(.taskDueSoon)
        }
    }

    private var homeEncouragement: String {
        if focusViewModel.hasActiveSession {
            let taskTitle = currentFocusTask?.title ?? "your current session"
            let remaining = CyberPawFormatters.timerString(seconds: focusViewModel.session.remainingSeconds)
            if focusViewModel.session.status == .paused {
                return "\"\(taskTitle)\" is paused with \(remaining) remaining. Resume when you are ready."
            }
            return "Stay with \"\(taskTitle)\" for the next \(remaining). One calm step at a time."
        }

        if let message = taskViewModel.latestCompletionMessage {
            return message
        }

        guard let recommendedTask else {
            return "Tiny steps count. CyberPaw will be ready when your next task appears."
        }

        let urgency = TaskPrioritizer.urgency(for: recommendedTask)
        switch urgency {
        case .overdue:
            return "CyberPaw suggests a gentle reset: start with \"\(recommendedTask.title)\" and clear the overdue pressure first."
        case .dueToday:
            return "\"\(recommendedTask.title)\" is today's anchor. A short focus session would help."
        case .dueSoon:
            return "\"\(recommendedTask.title)\" is coming up soon. Starting now keeps things calm."
        case .normal:
            return "A focused 25 minutes on \"\(recommendedTask.title)\" would be a solid win."
        }
    }
}

private struct CurrentFocusCard: View {
    let task: TaskItem?
    let status: FocusSessionStatus
    let remainingSeconds: Int
    let interruptionCount: Int
    let openFocus: () -> Void
    let complete: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(task?.title ?? "Focus session")
                    .font(.headline)
                Text("\(status.label) | \(CyberPawFormatters.timerString(seconds: remainingSeconds)) remaining")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if let task, !task.description.isEmpty {
                Text(task.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if interruptionCount > 0 {
                Label(
                    "\(interruptionCount) interruption\(interruptionCount == 1 ? "" : "s")",
                    systemImage: "eye"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            HStack {
                Button(action: openFocus) {
                    Label(
                        status == .paused ? "Resume" : "Open Focus",
                        systemImage: status == .paused ? "play.fill" : "timer"
                    )
                }
                .buttonStyle(.borderedProminent)

                if let complete {
                    Button(action: complete) {
                        Label("Done", systemImage: "checkmark.circle")
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.thinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct UpNextTaskCard: View {
    let task: TaskItem
    let urgency: DeadlineUrgency

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(task.title)
                    .font(.headline)
                Text(task.deadline, style: .date)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            UrgencyBadge(urgency: urgency)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.thinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private enum HomeSheet: String, Identifiable {
    case studio
    case library

    var id: String { rawValue }
}

private struct TopTaskCard: View {
    let task: TaskItem
    let urgency: DeadlineUrgency
    let startFocus: () -> Void
    let complete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(task.title)
                        .font(.headline)
                    Text(task.deadline, style: .date)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                UrgencyBadge(urgency: urgency)
            }

            if !task.description.isEmpty {
                Text(task.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button(action: startFocus) {
                    Label("Focus", systemImage: "timer")
                }
                .buttonStyle(.borderedProminent)

                Button(action: complete) {
                    Label("Done", systemImage: "checkmark.circle")
                }
                .buttonStyle(.bordered)
            }
        }
        .padding()
        .background(.thinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
