import Foundation
import Combine

@MainActor
final class AppContainer: ObservableObject {
    let taskRepository: TaskRepository
    let smartScheduleRepository: SmartScheduleRepository
    let memoryRepository: MemoryRepository
    let memoryEventRepository: MemoryEventRepository
    let memoryMutationManager: MemoryMutationManager
    let memoryEvidenceAggregator: MemoryEvidenceAggregator
    let memoryExtractionService: MemoryExtractionService
    let memoryExtractionCoordinator: MemoryExtractionCoordinator
    let memoryRetrievalService: MemoryRetrievalService
    let memoryDeletionCoordinator: MemoryDeletionCoordinator
    let focusRepository: FocusSessionRepository
    let rewardRepository: RewardRepository
    let petCompanionService: PetCompanionService
    let taskDecompositionService: TaskDecompositionService
    let petRepository: PetRepository
    let petGenerationService: PetGenerationService

    let petEngine: PetEngine
    let petManager: PetManager
    let petCustomizationViewModel: PetCustomizationViewModel
    let taskListViewModel: TaskListViewModel
    let focusViewModel: FocusViewModel
    let companionChatViewModel: CompanionChatViewModel
    let memoryProfileViewModel: MemoryProfileViewModel
    let settingsViewModel: SettingsViewModel

    private init(
        taskRepository: TaskRepository,
        smartScheduleRepository: SmartScheduleRepository,
        memoryRepository: MemoryRepository,
        memoryEventRepository: MemoryEventRepository,
        memoryMutationManager: MemoryMutationManager,
        memoryEvidenceAggregator: MemoryEvidenceAggregator,
        memoryExtractionService: MemoryExtractionService,
        memoryExtractionCoordinator: MemoryExtractionCoordinator,
        memoryRetrievalService: MemoryRetrievalService,
        memoryDeletionCoordinator: MemoryDeletionCoordinator,
        focusRepository: FocusSessionRepository,
        rewardRepository: RewardRepository,
        petCompanionService: PetCompanionService,
        taskDecompositionService: TaskDecompositionService,
        petRepository: PetRepository,
        petGenerationService: PetGenerationService,
        petEngine: PetEngine,
        petManager: PetManager
    ) {
        self.taskRepository = taskRepository
        self.smartScheduleRepository = smartScheduleRepository
        self.memoryRepository = memoryRepository
        self.memoryEventRepository = memoryEventRepository
        self.memoryMutationManager = memoryMutationManager
        self.memoryEvidenceAggregator = memoryEvidenceAggregator
        self.memoryExtractionService = memoryExtractionService
        self.memoryExtractionCoordinator = memoryExtractionCoordinator
        self.memoryRetrievalService = memoryRetrievalService
        self.memoryDeletionCoordinator = memoryDeletionCoordinator
        self.focusRepository = focusRepository
        self.rewardRepository = rewardRepository
        self.petRepository = petRepository
        self.petGenerationService = petGenerationService
        self.petEngine = petEngine
        self.petManager = petManager

        self.petCompanionService = petCompanionService
        self.taskDecompositionService = taskDecompositionService
        self.petCustomizationViewModel = PetCustomizationViewModel(
            repository: petRepository,
            generationService: petGenerationService,
            petManager: petManager,
            memoryRepository: memoryRepository
        )

        self.taskListViewModel = TaskListViewModel(
            repository: taskRepository,
            smartScheduleRepository: smartScheduleRepository,
            rewardRepository: rewardRepository,
            companionService: petCompanionService,
            decompositionService: taskDecompositionService,
            petEngine: petEngine
        )
        self.focusViewModel = FocusViewModel(
            taskRepository: taskRepository,
            focusRepository: focusRepository,
            petEngine: petEngine
        )
        self.companionChatViewModel = CompanionChatViewModel(
            taskRepository: taskRepository,
            memoryRepository: memoryRepository,
            memoryEventRepository: memoryEventRepository,
            focusRepository: focusRepository,
            memoryRetrievalService: memoryRetrievalService,
            memoryExtractionCoordinator: memoryExtractionCoordinator,
            companionService: petCompanionService
        )
        self.memoryProfileViewModel = MemoryProfileViewModel(
            repository: memoryRepository,
            deletionCoordinator: memoryDeletionCoordinator
        )
        self.settingsViewModel = SettingsViewModel(memoryRepository: memoryRepository)
    }

