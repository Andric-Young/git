import SwiftUI

struct MeetYourPetView: View {
    @ObservedObject var viewModel: PetCustomizationViewModel
    let allowsDismiss: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                switch viewModel.step {
                case .identity:
                    PetIdentityStep(viewModel: viewModel)
                case .dna:
                    PetDNAStep(viewModel: viewModel)
                case .generating:
                    PetGeneratingStep(viewModel: viewModel)
                case .preview:
                    PetPreviewStep(viewModel: viewModel, finishStudio: finishStudio)
                case .meet:
                    PetMeetStep(viewModel: viewModel)
                }
            }
            .navigationTitle(viewModel.isStudioMode ? "Pet Studio" : "Meet Your Pet")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if allowsDismiss {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") {
                            if viewModel.step == .generating {
                                viewModel.pauseGeneration()
                            }
                            dismiss()
                        }
                    }
                }
            }
        }
        .interactiveDismissDisabled(!allowsDismiss || viewModel.step == .generating)
        .alert("Something went wrong", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }

    private func finishStudio() {
        dismiss()
    }
}

private struct PetIdentityStep: View {
    @ObservedObject var viewModel: PetCustomizationViewModel

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 34))
                        .foregroundStyle(.green)
                    Text("Create a companion, not just an avatar")
                        .font(.title2.bold())
                    Text("Your description becomes a persistent pet identity with its own appearance, animations, and personality.")
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            }

            Section("Identity") {
                TextField("Pet name", text: $viewModel.petName)
                    .textInputAutocapitalization(.words)

                Picker("Creature", selection: $viewModel.species) {
                    ForEach(PetSpecies.allCases) { species in
                        Text(species.label).tag(species)
                    }
                }
            }

            Section("Describe the appearance") {
                TextEditor(text: $viewModel.visualDescription)
                    .frame(minHeight: 120)
                Text("\(viewModel.visualDescription.count)/500")
                    .font(.caption)
                    .foregroundStyle(viewModel.visualDescription.count > 500 ? Color.red : Color.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                Text("Example: A tiny moss-covered earth titan with glowing green eyes and a gentle smile.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Button("Calibrate Personality") {
                    viewModel.proceedToDNA()
                }
                .frame(maxWidth: .infinity)
                .disabled(!viewModel.canContinueIdentity)
            }
        }
    }
}

private struct PetDNAStep: View {
    @ObservedObject var viewModel: PetCustomizationViewModel

