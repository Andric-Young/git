# CyberPaw

CyberPaw is an iOS-native AI cyber pet productivity companion. The current product includes local task management, AI task decomposition, Smart Schedule, a task-aware companion, persistent memory, a Pomodoro-style focus timer, reward state, and pet-state animation.

## Meet Your Pet MVP

Stage 1 now includes a first-launch onboarding flow where users name and describe a pet, calibrate a five-dimensional Pet DNA, generate a validated five-animation pack, and meet the resulting companion. Accepted profiles, prompt history, Pet DNA, versioned manifests, and local animation paths persist across launches. Pet Studio supports refinement while keeping the previous version active until the replacement has downloaded and passed validation.

The app uses `DemoPetGenerationService` when no backend is configured, giving classroom demos a deterministic offline fallback. Set `PET_GENERATION_BASE_URL` in the Xcode scheme to use the async HTTP generation proxy instead. See [backend/README.md](backend/README.md) for setup and the provider integration point.

## Smart Schedule

Open Tasks and tap the calendar icon to build a daily plan from existing incomplete tasks and saved decomposition steps. The scheduler applies the same deadline and priority ordering as task recommendation, estimates a 15-, 25-, or 45-minute focus block from task content, and leaves five minutes between blocks. Users choose only their available time window.

Applying a plan saves it locally through `LocalSmartScheduleRepository`. Selecting `Use in Focus` transfers the task and block duration to Focus, but the user still confirms before the timer starts. The scheduler does not replace an active focus session and does not require the LLM or network connection.

## Getting Started

Open `CyberPaw.xcodeproj` in Xcode, select the `CyberPaw` scheme, and run the app on an iOS simulator or iOS device. The current target is iOS 17.0 or later.

Direct tools, SDKs, libraries, and APIs:

