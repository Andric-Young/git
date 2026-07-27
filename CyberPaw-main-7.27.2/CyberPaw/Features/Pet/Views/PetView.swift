import SwiftUI

struct PetView: View {
    let state: PetState
    let rewardState: RewardState?
    @ObservedObject var petManager: PetManager
    let onAvatarTapped: () -> Void

    init(
        state: PetState,
        rewardState: RewardState? = nil,
        petManager: PetManager,
        onAvatarTapped: @escaping () -> Void = {}
    ) {
        self.state = state
        self.rewardState = rewardState
        self.petManager = petManager
        self.onAvatarTapped = onAvatarTapped
    }

    var body: some View {
        VStack(spacing: 10) {
            PetAvatarView(mood: state.mood, petManager: petManager)
                .onTapGesture(perform: onAvatarTapped)

            Text(state.label)
                .font(.headline)

            Text(state.message.replacingOccurrences(of: "CyberPaw", with: petManager.displayName))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            if let rewardState {
                HStack(spacing: 16) {
                    Label("\(rewardState.totalCompletedTasks)", systemImage: "checkmark.seal.fill")
                    Label("\(rewardState.currentStreak)", systemImage: "flame.fill")
                }
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        // Future MVP hook: route PetAvatarView through a real 3D animation engine.
    }
}
