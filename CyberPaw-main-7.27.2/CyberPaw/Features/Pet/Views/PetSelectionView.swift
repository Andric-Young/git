import SwiftUI

struct PetSelectionView: View {
    @ObservedObject var petManager: PetManager
    @ObservedObject var customizationViewModel: PetCustomizationViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage: String?
    @State private var presentedSheet: PetSelectionSheet?

    private let columns = [
        GridItem(.adaptive(minimum: 140), spacing: 14)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(petManager.selectionOptions) { option in
                            Button {
                                Task {
                                    do {
                                        try await petManager.select(option)
                                        dismiss()
                                    } catch {
                                        errorMessage = error.localizedDescription
                                    }
                                }
                            } label: {
                                PetSelectionCard(
                                    option: option,
                                    isSelected: petManager.isSelected(option)
                                )
                            }
                            .buttonStyle(.plain)
                            .contentShape(Rectangle())
                        }
                    }

                    Button {
                        presentedSheet = .newPet
                    } label: {
                        Label("Custom a New Pet", systemImage: "wand.and.stars")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityHint("Opens Pet Studio to create a new companion")
                }
                .padding()
            }
            .navigationTitle("Choose Pet")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
            }
            .alert("Unable to switch pets", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .sheet(item: $presentedSheet) { sheet in
                switch sheet {
                case .newPet:
                    PetStudioView(viewModel: customizationViewModel, mode: .create)
                }
            }
        }
    }
}

private enum PetSelectionSheet: String, Identifiable {
    case newPet

    var id: String { rawValue }
}

private struct PetSelectionCard: View {
    let option: PetSelectionOption
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 10) {
            petPreview
                .frame(width: 112, height: 96)
                .background(Color.secondary.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Text(option.displayName)
                .font(.headline)
                .multilineTextAlignment(.center)

            if option.isCustom {
                Label("Custom", systemImage: "sparkles")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if isSelected {
                Label("Selected", systemImage: "checkmark.circle.fill")
                    .font(.caption.bold())
                    .foregroundStyle(.green)
            }
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(.thinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isSelected ? Color.green : Color.clear, lineWidth: 2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(option.displayName) pet")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var petPreview: some View {
        #if canImport(UIKit)
        if let image = GIFImageLoader.firstFrame(source: option.previewSource) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .padding(8)
        } else {
            Image(systemName: "pawprint.fill")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
        }
        #else
        Image(systemName: "pawprint.fill")
            .font(.largeTitle)
            .foregroundStyle(.secondary)
        #endif
    }
}
