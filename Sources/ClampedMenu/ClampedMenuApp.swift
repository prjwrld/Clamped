import SwiftUI
import AppKit
import ClampedCore

@main
struct ClampedApp: App {
    @StateObject private var model = AppModel()
    /// Checked once at launch: show the setup window only until everything is in place.
    private let firstRun = !Installer.isFullySetUp

    var body: some Scene {
        MenuBarExtra {
            MenuView().environmentObject(model)
        } label: {
            Image(systemName: model.menuIcon)
        }
        .menuBarExtraStyle(.window)

        Window("Set Up Clamped", id: "setup") {
            SetupView().environmentObject(model)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(firstRun ? .presented : .suppressed)

        Window("Clamped Settings", id: "settings") {
            SettingsView().environmentObject(model)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
    }
}

/// Bring a window forward even though Clamped lives in the menu bar (no Dock icon).
@MainActor
func bringToFront() { NSApp.activate(ignoringOtherApps: true) }
