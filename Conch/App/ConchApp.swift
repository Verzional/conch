import AppKit
import Sparkle
import SwiftUI

nonisolated enum ConchRuntimeEnvironment {
    static func isRunningUnitTests(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        guard let configPath = environment["XCTestConfigurationFilePath"] else {
            return false
        }
        return !configPath.isEmpty
    }
}

@MainActor
private final class ConchUpdater {
    private let controller: SPUStandardUpdaterController?

    init(isRunningUnitTests: Bool = ConchRuntimeEnvironment.isRunningUnitTests()) {
        if isRunningUnitTests {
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
    var onShouldTerminate: ((NSApplication) -> NSApplication.TerminateReply)?
    var onWillTerminate: (() -> Void)?
    var onDidBecomeActive: (() -> Void)?
    var onDidResignActive: (() -> Void)?
    var onOpenExternalFolders: (([URL]) -> Void)?
    var onIncreaseFontSize: (() -> Void)?
    private var pendingColdLaunchURLs: [URL] = []
    private nonisolated(unsafe) var fontZoomKeyMonitor: Any?

    deinit {
        if let fontZoomKeyMonitor {
            NSEvent.removeMonitor(fontZoomKeyMonitor)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !ConchRuntimeEnvironment.isRunningUnitTests() else { return }
        NSWindow.allowsAutomaticWindowTabbing = false
        NSApp.servicesProvider = self
        installUnshiftedFontZoomMonitorIfNeeded()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        enqueueOrForwardExternalFolders(urls)
    }

    @objc func openInConch(
        _ pboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        let folders = ExternalFolderResolver.directoryURLs(from: pboard)
        enqueueOrForwardExternalFolders(folders)
    }

    func bindExternalFolderHandler(_ handler: @escaping ([URL]) -> Void) {
        onOpenExternalFolders = handler
        guard !pendingColdLaunchURLs.isEmpty else { return }
        let queued = pendingColdLaunchURLs
        pendingColdLaunchURLs.removeAll()
        handler(queued)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        onShouldTerminate?(sender) ?? .terminateNow
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard !ConchRuntimeEnvironment.isRunningUnitTests() else { return }
        onDidBecomeActive?()
    }

    func applicationDidResignActive(_ notification: Notification) {
        guard !ConchRuntimeEnvironment.isRunningUnitTests() else { return }
        onDidResignActive?()
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard !ConchRuntimeEnvironment.isRunningUnitTests() else { return }
        if let fontZoomKeyMonitor {
            NSEvent.removeMonitor(fontZoomKeyMonitor)
            self.fontZoomKeyMonitor = nil
        }
        onWillTerminate?()
        ConchShellIntegration.cleanupStagedScrollbacks()
        ConchShellIntegration.cleanupTemporaryFileStaging()
    }

    /// Handles unshifted `⌘=` (`charactersIgnoringModifiers: "="`, `.command`) alongside the
    /// View menu's `⌘+` item so both unshifted `⌘=` and shifted `⌘⇧=` / numpad `⌘+` zoom
    /// without triggering `NSBeep()`.
    private func installUnshiftedFontZoomMonitorIfNeeded() {
        guard fontZoomKeyMonitor == nil else { return }
        fontZoomKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
            [weak self] event in
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let self,
                    NSApp.modalWindow == nil,
                    Self.isUnshiftedIncreaseFontSizeEvent(event)
                else {
                    return false
                }
                self.onIncreaseFontSize?()
                return true
            }
            return consumed ? nil : event
        }
    }

    nonisolated static func isUnshiftedIncreaseFontSizeEvent(_ event: NSEvent) -> Bool {
        let relevant: NSEvent.ModifierFlags = [.command, .option, .shift, .control]
        guard event.modifierFlags.intersection(relevant) == [.command] else {
            return false
        }
        return event.charactersIgnoringModifiers == "="
    }

    private func enqueueOrForwardExternalFolders(_ urls: [URL]) {
        let folders = ExternalFolderResolver.filterDirectories(urls)
        guard !folders.isEmpty else { return }
        if let onOpenExternalFolders {
            onOpenExternalFolders(folders)
        } else {
            for folder in folders where !pendingColdLaunchURLs.contains(where: { $0.path == folder.path }) {
                pendingColdLaunchURLs.append(folder)
            }
        }
        NSApp?.activate(ignoringOtherApps: true)
    }
}

@main
enum ConchEntryPoint {
    static func main() {
        if ConchRuntimeEnvironment.isRunningUnitTests() {
            ProcessLimits.raiseFileDescriptorLimit()
            ConchTestHostApp.main()
        } else {
            ConchApp.main()
        }
    }
}

struct ConchTestHostApp: App {
    var body: some Scene {
        WindowGroup {
            EmptyView()
        }
    }
}

struct ConchApp: App {
    @NSApplicationDelegateAdaptor(ConchAppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @State private var coordinator: AppWindowCoordinator
    @State private var updater: ConchUpdater

    init() {
        ProcessLimits.raiseFileDescriptorLimit()
        ConchShellIntegration.cleanupTemporaryFileStaging()
        ConchShellIntegration.cleanupStagedScrollbacks()
        _coordinator = State(initialValue: AppWindowCoordinator())
        _updater = State(initialValue: ConchUpdater(isRunningUnitTests: false))
    }

    var body: some Scene {
        WindowGroup(id: "main") {
            ConchWindowRootView(coordinator: coordinator)
                .onAppear {
                    let coord = coordinator
                    appDelegate.onShouldTerminate = { [weak coord] app in
                        coord?.handleApplicationShouldTerminate(app) ?? .terminateNow
                    }
                    appDelegate.onWillTerminate = { [weak coord] in
                        coord?.handleApplicationWillTerminate()
                    }
                    appDelegate.onDidBecomeActive = { [weak coord] in
                        coord?.secureKeyboardEntry.handleDidBecomeActive()
                    }
                    appDelegate.onDidResignActive = { [weak coord] in
                        coord?.secureKeyboardEntry.handleDidResignActive()
                    }
                    if NSApp.isActive {
                        coord.secureKeyboardEntry.handleDidBecomeActive()
                    }
                    appDelegate.onIncreaseFontSize = { [weak coord] in
                        coord?.adjustFontSize(by: 1.0)
                    }
                    appDelegate.bindExternalFolderHandler { [weak coord] urls in
                        guard let coord else { return }
                        let hadNoWindows = coord.openWindowCount == 0
                        if coord.openExternalFolders(urls), hadNoWindows {
                            openWindow(id: "main")
                        }
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            ConchCommands(coordinator: coordinator, updater: updater)
        }

        Settings {
            SettingsView(
                coordinator: coordinator,
                onEnableNotifications: {
                    coordinator.notificationCoordinator.requestAuthorizationIfNeeded()
                }
            )
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .commandsRemoved()
    }
}

/// Lazily binds a single `AppState` per SwiftUI `WindowGroup` instance without allocating
/// or mutating `AppWindowCoordinator` during repeated SwiftUI `View.init` calls.
@MainActor
private final class WindowSessionSlot {
    let windowID = UUID()
    private var appState: AppState?

    func resolve(coordinator: AppWindowCoordinator) -> AppState {
        if let appState {
            return appState
        }
        let created = coordinator.makeWindowState(windowID: windowID)
        appState = created
        return created
    }
}

@MainActor
private struct ConchWindowRootView: View {
    let coordinator: AppWindowCoordinator
    @State private var slot = WindowSessionSlot()

    var body: some View {
        let appState = slot.resolve(coordinator: coordinator)
        ContentView(
            appState: appState,
            notificationCoordinator: coordinator.notificationCoordinator,
            hostWindowProvider: { [weak coordinator] in
                coordinator?.window(for: slot.windowID)
            },
            configWarnings: coordinator.visibleConfigWarnings,
            showDiagnosticsCopiedToast: coordinator.diagnosticsToastWindowID == slot.windowID,
            onRequestCloseTab: { [weak coordinator] tabID, workspace in
                coordinator?.requestCloseTab(id: tabID, in: workspace, appState: appState)
            },
            onRequestCloseFocusedPane: { [weak coordinator] in
                coordinator?.requestCloseFocusedPane(in: appState)
            },
            onRequestRemoveWorkspace: { [weak coordinator] workspaceID in
                coordinator?.requestRemoveWorkspace(id: workspaceID, in: appState)
            },
            onOpenConfigAtLine: { [weak coordinator] line in
                coordinator?.openConfigAtLine(line)
            },
            onDismissConfigWarnings: { [weak coordinator] in
                coordinator?.dismissConfigWarnings()
            }
        )
        .background(
            WindowLifecycleObserver(windowID: slot.windowID, coordinator: coordinator)
        )
        .focusedSceneValue(\.conchAppState, appState)
        .onDisappear {
            coordinator.handleWindowWillClose(windowID: slot.windowID)
        }
    }
}

@MainActor
private struct ConchCommands: Commands {
    let coordinator: AppWindowCoordinator
    let updater: ConchUpdater

    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @FocusedValue(\.conchAppState) private var focusedAppState

    private var activeAppState: AppState? {
        coordinator.activeAppState(focused: focusedAppState)
    }

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") {
                updater.checkForUpdates()
            }
        }

        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                openSettings()
            }
            .keyboardShortcut(",", modifiers: .command)

            Button("Reload Configuration") {
                coordinator.reloadConfigFromDisk()
            }
            .keyboardShortcut(",", modifiers: [.command, .shift])

            Divider()

            Toggle(
                "Secure Keyboard Entry",
                isOn: Binding(
                    get: { coordinator.secureKeyboardEntry.isEnabled },
                    set: { coordinator.secureKeyboardEntry.setEnabled($0) }
                )
            )
        }

