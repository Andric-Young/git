import SwiftUI

enum AppFeatureFlags {
    // Keep pet creation available from Settings while testers validate the rest of the app.
    static let requiresInitialPetOnboarding = false
}

struct RootTabView: View {
    @ObservedObject var container: AppContainer
    @ObservedObject private var customizationViewModel: PetCustomizationViewModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab: AppTab = .home

    init(container: AppContainer) {
        self.container = container
        self._customizationViewModel = ObservedObject(
            wrappedValue: container.petCustomizationViewModel
        )
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            HomeView(
                taskViewModel: container.taskListViewModel,
                focusViewModel: container.focusViewModel,
                petEngine: container.petEngine,
                petManager: container.petManager,
                rewardRepository: container.rewardRepository,
                customizationViewModel: customizationViewModel,
                openFocus: {
                    selectedTab = .focus
                }
            )
            .tabItem {
                Label("Home", systemImage: "pawprint.fill")
            }
            .tag(AppTab.home)

            TaskListView(
                viewModel: container.taskListViewModel,
                focusViewModel: container.focusViewModel,
                openFocus: {
                    selectedTab = .focus
                }
            )
                .tabItem {
                    Label("Tasks", systemImage: "checklist")
                }
                .tag(AppTab.tasks)

            FocusView(
                viewModel: container.focusViewModel,
                taskViewModel: container.taskListViewModel
            )
                .tabItem {
                    Label("Focus", systemImage: "timer")
                }
                .tag(AppTab.focus)

            CompanionChatView(viewModel: container.companionChatViewModel)
                .tabItem {
                    Label("Chat", systemImage: "message.fill")
                }
                .tag(AppTab.chat)

            SettingsView(
                viewModel: container.settingsViewModel,
                memoryProfileViewModel: container.memoryProfileViewModel,
                petManager: container.petManager,
                customizationViewModel: customizationViewModel
            )
                .tabItem {
                    Label("Settings", systemImage: "gearshape.fill")
                }
                .tag(AppTab.settings)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                container.focusViewModel.recordPotentialInterruptionEnd()
            case .inactive, .background:
                container.focusViewModel.recordPotentialInterruptionStart()
            @unknown default:
                break
            }
        }
        .fullScreenCover(isPresented: Binding(
            get: {
                AppFeatureFlags.requiresInitialPetOnboarding &&
                !customizationViewModel.isOnboardingComplete
            },
            set: { _ in }
        )) {
            MeetYourPetView(
                viewModel: customizationViewModel,
                allowsDismiss: false
            )
        }
    }
}

private enum AppTab: Hashable {
    case home
    case tasks
    case focus
    case chat
    case settings
}
