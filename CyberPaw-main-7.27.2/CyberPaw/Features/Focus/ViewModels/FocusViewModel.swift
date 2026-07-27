import Foundation
import Combine

@MainActor
final class FocusViewModel: ObservableObject {
    @Published private(set) var tasks: [TaskItem] = []
    @Published var session = FocusSessionState.idle
    @Published private(set) var workDurationMinutes = FocusDefaults.workDurationMinutes
    @Published private(set) var breakDurationMinutes = FocusDefaults.breakDurationMinutes
    @Published var errorMessage: String?
    @Published var returnReminderMessage: String?

    private let taskRepository: TaskRepository
    private let focusRepository: FocusSessionRepository
    private let petEngine: PetEngine
    private var timer: Timer?

    init(
        taskRepository: TaskRepository,
        focusRepository: FocusSessionRepository,
        petEngine: PetEngine
    ) {
        self.taskRepository = taskRepository
        self.focusRepository = focusRepository
        self.petEngine = petEngine
        Task { await loadTasks() }
    }

    var selectedTask: TaskItem? {
        guard let selectedTaskId = session.selectedTaskId else { return nil }
        return tasks.first { $0.id == selectedTaskId }
    }

    var activeTasks: [TaskItem] {
        TaskPrioritizer.prioritized(tasks).filter { !$0.isCompleted }
    }

    var hasActiveSession: Bool {
        session.status == .running || session.status == .paused
    }

    var shouldShowFocusCheck: Bool {
        (!session.isBreak && (session.status == .running || session.status == .paused))
            || session.interruptionCount > 0
            || returnReminderMessage != nil
    }

    var totalAwayDurationText: String {
        CyberPawFormatters.shortDuration(seconds: session.totalAwaySeconds)
    }

    var lastAwayDurationText: String? {
        guard let lastAwaySeconds = session.lastAwaySeconds else { return nil }
        return CyberPawFormatters.shortDuration(seconds: lastAwaySeconds)
    }

    func loadTasks() async {
        do {
            tasks = try await taskRepository.fetchTasks()
            if !hasActiveSession {
                let selectedTaskIsActive = activeTasks.contains { $0.id == session.selectedTaskId }
                if !selectedTaskIsActive {
                    session.selectedTaskId = activeTasks.first?.id
                }
            }
            errorMessage = nil
        } catch {
            errorMessage = "Could not load focus tasks."
        }
    }

    func select(task: TaskItem?) {
        if let task, !tasks.contains(where: { $0.id == task.id }) {
            tasks.append(task)
        }
        session.selectedTaskId = task?.id
    }

    func updateWorkDuration(minutes: Int) {
        workDurationMinutes = Self.clampedDuration(minutes)
        refreshIdleTimerIfNeeded(isBreak: false)
    }

    func updateBreakDuration(minutes: Int) {
        breakDurationMinutes = Self.clampedDuration(minutes)
        refreshIdleTimerIfNeeded(isBreak: true)
    }

    func start(isBreak: Bool = false) {
        let durationSeconds = durationSeconds(forBreak: isBreak)
        stopTimer()
        session.startTime = Date()
        session.remainingSeconds = durationSeconds
        session.durationSeconds = durationSeconds
        session.status = .running
        session.isBreak = isBreak
        resetFocusCheck()
        petEngine.handle(.focusStarted)
        startTimer()
    }

    func pause() {
        guard session.status == .running else { return }
        session.status = .paused
        stopTimer()
        petEngine.handle(.focusPaused)
    }

    func resume() {
        guard session.status == .paused else { return }
        session.status = .running
        petEngine.handle(.focusStarted)
        startTimer()
    }

    func end() {
        guard session.status == .running || session.status == .paused else { return }
        persistSession(wasCompleted: false)
        session.status = .ended
        session.remainingSeconds = durationSeconds(forBreak: session.isBreak)
        session.durationSeconds = session.remainingSeconds
        stopTimer()
        petEngine.handle(.appOpened)
    }

