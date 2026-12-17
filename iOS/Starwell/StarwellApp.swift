import SwiftUI
import StarCore

@main
struct StarwellApp: App {
    @State private var store = GameStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ConsoleView(store: store)
                .preferredColorScheme(.dark)
                .onChange(of: scenePhase) { _, phase in
                    if phase != .active { store.enterBackground() }
                }
        }
    }
}