| Area | Dependency | Used for | Link |
| --- | --- | --- | --- |
| Development | Xcode | Building, signing, and running the iOS app | [Xcode](https://developer.apple.com/xcode/) |
| Language | Swift | App implementation language | [Swift](https://www.swift.org/) |
| Platform SDK | iOS SDK | Native iPhone and iPad app runtime | [iOS](https://developer.apple.com/ios/) |
| Front end | SwiftUI | Screens, navigation, forms, lists, and state-driven UI | [SwiftUI](https://developer.apple.com/xcode/swiftui/) |
| Front end state | Combine | `ObservableObject` and `@Published` state updates used by view models and the pet engine | [Combine](https://developer.apple.com/documentation/combine) |
| Core runtime | Foundation | Dates, UUIDs, `Timer`, `FileManager`, JSON encoding/decoding, and `UserDefaults` | [Foundation](https://developer.apple.com/documentation/foundation) |
| Rendering | UIKit | `UIImageView` bridge used to render animated pet GIFs inside SwiftUI | [UIKit](https://developer.apple.com/documentation/uikit) |
| Rendering | ImageIO | GIF frame decoding and frame-duration reading | [ImageIO](https://developer.apple.com/documentation/imageio) |
| Back end / AI | FastAPI + Qwen/DashScope | `backend/` exposes companion, memory extraction, embeddings, and pet-generation APIs while keeping provider keys off the device | [DashScope](https://help.aliyun.com/zh/model-studio/) |
| Pet generation | Qwen-Image-2.0-Pro | Pet appearance generation and reference-based refinement behind the unified backend | [Qwen-Image API](https://help.aliyun.com/en/model-studio/qwen-image-api) |

Current third-party iOS runtime libraries detected in the Xcode project: none. The iOS app remains local-first and uses Apple SDK frameworks only. The optional Python backend uses FastAPI and keeps model-provider details behind server-side adapters.

## Persistent Memory

CyberPaw's persistent-memory subsystem implements the iOS-side architecture for CyberPaw-Mem. It is local-first, evidence-grounded, and designed so model providers remain behind backend/service boundaries. No provider API key or direct OpenAI/model call is stored in the iOS client.

The implemented flow is:

1. Feature actions and chat turns are converted into typed memory events for conversation, task, focus, reward, and Memory Profile activity.
2. Companion chat builds a retrieval query and asks `HybridMemoryRetrievalService` for active, temporally valid memories.
3. Retrieved memories are serialized by `CompanionMemoryContextBuilder` as untrusted contextual evidence for `PetCompanionService`.
4. After a response, completed interaction events are passed to `MemoryExtractionCoordinator`.
5. The extraction boundary validates structured mutation proposals before `MemoryMutationManager` applies append, merge, replace, expire, or delete operations.
6. `LocalMemoryRepository` persists versioned records, evidence, suppression rules, and legacy-summary migration state in local JSON.
7. `MemoryProfileViewModel` and `MemoryProfileView` expose active/candidate/superseded/expired memories for confirmation, correction, category disabling, scoped deletion, and clear-all governance.
8. `MemoryDeletionCoordinator` tombstones records, removes embeddings/derived artifacts where available, clears matching legacy summaries, and creates suppression rules to prevent immediate reconstruction.
9. `MemoryEvaluationHarness` provides deterministic CyberPaw-MemEval fixtures for comparing no-memory, recent-summary, dialogue-vector, structured-temporal, full CyberPaw-Mem, and no-user-control baselines without claiming unmeasured empirical gains.

Retrieval eligibility is intentionally strict: deleted, superseded, expired, suppressed, temporally invalid, low-confidence, or disallowed-sensitivity records are excluded from companion memory context. User-verified memories cannot be silently replaced, expired, or deleted by automated mutation authority; the mutation manager returns a review-required outcome instead.

Current implementation files are concentrated under `CyberPaw/Core/Models/*Memory*.swift`, `CyberPaw/Features/Memory`, `CyberPaw/Features/Companion`, and the memory event hooks in task, focus, and reward repositories. Research notes and prompt-by-prompt status are under `Research/PersistentMemoryPaper`.

Current limitations:

- The production LLM and embedding providers are adapter boundaries only. The app uses deterministic/mock services for tests and must call a backend for real provider access.
- Persistence is local JSON rather than SwiftData, SQLite, or a synchronized backend database.
- Evaluation fixtures verify system mechanics and metric calculation, not real user outcome improvements.
- Deletion cannot control retention inside future external model-provider logs; the implementation therefore keeps provider access out of the iOS client and includes an external-retention notice in deletion results.

## Model and Engine

### Story Map

![CyberPaw story map](docs/images/story_map_1.png)

### Engine Architecture

CyberPaw uses a lightweight SwiftUI-native engine layer rather than a separate game engine. Feature view models translate user actions into repository updates, companion context, reward changes, timer behavior, and pet-state events. Apple frameworks provide the lower-level services for storage, timers, preferences, observation, and image rendering.

```mermaid
flowchart TD
    User["User Input"] --> UI["SwiftUI Views\nHome, Tasks, Focus, Chat, Settings"]

    UI --> VM["View Models\nTaskListViewModel\nFocusViewModel\nCompanionChatViewModel\nSettingsViewModel"]

    VM --> Tasks["Task Repository"]
    VM --> Focus["Focus Session Repository"]
    VM --> Memory["Memory Repository"]
    VM --> Rewards["Reward Repository"]
    VM --> Companion["PetCompanionService\ncurrently mock AI service"]
    VM --> PetEngine["PetEngine\npet state machine"]

    Tasks --> Store["FileStorageStore\nlocal JSON files"]
    Focus --> Store
    Memory --> Store
    Rewards --> Store

    PetEngine --> PetState["PetState / PetMood"]
    PetState --> PetManager["PetManager\nselected pet + GIF mapping"]
    PetManager --> PetView["PetView / GIFView\nUIKit + ImageIO rendering"]

    Companion --> TaskPrioritizer["TaskPrioritizer"]
    TaskPrioritizer --> Companion
    Companion --> VM

    Store --> OS["iOS FileManager\nDocuments Directory"]
    PetManager --> Defaults["UserDefaults\nselected pet ID"]
    VM --> Timer["iOS Timer\nfocus countdown"]
```

Engine components:

| Block | Implementation plan |
| --- | --- |
| `AppContainer` | Composition root. Builds repositories, services, `PetEngine`, `PetManager`, and view models in one place so future service replacement is localized. |
| User input and SwiftUI views | User actions begin in `HomeView`, `TaskListView`, `FocusView`, `CompanionChatView`, `SettingsView`, and pet views. These screens display observable state and forward commands to view models. |
| View models | `TaskListViewModel`, `FocusViewModel`, `CompanionChatViewModel`, and `SettingsViewModel` act as controllers for each feature. They run async work, handle errors, and update published state. |
| Repository protocols and local repositories | `TaskRepository`, `MemoryRepository`, `FocusSessionRepository`, and `RewardRepository` define data boundaries. `LocalTaskRepository`, `LocalMemoryRepository`, `LocalFocusSessionRepository`, and `LocalRewardRepository` implement them for the current local-first MVP. |
| `FileStorageStore` and iOS `FileManager` | Shared JSON persistence helper. It writes task, memory, focus-session, and reward data into the app Documents directory using `JSONEncoder`, `JSONDecoder`, and `FileManager`. |
| `PetCompanionService` and `TaskPrioritizer` | Async companion-response boundary. Today it is implemented by `MockPetCompanionService`, which uses task priority and deadline context to generate practical encouragement. Later it can call a backend/LLM without changing the UI layer. |
| `PetEngine` | Observable pet state machine. It maps events such as `focusStarted`, `taskCompleted`, `taskDueSoon`, `longInactive`, and `appOpened` to `PetState`. |
| `PetState` / `PetMood` | Domain state describing the pet's current mood, label, message, and rendering intent. |
| `PetManager` and `UserDefaults` | Owns selected pet metadata, persists selected pet ID in `UserDefaults`, and maps pet mood to the correct animation asset. |
| `PetView` / `GIFView` | Pet rendering layer. `PetView` chooses the pet presentation, while `GIFView` bridges SwiftUI to UIKit and uses ImageIO for GIF frame loading and timing. |
| iOS `Timer` | Drives the focus countdown in `FocusViewModel` and triggers completion or interruption state changes. |
| `BackendClientPlaceholder` | Reserved integration point for authenticated backend calls. It is not active in the current build. |

Data flow is local-first: view models write task, memory, focus-session, and reward data through repositories into `FileStorageStore`, which persists JSON in the iOS Documents directory. Control flow is event-based: views call view models, view models call repositories/services, focus sessions use an iOS timer, and task/focus/chat outcomes emit pet events. Companion flow is context-driven: `PetCompanionService` uses prioritized task context and returns messages back to the view models. Rendering flow is state-driven: `PetEngine.currentState` becomes `PetState` / `PetMood`, `PetManager` chooses the selected pet GIF, and `PetView` / `GIFView` renders the selected asset.

## APIs and Controller

The current front end communicates with the engine through Swift protocols and observable view models, not through HTTP. Planned remote APIs are listed separately below.

### Current Internal APIs

| API | Methods | Front-end use |
| --- | --- | --- |
| `TaskRepository` | `fetchTasks()`, `saveTask(_:)`, `deleteTask(id:)` | Task list editing, focus-task selection, and companion task context. |
| `MemoryRepository` | `fetchPreferences()`, `savePreferences(_:)`, `fetchRecentSummaries(limit:)`, `saveConversationSummary(_:)` | Settings, companion personalization, and conversation-memory storage. |
| `FocusSessionRepository` | `fetchCompletedSessions()`, `saveCompletedSession(_:)` | Pomodoro session persistence. |
| `RewardRepository` | `fetchRewardState()`, `saveRewardState(_:)`, `recordTaskCompletion(taskId:completedAt:)` | Completion count, streak, and celebration mood updates. |
| `PetCompanionService` | `generatePetResponse(userMessage:taskContext:memoryContext:)` | Chat replies and completion encouragement. |
| `PetEngine` | `handle(_:)`, `apply(_:)`, `currentState`, `currentMood` | Converts app events into pet mood/state for rendering. |
| `PetManager` | `selectPet(_:)`, `gifName(for:)`, `availablePets`, `selectedPet` | Pet selection and animation asset lookup. |
| `FileStorageStore` | `load(_:key:default:)`, `save(_:key:)` | Internal persistence helper used by local repositories. |

### Controller Layer

| Controller | Responsibilities |
| --- | --- |
| `TaskListViewModel` | Loads prioritized tasks, saves task drafts, deletes tasks, toggles completion, updates reward state, and requests completion encouragement. |
| `FocusViewModel` | Loads active tasks, selects a focus task, starts/pauses/resumes/ends timer sessions, persists completed sessions, and emits focus pet events. |
| `CompanionChatViewModel` | Sends user chat messages, builds task and memory context, requests companion responses, appends messages, and saves conversation summaries. |
| `SettingsViewModel` | Loads and saves user preferences such as preferred name, encouragement style, and reminder sensitivity. |

### Backend API Design

The repository now includes a minimal FastAPI backend under `Backend/`. The iOS app still defaults to mock/deterministic services unless `CYBERPAW_BACKEND_BASE_URL` and `CYBERPAW_BACKEND_USER_ID` are configured. Provider API keys must be configured only on the server.

| Endpoint | Request | Response | Purpose |
| --- | --- | --- | --- |
| `GET /health` | none | `{ "ok": true }` | Server liveness check. |
| `POST /v1/companion/respond` | `CompanionMemoryRequest` | `CompanionBackendResponseDTO` | Generate a context-aware companion reply through the backend/LLM. |
| `POST /v1/memory/extract` | `MemoryExtractionRequestDTO` | `MemoryExtractionResponseDTO` | Return validated memory-mutation proposals; the backend does not mutate the iOS store. |
| `POST /v1/embeddings` | `userID`, `text` | `embedding`, `model` | Generate embeddings through the server so provider keys stay out of the iOS app. |

Development server target:

```text
http://121.43.245.254:8000
```

For real user data, prefer HTTPS. If HTTP is used temporarily for simulator or internal testing, configure a narrow App Transport Security exception rather than weakening the memory/security model.

## View UI/UX


## Team Roster

| Team member | jAccount | Task assignment | Key strength |
| --- | --- | --- | --- |
| Zihao He | `he0610` | 3D pet display and animation. | 3D rendering and animation. |
| Yiwei Xia | `duoduo1613110029` | Combine model and animation, event handling, and UI. | System architecture and AI integration. |
| Shushen Lu | `lushushen` | Chat, including LLM API integration and long-term memory. | LLM memory and database. |
| Haoxuan Xie | `xhx123` | Personalization, including UI, text input, model generation, saving, and switching. | LLM API. |
