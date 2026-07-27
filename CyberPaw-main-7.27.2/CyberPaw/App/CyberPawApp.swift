import SwiftUI

@main
struct CyberPawApp: App {
    @StateObject private var container = AppContainer.makeDefault()

    var body: some Scene {
        WindowGroup {
            RootTabView(container: container)
        }
    }
}

