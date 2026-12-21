import SwiftUI
import AppKit
import AuditoryLinkCore

/// v0.11: a regular program — Dock icon + main window on launch, menu-bar extra for detail controls.
/// Closing the main window keeps capture/MCP running in the menu bar (reopen from Dock or menu bar).
struct AuditoryLinkMenuBarApp: App {
    @StateObject private var appState = AppState()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup(id: "main") {
            MainWindowView()
                .environmentObject(appState)
        }
        .defaultSize(width: 720, height: 560)
        .windowResizability(.contentMinSize)

        MenuBarExtra {
            MenuBarView()
                .environmentObject(appState)
        } label: {
            Label("Auditory Link", systemImage: appState.menuBarSymbol)
        }
        .menuBarExtraStyle(.window)
    }
}