    var body: some View {
        Form {
            Section {
                Text("How should your pet support you?")
                    .font(.title2.bold())
                Text("These five choices form a continuous Pet DNA used across messages, reminders, and reactions.")
                    .foregroundStyle(.secondary)
            }

            DNAQuestion(
                title: "After a difficult study session",
                lowLabel: "Give me space",
                highLabel: "Comfort me",
                value: $viewModel.dna.warmth
            )
            DNAQuestion(
                title: "When I need to get started",
                lowLabel: "Stay calm",
                highLabel: "Bring energy",
                value: $viewModel.dna.energy
            )
            DNAQuestion(
                title: "When I procrastinate",
                lowLabel: "Be gentle",
                highLabel: "Challenge me",
                value: $viewModel.dna.firmness
            )
            DNAQuestion(
                title: "When I finish a task",
                lowLabel: "Keep it subtle",
                highLabel: "Celebrate loudly",
                value: $viewModel.dna.playfulness
            )
            DNAQuestion(
                title: "While I am working",
                lowLabel: "Rarely interrupt",
                highLabel: "Check in often",
                value: $viewModel.dna.interruptionTolerance
            )

            Section("Your Pet DNA") {
                Label(viewModel.dna.archetype, systemImage: "waveform.path.ecg")
                    .font(.headline)
            }

            Section {
                Button("Generate \(viewModel.petName)") {
                    viewModel.generateInitialPet()
                }
                .frame(maxWidth: .infinity)
                Button("Back", role: .cancel) {
                    viewModel.step = .identity
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

private struct DNAQuestion: View {
    let title: String
    let lowLabel: String
    let highLabel: String
    @Binding var value: Double

    var body: some View {
        Section(title) {
            Slider(value: $value, in: 0...1, step: 0.25)
            HStack {
                Text(lowLabel)
                Spacer()
                Text(highLabel)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

private struct PetGeneratingStep: View {
    @ObservedObject var viewModel: PetCustomizationViewModel

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            ProgressView(value: progress, total: 1)
                .progressViewStyle(.linear)
                .padding(.horizontal, 36)
            HStack(alignment: .firstTextBaseline) {
                Text(viewModel.generationJob?.status.label ?? "Preparing generation")
                    .font(.title2.bold())
                Spacer()
                Text(progress, format: .percent.precision(.fractionLength(0)))
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 36)
            Text(statusDetail)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)

            if viewModel.isGenerationPollingPaused {
                Button("Continue Checking") { viewModel.resumeGeneration() }
                    .buttonStyle(.borderedProminent)
                Button("Cancel Generation", role: .destructive) {
                    viewModel.cancelGeneration()
                }
            } else if viewModel.generationJob?.status == .failed {
                Button("Retry") { viewModel.retry() }
                    .buttonStyle(.borderedProminent)
            } else {
                Button("Cancel", role: .cancel) { viewModel.cancelGeneration() }
            }
            Spacer()
        }
        .padding()
    }

    private var progress: Double {
        min(max(viewModel.generationJob?.progress ?? 0.03, 0), 1)
    }

    private var statusDetail: String {
        switch viewModel.generationJob?.status {
        case .queued:
            return "Your request is queued on the generation server."
        case .generating:
            return "Creating the reference character from your description."
        case .animating:
            return "Creating five consistent poses and turning them into animations. This is usually the longest stage."
        case .validating:
            return "Validating every animation before it is downloaded to your device."
        case .ready:
            return "The complete animation pack is ready."
        case .failed:
            return viewModel.generationJob?.recoverableError ?? "The server could not complete this generation."
        case nil:
            return "Sending your pet description to the generation server."
        }
    }
}

private struct PetPreviewStep: View {
    @ObservedObject var viewModel: PetCustomizationViewModel
    let finishStudio: () -> Void
    @State private var isAccepting = false

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                if let source = viewModel.pendingManifest?.assets[.idle]?.source {
                    GIFView(source: source)
                        .frame(width: 220, height: 200)
                        .background(.thinMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                } else {
                    Image(systemName: "pawprint.fill")
                        .font(.system(size: 70))
                        .frame(width: 220, height: 200)
                        .background(.thinMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }

                Text(viewModel.petName)
                    .font(.largeTitle.bold())
                Text(viewModel.dna.archetype)
                    .foregroundStyle(.secondary)

                if viewModel.isStudioMode, viewModel.pendingManifest != nil {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Describe one change")
                            .font(.headline)
                        TextField("Add brighter eyes and softer colors", text: $viewModel.refinementPrompt, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                        Button("Generate Refinement") {
                            viewModel.refine()
                        }
                        .buttonStyle(.bordered)
                        .disabled(viewModel.refinementPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding()
                    .background(Color.secondary.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                Button(isAccepting ? "Saving…" : (viewModel.isStudioMode ? "Use This Version" : "Meet My Pet")) {
                    Task {
                        isAccepting = true
                        let shouldDismiss = await viewModel.acceptGenerated()
                        isAccepting = false
                        if shouldDismiss { finishStudio() }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isAccepting || viewModel.pendingManifest == nil)

                if viewModel.isStudioMode {
                    Text("Your current version remains active until a complete new animation pack is accepted.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding()
        }
    }
}

private struct PetMeetStep: View {
    @ObservedObject var viewModel: PetCustomizationViewModel

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            if let source = viewModel.pendingManifest?.assets[.encouraging]?.source {
                GIFView(source: source)
                    .frame(width: 230, height: 210)
            }
            Text("Meet \(viewModel.petName)")
                .font(.largeTitle.bold())
            Text(PetBehaviorPolicy(context: viewModel.personalityContext).introduction())
                .font(.title3)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            Button("Start Our Journey") {
                viewModel.completeOnboarding()
            }
            .buttonStyle(.borderedProminent)
            Spacer()
        }
        .padding()
    }
}
