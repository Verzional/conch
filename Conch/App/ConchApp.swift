import AppKit
import GhosttyTerminal
import Sparkle
import SwiftUI

@MainActor
private final class ConchUpdater {
    private let controller: SPUStandardUpdaterController?

    init() {
        let isRunningTests =
            ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        if isRunningTests {
            controller = nil
        } else {
            controller = SPUStandardUpdaterController(
                startingUpdater: true,
                updaterDelegate: nil,
                userDriverDelegate: nil
            )
        }
    }

    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }
}

final class ConchAppDelegate: NSObject, NSApplicationDelegate {
    var onWillTerminate: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationWillTerminate(_ notification: Notification) {
        onWillTerminate?()
        ConchShellIntegration.cleanupStagedScrollbacks()
        TerminalFileStaging.removeAllFiles()
    }
}

@main
struct ConchApp: App {
    @NSApplicationDelegateAdaptor(ConchAppDelegate.self) private var appDelegate
    @State private var appState: AppState
    @State private var updater = ConchUpdater()
    @State private var notificationCoordinator = NotificationCoordinator()

    init() {
        ProcessLimits.raiseFileDescriptorLimit()
        _appState = State(initialValue: AppState())
    }

    var body: some Scene {
        WindowGroup {
            ContentView(appState: appState, notificationCoordinator: notificationCoordinator)
                .onAppear {
                    let state = appState
                    appDelegate.onWillTerminate = { [weak state] in
                        state?.persistSessionAndScrollbacksSync()
                        state?.stopWatchingWorkspaces()
                    }
                    notificationCoordinator.onSelectTab = { [weak state] workspaceID, tabID in
                        state?.focusTab(workspaceID: workspaceID, tabID: tabID)
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    updater.checkForUpdates()
                }
            }

            CommandGroup(replacing: .sidebar) {
                Button(appState.isSidebarVisible ? "Hide Sidebar" : "Show Sidebar") {
                    withAnimation(ConchTheme.sidebarAnimation) {
                        appState.isSidebarVisible.toggle()
                    }
                }
                .keyboardShortcut("b", modifiers: .command)
            }

            CommandGroup(replacing: .newItem) {
                Button("New Tab") { appState.newTabInActiveWorkspace() }
                    .keyboardShortcut("t", modifiers: .command)
            }

            CommandGroup(replacing: .saveItem) {
                Button("Close Tab") { handleCloseShortcut() }
                    .keyboardShortcut("w", modifiers: .command)
            }

            CommandGroup(after: .pasteboard) {
                Divider()
                Button("Copy Last Command & Output") {
                    appState.requestBlockCopy(mode: .all)
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])

                Button("Copy Last Command Output") {
                    appState.requestBlockCopy(mode: .output)
                }

                Button("Copy Last Command") {
                    appState.requestBlockCopy(mode: .command)
                }

                Divider()

                Button("Find…") {
                    appState.openTerminalSearch()
                }
                .keyboardShortcut("f", modifiers: .command)

                Button("Find Next") {
                    appState.findNextInTerminal()
                }
                .keyboardShortcut("g", modifiers: .command)

                Button("Find Previous") {
                    appState.findPreviousInTerminal()
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])
            }

            CommandMenu("Workspaces") {
                Button("Add Workspace…") { appState.requestAddWorkspacePicker() }
                    .keyboardShortcut("o", modifiers: .command)

                Divider()

                Button("Quick Switcher...") { appState.toggleQuickSwitcher() }
                    .keyboardShortcut("k", modifiers: .command)

                Button("Unstaged Changes") { appState.toggleUnstagedPopover() }
                    .keyboardShortcut("d", modifiers: [.command, .shift])

                Divider()

                Button("Previous Workspace") { appState.selectWorkspace(offset: -1) }
                    .keyboardShortcut(.upArrow, modifiers: [.control, .shift])

                Button("Next Workspace") { appState.selectWorkspace(offset: 1) }
                    .keyboardShortcut(.downArrow, modifiers: [.control, .shift])

                Divider()

                ForEach(1...9, id: \.self) { index in
                    Button("Select Workspace \(index)") {
                        appState.selectWorkspace(at: index)
                    }
                    .keyboardShortcut(
                        KeyEquivalent(Character("\(index)")), modifiers: [.control, .shift]
                    )
                }
            }

            CommandMenu("Tabs") {
                Button("Previous Tab") {
                    appState.selectTabInActiveWorkspace(offset: -1)
                }
                .keyboardShortcut(.leftArrow, modifiers: [.control, .shift])

                Button("Next Tab") {
                    appState.selectTabInActiveWorkspace(offset: 1)
                }
                .keyboardShortcut(.rightArrow, modifiers: [.control, .shift])

                Divider()

                ForEach(1...9, id: \.self) { index in
                    Button("Select Tab \(index)") {
                        appState.selectTabInActiveWorkspace(at: index)
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(index)")), modifiers: .command)
                }
            }
        }

        Settings {
            SettingsView(
                appState: appState,
                onEnableNotifications: { notificationCoordinator.requestAuthorizationIfNeeded() }
            )
        }
    }

    private func handleCloseShortcut() {
        if let keyWindow = NSApp.keyWindow,
            keyWindow.identifier?.rawValue.contains("Settings") == true
                || keyWindow.title == "Settings"
        {
            keyWindow.performClose(nil)
            return
        }
        appState.closeActiveTab()
    }
}
