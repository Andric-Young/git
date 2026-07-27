import SwiftUI

struct SettingsView: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject var memoryProfileViewModel: MemoryProfileViewModel
    @ObservedObject var petManager: PetManager
    @ObservedObject var customizationViewModel: PetCustomizationViewModel
    @State private var presentedSheet: SettingsSheet?
    @State private var isConfirmingReset = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Persistent Memory") {
                    NavigationLink {
                        MemoryProfileView(viewModel: memoryProfileViewModel)
                    } label: {
                        Label("Memory Profile", systemImage: "brain.head.profile")
                    }
                    Text("Review, edit, confirm, and delete what CyberPaw remembers.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Memory") {
                    TextField("Preferred name", text: $viewModel.preferences.preferredName)

                    Picker("Encouragement", selection: $viewModel.preferences.encouragementStyle) {
                        ForEach(EncouragementStyle.allCases) { style in
                            Text(style.label).tag(style)
                        }
                    }

                    Picker("Reminders", selection: $viewModel.preferences.reminderSensitivity) {
                        ForEach(ReminderSensitivity.allCases) { sensitivity in
                            Text(sensitivity.label).tag(sensitivity)
                        }
                    }
                }

                Section("Your Pet") {
                    LabeledContent("Active companion", value: petManager.displayName)
                    LabeledContent("Personality", value: petManager.petDNA.archetype)

                    Button("Edit Pet") {
                        presentedSheet = .studio
                    }
                    Button("Switch Pet") {
                        presentedSheet = .library
                    }
                    if AppFeatureFlags.requiresInitialPetOnboarding {
                        Button("Reset Onboarding", role: .destructive) {
                            isConfirmingReset = true
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        viewModel.save()
                    }
                }
            }
            .alert("Settings Error", isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(viewModel.errorMessage ?? "")
            }
            .confirmationDialog("Start Meet Your Pet again?", isPresented: $isConfirmingReset) {
                Button("Reset Onboarding", role: .destructive) {
                    customizationViewModel.resetOnboarding()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your saved pet remains available, but the onboarding flow will open again.")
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
        }
    }
}

private enum SettingsSheet: String, Identifiable {
    case studio
    case library

    var id: String { rawValue }
}
