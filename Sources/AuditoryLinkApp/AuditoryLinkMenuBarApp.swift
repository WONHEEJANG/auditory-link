import SwiftUI
import AuditoryLinkCore

struct AuditoryLinkMenuBarApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
                .environmentObject(appState)
        } label: {
            Label("Auditory Link", systemImage: appState.menuBarSymbol)
        }
        .menuBarExtraStyle(.window)
    }
}
