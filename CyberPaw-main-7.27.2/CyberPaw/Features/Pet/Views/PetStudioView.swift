import SwiftUI

enum PetStudioMode {
    case edit
    case create
}

struct PetStudioView: View {
    @ObservedObject var viewModel: PetCustomizationViewModel
    var mode: PetStudioMode = .edit

    var body: some View {
        MeetYourPetView(viewModel: viewModel, allowsDismiss: true)
            .onAppear {
                switch mode {
                case .edit:
                    viewModel.beginStudio()
                case .create:
                    viewModel.beginNewPet()
                }
            }
    }
}
