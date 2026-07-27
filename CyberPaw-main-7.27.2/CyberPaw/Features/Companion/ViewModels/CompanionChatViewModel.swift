import Foundation
import Combine

@MainActor
final class CompanionChatViewModel: ObservableObject {
    @Published var messages: [ChatMessage] = [
        ChatMessage(role: .cyberPaw, text: "Hi, I am CyberPaw. I can help you pick the next practical task.")
    ]
    @Published var draftMessage = ""
    @Published var isSending = false
    @Published var errorMessage: String?
    @Published var isListening = false
    @Published var availableStickers: [CompanionStickerDTO] = []
    @Published var selectedSticker: CompanionStickerDTO?

    private let taskRepository: TaskRepository
    private let memoryRepository: MemoryRepository
    private let memoryEventRepository: MemoryEventRepository?
    private let memoryExtractionCoordinator: MemoryExtractionCoordinator?
    private let companionService: PetCompanionService
    private let contextBuilder: CompanionMemoryContextBuilder?
    private let sessionID: UUID
    private var activeResponseRequestID: UUID?

    init(
        taskRepository: TaskRepository,
        memoryRepository: MemoryRepository,
        memoryEventRepository: MemoryEventRepository? = nil,
        focusRepository: FocusSessionRepository? = nil,
        memoryRetrievalService: MemoryRetrievalService? = nil,
        memoryExtractionCoordinator: MemoryExtractionCoordinator? = nil,
        companionService: PetCompanionService,
        sessionID: UUID = UUID()
    ) {
        self.taskRepository = taskRepository
        self.memoryRepository = memoryRepository
        self.memoryEventRepository = memoryEventRepository
        self.memoryExtractionCoordinator = memoryExtractionCoordinator
        self.companionService = companionService
        self.sessionID = sessionID
        if let memoryRetrievalService {
            self.contextBuilder = CompanionMemoryContextBuilder(
                taskRepository: taskRepository,
                focusRepository: focusRepository,
                memoryRetrievalService: memoryRetrievalService
            )
        } else {
            self.contextBuilder = nil
        }
    }

    func loadStickers() async {
        guard availableStickers.isEmpty else { return }
        availableStickers = (try? await companionService.fetchStickers()) ?? []
    }

    func send(forceComplete: Bool = false) {
        let text = draftMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || selectedSticker != nil || forceComplete else { return }

        draftMessage = ""
        let outgoingSticker = selectedSticker
        selectedSticker = nil
        let userMessage = ChatMessage(role: .user, text: text, sticker: outgoingSticker)
        messages.append(userMessage)
        isSending = true
        let requestID = UUID()
        activeResponseRequestID = requestID

        Task {
            do {
                let response = try await makeResponse(
                    text: text,
                    recentMessages: messages,
                    forceComplete: forceComplete,
                    sticker: outgoingSticker
                )
                guard activeResponseRequestID == requestID else { return }
                let sections = response.sections.isEmpty
                    ? [CompanionSectionDTO(type: "text", content: response.message, delayMS: 0, sticker: response.sticker)]
                    : response.sections
                for section in sections {
                    if section.delayMS > 0 {
                        try? await Task.sleep(for: .milliseconds(section.delayMS))
                    }
                    messages.append(ChatMessage(
                        role: .cyberPaw,
                        text: section.type == "text" ? section.content : "",
                        sticker: section.sticker
                    ))
                }
                isListening = !response.turn.isComplete
                errorMessage = nil

                if response.turn.isComplete {
                    let assistantMessage = ChatMessage(role: .cyberPaw, text: response.message)
                    let completedEvents = try? await persistCompletedInteractionEvents(
                        userMessage: userMessage,
                        assistantMessage: assistantMessage
                    )
                    if let completedEvents, let memoryExtractionCoordinator {
                        Task {
                            _ = try? await memoryExtractionCoordinator.extractAndApply(events: completedEvents)
                        }
                    }
                    try? await memoryRepository.saveConversationSummary(
                        ConversationSummary(summary: "User said: \(text). CyberPaw replied about tasks and encouragement.")
                    )
                }
            } catch {
                guard activeResponseRequestID == requestID else { return }
                errorMessage = "CyberPaw could not reply right now."
            }
            if activeResponseRequestID == requestID {
                activeResponseRequestID = nil
                isSending = false
            }
        }
    }

    private func makeResponse(
        text: String,
        recentMessages: [ChatMessage],
        forceComplete: Bool,
        sticker: CompanionStickerDTO?
    ) async throws -> PetResponse {
        if let contextBuilder {
            let request = try await contextBuilder.makeRequest(
                userMessage: text,
                recentMessages: recentMessages,
                sessionID: sessionID,
                inputComplete: forceComplete ? true : nil,
                stickers: sticker.map {
                    [CompanionStickerInput(id: $0.id, label: $0.label, description: $0.alt, imageURL: $0.assetURL, context: nil)]
                } ?? []
            )
            return try await companionService.generateCompanionResponse(
                request: request
            )
        }

        let tasks = try await taskRepository.fetchTasks()
        let preferences = try await memoryRepository.fetchPreferences()
        let summaries = try await memoryRepository.fetchRecentSummaries(limit: 5)
        return try await companionService.generatePetResponse(
            userMessage: text,
            taskContext: TaskPrioritizer.makeContext(from: tasks),
            memoryContext: MemoryContext(preferences: preferences, recentSummaries: summaries)
        )
    }

    private func persistCompletedInteractionEvents(
        userMessage: ChatMessage,
        assistantMessage: ChatMessage
    ) async throws -> [MemoryEvent] {
        guard memoryEventRepository != nil else { return [] }
        let userEvent = try await emitConversationEvent(for: userMessage)
        let assistantEvent = try await emitConversationEvent(for: assistantMessage)
        return [userEvent, assistantEvent]
    }

    @discardableResult
    private func emitConversationEvent(for message: ChatMessage) async throws -> MemoryEvent {
        let event = MemoryEvent(
            kind: .conversationMessage,
            sourceType: .conversationMessage,
            sourceObjectID: message.id,
            occurredAt: message.createdAt,
            payload: .conversationMessage(
                role: message.role.rawValue,
                textSnippet: MemoryEventSensitivityClassifier.snippet(message.text, limit: 240),
                characterCount: message.text.count
            ),
            sensitivity: MemoryEventSensitivityClassifier.classifyConversationText(message.text)
        )
        try await memoryEventRepository?.saveEvent(event)
        return event
    }
}
