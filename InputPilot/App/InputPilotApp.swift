import SwiftUI

@main
enum EntryPoint {
    static func main() {
#if DEBUG
        // Unit tests run inside this app. Booting the real one there would
        // start Sparkle and write into the installed app's settings.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            TestHostApp.main()
            return
        }
#endif
        InputPilotApp.main()
    }
}

#if DEBUG
private struct TestHostApp: App {
    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}
#endif

struct InputPilotApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appState = AppState()
    @StateObject private var loginItem = LoginItemController()
    @StateObject private var updaterService = UpdaterService()

    var body: some Scene {
        MenuBarExtra {
            MenuBarMenuView(updaterService: updaterService)
                .environmentObject(appState)
        } label: {
            MenuBarLabel(updaterService: updaterService)
                .environmentObject(appState)
        }

        Window("Welcome to InputPilot", id: "welcome") {
            WelcomeView()
                .environmentObject(appState)
                .environmentObject(loginItem)
        }
        .windowResizability(.contentSize)

        Window("Debug Log", id: "debug-log") {
            DebugLogView()
                .environmentObject(appState)
        }
        .defaultSize(width: 600, height: 500)

        Window("Settings", id: "settings") {
            SettingsView(updaterService: updaterService)
                .environmentObject(appState)
                .environmentObject(loginItem)
        }
        .defaultSize(width: 600, height: 600)
        .keyboardShortcut(",", modifiers: .command)
    }
}

/// macOS hides menu bar icons that do not fit next to the notch. Opening the
/// app again then has to lead somewhere, so it opens Settings.
private final class AppDelegate: NSObject, NSApplicationDelegate {
    static let reopenRequested = Notification.Name("InputPilotReopenRequested")

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows {
            NotificationCenter.default.post(name: Self.reopenRequested, object: nil)
        }
        return true
    }
}

/// The menu bar icon doubles as the app's only launch-time view, so it is the
/// one place that can open windows without the user clicking anything.
private struct MenuBarLabel: View {
    @ObservedObject var updaterService: UpdaterService

    @EnvironmentObject private var appState: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        // One image, not a branch per state: swapping views would run onAppear
        // again and open the welcome window in the middle of a session.
        Image(systemName: status.symbol)
            .accessibilityLabel(status.label)
            .onAppear {
                if appState.needsOnboarding {
                    open("welcome")
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: AppDelegate.reopenRequested)) { _ in
                open("settings")
            }
    }

    /// Changes only when InputPilot needs the user: it cannot switch, or an
    /// update is waiting behind other windows. Pausing is their own choice.
    private var status: (symbol: String, label: String) {
        if appState.needsPermissionOnboarding || appState.needsRelaunchAfterGrant {
            return ("exclamationmark.triangle", "InputPilot, needs attention")
        }

        if updaterService.pendingUpdateVersion != nil {
            return ("keyboard.badge.ellipsis", "InputPilot, update available")
        }

        return ("keyboard", "InputPilot")
    }

    private func open(_ windowId: String) {
        openWindow(id: windowId)
        NSApp.activate(ignoringOtherApps: true)
    }
}