    func recordPotentialInterruptionStart(at date: Date = Date()) {
        guard shouldTrackFocusInterruptions else { return }
        guard session.currentAwayStart == nil else { return }
        session.currentAwayStart = date
    }

    func recordPotentialInterruptionEnd(at date: Date = Date()) {
        guard let awayStart = session.currentAwayStart else { return }
        session.currentAwayStart = nil

        let awaySeconds = max(0, Int(date.timeIntervalSince(awayStart)))
        guard awaySeconds > 0 else { return }

        let shouldCountInterruption = shouldTrackFocusInterruptions && awaySeconds >= FocusDefaults.minimumInterruptionSeconds
        if shouldCountInterruption {
            session.interruptionCount += 1
            session.totalAwaySeconds += awaySeconds
            session.lastAwaySeconds = awaySeconds
            returnReminderMessage = "Away for \(CyberPawFormatters.shortDuration(seconds: awaySeconds)). Let's continue with one small step."
        }

        applyElapsedAwayTime(awaySeconds)
    }

    func clearReturnReminder() {
        returnReminderMessage = nil
    }

    func finishSelectedTaskSession() {
        guard selectedTask != nil else { return }
        if session.status == .running || session.status == .paused {
            complete(notifyPet: false)
        }
        session.selectedTaskId = nil
    }

    private func complete(notifyPet: Bool = true) {
        persistSession(wasCompleted: true)
        session.status = .completed
        session.remainingSeconds = durationSeconds(forBreak: session.isBreak)
        session.durationSeconds = session.remainingSeconds
        stopTimer()
        if notifyPet {
            petEngine.handle(.taskCompleted)
        }
    }

    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        guard session.status == .running else { return }
        if session.remainingSeconds > 1 {
            session.remainingSeconds -= 1
        } else {
            session.remainingSeconds = 0
            complete()
        }
    }

    private func persistSession(wasCompleted: Bool) {
        let endTime = Date()
        let startTime = session.startTime ?? endTime
        let elapsed = max(0, session.durationSeconds - session.remainingSeconds)
        let completedSession = CompletedFocusSession(
            taskId: session.selectedTaskId,
            startTime: startTime,
            endTime: endTime,
            durationSeconds: elapsed,
            wasCompleted: wasCompleted,
            interruptionCount: session.interruptionCount,
            totalAwaySeconds: session.totalAwaySeconds
        )

        Task {
            do {
                try await focusRepository.saveCompletedSession(completedSession)
                errorMessage = nil
            } catch {
                errorMessage = "Could not save focus session."
            }
        }
    }

    private func durationSeconds(forBreak isBreak: Bool) -> Int {
        (isBreak ? breakDurationMinutes : workDurationMinutes) * 60
    }

    private var shouldTrackFocusInterruptions: Bool {
        session.status == .running && !session.isBreak
    }

    private func applyElapsedAwayTime(_ seconds: Int) {
        guard seconds > 0, session.status == .running else { return }

        if seconds >= session.remainingSeconds {
            session.remainingSeconds = 0
            complete()
        } else {
            session.remainingSeconds -= seconds
        }
    }

    private func resetFocusCheck() {
        session.interruptionCount = 0
        session.totalAwaySeconds = 0
        session.currentAwayStart = nil
        session.lastAwaySeconds = nil
        returnReminderMessage = nil
    }

    private func refreshIdleTimerIfNeeded(isBreak: Bool) {
        guard session.status == .idle || session.status == .completed || session.status == .ended else {
            return
        }
        guard session.isBreak == isBreak || session.status == .idle else {
            return
        }
        session.isBreak = isBreak
        session.remainingSeconds = durationSeconds(forBreak: isBreak)
        session.durationSeconds = session.remainingSeconds
    }

    private static func clampedDuration(_ minutes: Int) -> Int {
        min(max(minutes, FocusDefaults.minimumDurationMinutes), FocusDefaults.maximumDurationMinutes)
    }

    deinit {
        timer?.invalidate()
    }
}
