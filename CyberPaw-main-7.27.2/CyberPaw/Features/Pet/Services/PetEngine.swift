import Foundation
import Combine

@MainActor
final class PetEngine: ObservableObject {
    @Published private(set) var currentState: PetState = .idle

    var currentMood: PetMood {
        currentState.mood
    }

    func handle(_ event: PetEvent) {
        switch event {
        case .appOpened:
            currentState = .idle
        case .focusStarted:
            currentState = .focused
        case .focusPaused:
            currentState = .paused
        case .taskDueSoon:
            currentState = .encouraging
        case .taskCompleted:
            currentState = .celebrating
        case .longInactive:
            currentState = .sleepy
        }
    }

    func apply(_ state: PetState) {
        currentState = state
    }
}
