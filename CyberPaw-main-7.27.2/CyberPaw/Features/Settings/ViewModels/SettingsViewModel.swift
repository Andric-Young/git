import Foundation
import Combine

@MainActor
final class SettingsViewModel: ObservableObject {
    @Published var preferences = UserPreferences.default
    @Published var errorMessage: String?

    private let memoryRepository: MemoryRepository

    init(memoryRepository: MemoryRepository) {
        self.memoryRepository = memoryRepository
        Task { await load() }
    }

    func load() async {
        do {
            preferences = try await memoryRepository.fetchPreferences()
            errorMessage = nil
        } catch {
            errorMessage = "Could not load preferences."
        }
    }

    func save() {
        Task {
            do {
                try await memoryRepository.savePreferences(preferences)
                errorMessage = nil
            } catch {
                errorMessage = "Could not save preferences."
            }
        }
    }
}