        CommandGroup(replacing: .sidebar) {
            Button((activeAppState?.isSidebarVisible ?? true) ? "Hide Sidebar" : "Show Sidebar") {
                guard let appState = activeAppState else { return }
                let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                withAnimation(reduceMotion ? nil : ConchTheme.sidebarAnimation) {
                    appState.isSidebarVisible.toggle()
                }
            }
            .keyboardShortcut("b", modifiers: .command)

            Divider()

            Button("Increase Font Size") {
                coordinator.adjustFontSize(by: 1.0)
            }
            .keyboardShortcut("+", modifiers: .command)

            Button("Decrease Font Size") {
                coordinator.adjustFontSize(by: -1.0)
            }
            .keyboardShortcut("-", modifiers: .command)

            Button("Actual Size") {
                coordinator.resetFontSize()
            }
            .keyboardShortcut("0", modifiers: .command)
        }

        CommandGroup(replacing: .newItem) {
            Button("New Tab") { activeAppState?.newTabInActiveWorkspace() }
                .keyboardShortcut("t", modifiers: .command)

            Button("New Window") { openWindow(id: "main") }
                .keyboardShortcut("n", modifiers: .command)
        }

        CommandGroup(replacing: .saveItem) {
            Button((activeAppState?.activeWorkspace?.activeTab?.isSplit ?? false) ? "Close Split" : "Close Tab") {
                handleCloseShortcut()
            }
            .keyboardShortcut("w", modifiers: .command)

            Button("Close Window") { NSApp.keyWindow?.performClose(nil) }
                .keyboardShortcut("w", modifiers: [.command, .shift])
        }

        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Copy Last Command & Output") {
                activeAppState?.requestBlockCopy(mode: .all)
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])

            Button("Copy Last Command Output") {
                activeAppState?.requestBlockCopy(mode: .output)
            }

            Button("Copy Last Command") {
                activeAppState?.requestBlockCopy(mode: .command)
            }

            Divider()

            Button("Find…") {
                activeAppState?.openTerminalSearch()
            }
            .keyboardShortcut("f", modifiers: .command)

            Button("Find Next") {
                activeAppState?.findNextInTerminal()
            }
            .keyboardShortcut("g", modifiers: .command)

            Button("Find Previous") {
                activeAppState?.findPreviousInTerminal()
            }
            .keyboardShortcut("g", modifiers: [.command, .shift])

            Divider()

            Button("Clear Screen & Scrollback") {
                activeAppState?.requestClearScrollback()
            }
            .keyboardShortcut("k", modifiers: .command)
            .disabled(activeAppState?.activeWorkspace?.activeTab == nil)
        }

        CommandMenu("Workspaces") {
            Button("Add Workspace…") { activeAppState?.requestAddWorkspacePicker() }
                .keyboardShortcut("o", modifiers: .command)

            Button("Remove Workspace") {
                guard let appState = activeAppState,
                    let workspace = appState.activeWorkspace
                else { return }
                coordinator.requestRemoveWorkspace(id: workspace.id, in: appState)
            }
            .keyboardShortcut("w", modifiers: [.control, .shift])
            .disabled(activeAppState?.activeWorkspace == nil)

            Divider()

            Button("Quick Switcher...") { activeAppState?.toggleQuickSwitcher() }
                .keyboardShortcut("p", modifiers: .command)

            Button("Unstaged Changes") { activeAppState?.toggleUnstagedPopover() }
                .keyboardShortcut("u", modifiers: [.command, .shift])

            Divider()

            Button("Previous Workspace") { activeAppState?.selectWorkspace(offset: -1) }
                .keyboardShortcut(.upArrow, modifiers: [.control, .shift])

            Button("Next Workspace") { activeAppState?.selectWorkspace(offset: 1) }
                .keyboardShortcut(.downArrow, modifiers: [.control, .shift])

            Divider()

            ForEach(1...9, id: \.self) { index in
                Button("Select Workspace \(index)") {
                    activeAppState?.selectWorkspace(at: index)
                }
                .keyboardShortcut(
                    KeyEquivalent(Character("\(index)")), modifiers: [.control, .shift]
                )
            }
        }

        CommandMenu("Tabs") {
            let hasActiveTab = activeAppState?.activeWorkspace?.activeTab != nil
            let isSplitTab = activeAppState?.activeWorkspace?.activeTab?.isSplit == true

            Menu("Spawn Preset") {
                let presetNames = activeAppState?.config.orderedPresetNames ?? []
                ForEach(presetNames.isEmpty ? ["default"] : presetNames, id: \.self) { name in
                    Button(name == "default" ? "Default" : name) {
                        activeAppState?.spawnPresetFromMenu(named: name)
                    }
                }
            }
            .disabled(activeAppState?.activeWorkspace == nil)

            Divider()

            Button("Split Right") {
                activeAppState?.splitFocusedPane(axis: .horizontal)
            }
            .keyboardShortcut("d", modifiers: .command)
            .disabled(!hasActiveTab)

            Button("Split Down") {
                activeAppState?.splitFocusedPane(axis: .vertical)
            }
            .keyboardShortcut("d", modifiers: [.command, .shift])
            .disabled(!hasActiveTab)

            Divider()

            Button("Previous Split") {
                activeAppState?.focusAdjacentPane(offset: -1)
            }
            .keyboardShortcut("[", modifiers: .command)
            .disabled(!isSplitTab)

            Button("Next Split") {
                activeAppState?.focusAdjacentPane(offset: 1)
            }
            .keyboardShortcut("]", modifiers: .command)
            .disabled(!isSplitTab)

            Button("Focus Split Left") {
                activeAppState?.focusPane(direction: .left)
            }
            .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            .disabled(!isSplitTab)

            Button("Focus Split Right") {
                activeAppState?.focusPane(direction: .right)
            }
            .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            .disabled(!isSplitTab)

            Button("Focus Split Up") {
                activeAppState?.focusPane(direction: .up)
            }
            .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            .disabled(!isSplitTab)

            Button("Focus Split Down") {
                activeAppState?.focusPane(direction: .down)
            }
            .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            .disabled(!isSplitTab)

            Divider()

            let isZoomedSplit = activeAppState?.activeWorkspace?.activeTab?.isZoomed == true
            Button(isZoomedSplit ? "Unzoom Split" : "Zoom Split") {
                activeAppState?.toggleZoomFocusedPane()
            }
            .keyboardShortcut(.return, modifiers: [.command, .shift])
            .disabled(!isSplitTab)

            Button("Equalize Splits") {
                activeAppState?.equalizeSplitsInActiveTab()
            }
            .keyboardShortcut("=", modifiers: [.command, .control])
            .disabled(!isSplitTab)

            Divider()

            Button("Previous Tab") {
                activeAppState?.selectTabInActiveWorkspace(offset: -1)
            }
            .keyboardShortcut("[", modifiers: [.command, .shift])

            Button("Next Tab") {
                activeAppState?.selectTabInActiveWorkspace(offset: 1)
            }
            .keyboardShortcut("]", modifiers: [.command, .shift])

            Divider()

            ForEach(1...9, id: \.self) { index in
                Button("Select Tab \(index)") {
                    activeAppState?.selectTabInActiveWorkspace(at: index)
                }
                .keyboardShortcut(KeyEquivalent(Character("\(index)")), modifiers: .command)
            }
        }

        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") {
                activeAppState?.toggleShortcutCard()
            }
            .keyboardShortcut("/", modifiers: .command)

            Divider()

            Button("Copy Diagnostics") {
                coordinator.copyDiagnosticsToPasteboard(focusedAppState: focusedAppState)
            }

            Button("Report an Issue…") {
                if let url = URL(string: "https://github.com/Verzional/conch/issues/new") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    private func handleCloseShortcut() {
        if let keyWindow = NSApp.keyWindow, WindowClassifier.isSettingsWindow(keyWindow) {
            keyWindow.performClose(nil)
            return
        }

        guard let appState = activeAppState else {
            NSApp.keyWindow?.performClose(nil)
            return
        }

        let action = WindowCloseShortcutPolicy.resolveCommandW(
            persistsSession: appState.persistsSession,
            workspaceCount: appState.workspaces.count,
            activeWorkspaceTabCount: appState.activeWorkspace?.tabs.count ?? 0,
            activeTabPaneCount: appState.activeWorkspace?.activeTab?.allPanes.count ?? 0
        )
        switch action {
        case .closePane:
            coordinator.requestCloseFocusedPane(in: appState)
        case .closeTab:
            coordinator.requestCloseActiveTab(in: appState)
        case .closeWindow:
            (coordinator.window(for: appState) ?? NSApp.keyWindow)?.performClose(nil)
        case .keepOpen:
            break
        }
    }
}
