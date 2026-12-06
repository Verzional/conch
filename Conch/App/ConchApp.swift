import AppKit
import GhosttyTerminal
import SwiftUI

final class ConchAppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillTerminate(_ notification: Notification) {
        TerminalFileStaging.removeAllFiles()
    }
}

@main
struct ConchApp: App {
    @NSApplicationDelegateAdaptor(ConchAppDelegate.self) private var appDelegate
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            ContentView(appState: appState)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .sidebar) {
                Button(appState.isSidebarVisible ? "Hide Sidebar" : "Show Sidebar") {
                    withAnimation(ConchTheme.sidebarAnimation) {
                        appState.isSidebarVisible.toggle()
                    }
                }
                .keyboardShortcut("b", modifiers: .command)
            }
        }
    }
}