    static func makeDefault() -> AppContainer {
        let backendConfiguration = BackendClientConfiguration.fromEnvironment()
        let storage = FileStorageStore()
        let memoryEventRepository = LocalMemoryEventRepository(storage: storage)
        let taskRepository = LocalTaskRepository(
            storage: storage,
            memoryEventRepository: memoryEventRepository
        )
        let smartScheduleRepository = LocalSmartScheduleRepository(storage: storage)
        let memoryRepository = LocalMemoryRepository(
            storage: storage,
            memoryEventRepository: memoryEventRepository
        )
        let memoryMutationManager = MemoryMutationManager(repository: memoryRepository)
        let memoryEvidenceAggregator = MemoryEvidenceAggregator()
        let memoryExtractionService: MemoryExtractionService
        if let backendConfiguration {
            memoryExtractionService = BackendMemoryExtractionService(configuration: backendConfiguration)
        } else {
            memoryExtractionService = MockMemoryExtractionService()
        }
        let memoryExtractionCoordinator = MemoryExtractionCoordinator(
            repository: memoryRepository,
            eventRepository: memoryEventRepository,
            extractionService: memoryExtractionService,
            mutationManager: memoryMutationManager
        )
        let memoryEmbeddingIndex = InMemoryEmbeddingIndex()
        let embeddingService: EmbeddingService
        if let backendConfiguration {
            embeddingService = BackendEmbeddingService(configuration: backendConfiguration)
        } else {
            embeddingService = DeterministicEmbeddingService()
        }
        let memoryRetrievalService = HybridMemoryRetrievalService(
            repository: memoryRepository,
            embeddingService: embeddingService,
            embeddingIndex: memoryEmbeddingIndex
        )
        let memoryDeletionCoordinator = MemoryDeletionCoordinator(
            repository: memoryRepository,
            eventRepository: memoryEventRepository,
            embeddingIndex: memoryEmbeddingIndex
        )
        let focusRepository = LocalFocusSessionRepository(
            storage: storage,
            memoryEventRepository: memoryEventRepository
        )
        let rewardRepository = LocalRewardRepository(
            storage: storage,
            memoryEventRepository: memoryEventRepository
        )
        let petRepository = LocalPetRepository(storage: storage)
        let petEngine = PetEngine()
        let petManager = PetManager(petRepository: petRepository)

        let companionService: PetCompanionService
        let taskDecompositionService: TaskDecompositionService
        if let backendConfiguration {
            companionService = BackendPetCompanionService(configuration: backendConfiguration)
            taskDecompositionService = BackendTaskDecompositionService(configuration: backendConfiguration)
        } else {
            companionService = MockPetCompanionService {
                PetPersonalityContext(name: petManager.displayName, dna: petManager.petDNA)
            }
            taskDecompositionService = UnavailableTaskDecompositionService()
        }

        let generationService: PetGenerationService
        if
            let rawURL = ProcessInfo.processInfo.environment["PET_GENERATION_BASE_URL"]
                ?? ProcessInfo.processInfo.environment["CYBERPAW_BACKEND_BASE_URL"]
                ?? Bundle.main.object(forInfoDictionaryKey: "PET_GENERATION_BASE_URL") as? String,
            let baseURL = URL(string: rawURL),
            !rawURL.isEmpty
        {
            generationService = RemotePetGenerationService(baseURL: baseURL)
        } else {
            generationService = DemoPetGenerationService()
        }

        return AppContainer(
            taskRepository: taskRepository,
            smartScheduleRepository: smartScheduleRepository,
            memoryRepository: memoryRepository,
            memoryEventRepository: memoryEventRepository,
            memoryMutationManager: memoryMutationManager,
            memoryEvidenceAggregator: memoryEvidenceAggregator,
            memoryExtractionService: memoryExtractionService,
            memoryExtractionCoordinator: memoryExtractionCoordinator,
            memoryRetrievalService: memoryRetrievalService,
            memoryDeletionCoordinator: memoryDeletionCoordinator,
            focusRepository: focusRepository,
            rewardRepository: rewardRepository,
            petCompanionService: companionService,
            taskDecompositionService: taskDecompositionService,
            petRepository: petRepository,
            petGenerationService: generationService,
            petEngine: petEngine,
            petManager: petManager
        )
    }
}
