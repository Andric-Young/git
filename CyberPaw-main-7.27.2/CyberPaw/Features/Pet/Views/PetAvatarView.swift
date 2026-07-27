import SwiftUI

struct PetAvatarView: View {
    let mood: PetMood
    @ObservedObject var petManager: PetManager

    var body: some View {
        GIFView(source: petManager.assetSource(for: mood))
            .frame(width: 144, height: 124)
            .background(.thinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityLabel("\(petManager.displayName) pet avatar")
    }
}
