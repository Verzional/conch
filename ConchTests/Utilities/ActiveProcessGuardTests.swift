import AppKit
import Foundation
import Testing

@testable import Conch

@MainActor
struct ActiveProcessGuardTests {
    private func makeTempDirectory() throws -> URL {
        try TestFixtures.makeTempDirectory(prefix: "conch-guard-tests")
    }

    private func makeCoordinator(root: URL, defaults: UserDefaults) -> AppWindowCoordinator {
        AppWindowCoordinator(
            userDefaults: defaults,
            configURL: root.appendingPathComponent("config.toml"),
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            startWatchingWorkspaces: false
        )
    }

    @Test func promptCopyCoversAllFiveScopesSingularAndPlural() {
        let panePrompt = ActiveProcessGuard.prompt(for: .pane(tabName: "Server"))
        #expect(panePrompt.title == "Close split in \"Server\"?")
        #expect(panePrompt.message.contains("process is still running"))
        #expect(panePrompt.confirmButtonTitle == "Close")

        let tabSingle = ActiveProcessGuard.prompt(for: .tab(tabName: "Agent", activePaneCount: 1))
        #expect(tabSingle.title == "Close \"Agent\"?")
        #expect(tabSingle.message.contains("A process is still running"))
        #expect(tabSingle.confirmButtonTitle == "Close")

        let tabPlural = ActiveProcessGuard.prompt(for: .tab(tabName: "Agent", activePaneCount: 3))
        #expect(tabPlural.title == "Close \"Agent\"?")
        #expect(tabPlural.message.contains("3 processes are still running"))
        #expect(tabPlural.confirmButtonTitle == "Close")

        let wsSingle = ActiveProcessGuard.prompt(
            for: .workspace(workspaceName: "Conch", activeTabCount: 1)
        )
        #expect(wsSingle.title == "Remove \"Conch\"?")
        #expect(wsSingle.message.contains("A tab in this workspace"))
        #expect(wsSingle.confirmButtonTitle == "Remove")

        let wsPlural = ActiveProcessGuard.prompt(
            for: .workspace(workspaceName: "Conch", activeTabCount: 2)
        )
        #expect(wsPlural.title == "Remove \"Conch\"?")
        #expect(wsPlural.message.contains("2 tabs in this workspace"))
        #expect(wsPlural.confirmButtonTitle == "Remove")

        let windowSingle = ActiveProcessGuard.prompt(for: .window(activeProcessCount: 1))
        #expect(windowSingle.title == "Close this window?")
        #expect(windowSingle.message.contains("A process is still running"))
        #expect(windowSingle.confirmButtonTitle == "Close")

        let windowPlural = ActiveProcessGuard.prompt(for: .window(activeProcessCount: 4))
        #expect(windowPlural.message.contains("4 processes are still running"))
        #expect(windowPlural.confirmButtonTitle == "Close")

        let appSingle = ActiveProcessGuard.prompt(
            for: .application(activeProcessCount: 1, windowCount: 1)
        )
        #expect(appSingle.title == "Quit Conch?")
        #expect(appSingle.message.contains("A process is still running"))
        #expect(appSingle.confirmButtonTitle == "Quit")

        let appMultiSingleWindow = ActiveProcessGuard.prompt(
            for: .application(activeProcessCount: 2, windowCount: 1)
        )
        #expect(appMultiSingleWindow.message.contains("2 processes are still running."))
        #expect(!appMultiSingleWindow.message.contains("across"))

        let appMultiWindow = ActiveProcessGuard.prompt(
            for: .application(activeProcessCount: 5, windowCount: 2)
        )
        #expect(appMultiWindow.message.contains("5 processes are still running across 2 windows"))
        #expect(appMultiWindow.confirmButtonTitle == "Quit")
    }

    @Test func coordinatorCountsActiveProcessesAcrossSingleSplitAndMultiWindowSessions() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(
            prefix: "com.conch.tests.guard"
        )
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let wsURL = root.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: wsURL, withIntermediateDirectories: true)

        let coordinator = makeCoordinator(root: root, defaults: defaults)
        let primary = coordinator.makeWindowState(windowID: UUID())
        let secondary = coordinator.makeWindowState(windowID: UUID())

        // Fresh idle tabs report zero active processes.
        #expect(coordinator.activeProcessCount() == 0)

        let workspace = primary.addWorkspace(url: wsURL)
        let splitTab = try #require(workspace.activeTab)
        primary.splitFocusedPane(axis: .horizontal)
        primary.splitFocusedPane(axis: .vertical)
        #expect(splitTab.allPanes.count == 3)

        // 1 busy pane among 3 splits.
        splitTab.allPanes[1].isCommandRunning = true
        #expect(splitTab.hasActiveProcess == true)
        #expect(splitTab.activeProcessCount == 1)
        #expect(coordinator.activeProcessCount() == 1)

        // A second pane busy via `needsConfirmClose` callback (e.g. mouse-captured TUI).
        splitTab.allPanes[2].needsConfirmClose = { true }
        #expect(splitTab.activeProcessCount == 2)
        #expect(coordinator.activeProcessCount() == 2)

        // Secondary scratch window busy pane adds to total across windows.
        let secondaryTab = try #require(secondary.activeWorkspace?.activeTab)
        secondaryTab.focusedPane.isCommandRunning = true
        #expect(coordinator.activeProcessCount() == 3)

        // Clearing active states returns to 0 with no false positives.
        splitTab.allPanes[1].isCommandRunning = false
        splitTab.allPanes[2].needsConfirmClose = { false }
        secondaryTab.focusedPane.isCommandRunning = false
        #expect(coordinator.activeProcessCount() == 0)
    }

    @Test func guardedCloseHelpersSkipPromptWhenIdleAndDeferUntilConfirmedWhenBusy() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(
            prefix: "com.conch.tests.guard"
        )
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let wsURL = root.appendingPathComponent("proj", isDirectory: true)
        try FileManager.default.createDirectory(at: wsURL, withIntermediateDirectories: true)

        let coordinator = makeCoordinator(root: root, defaults: defaults)
        let appState = coordinator.makeWindowState(windowID: UUID())
        let workspace = appState.addWorkspace(url: wsURL)
        let tab2 = appState.addTab(to: workspace, name: "Server")
        appState.splitFocusedPane(axis: .horizontal)
        #expect(tab2.allPanes.count == 2)

        var promptedScopes: [CloseGuardScope] = []
        var pendingConfirm: (() -> Void)?
        coordinator.confirmCloseHandler = { scope, _, onConfirm, _ in
            promptedScopes.append(scope)
            pendingConfirm = onConfirm
        }

        // Busy focused split prompts and waits for confirmation.
        tab2.focusedPane.isCommandRunning = true
        coordinator.requestCloseFocusedPane(in: appState)
        #expect(promptedScopes == [.pane(tabName: "Server")])
        #expect(tab2.allPanes.count == 2)
        pendingConfirm?()
        #expect(tab2.allPanes.count == 1)

        // Busy tab prompts and waits for confirmation.
        tab2.focusedPane.isCommandRunning = true
        coordinator.requestCloseTab(id: tab2.id, in: workspace, appState: appState)
        #expect(promptedScopes.last == .tab(tabName: "Server", activePaneCount: 1))
        #expect(workspace.tabs.count == 2)
        pendingConfirm?()
        #expect(workspace.tabs.count == 1)

        // Idle workspace removes immediately without prompting.
        let promptCountBeforeIdleRemove = promptedScopes.count
        coordinator.requestRemoveWorkspace(id: workspace.id, in: appState)
        #expect(promptedScopes.count == promptCountBeforeIdleRemove)
        #expect(!appState.workspaces.contains(where: { $0.id == workspace.id }))
    }

    @Test func busyWorkspaceRemovePromptsCancelsSafelyAndRemovesOnlyOnConfirm() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(
            prefix: "com.conch.tests.guard"
        )
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let wsURL = root.appendingPathComponent("busy-repo", isDirectory: true)
        try FileManager.default.createDirectory(at: wsURL, withIntermediateDirectories: true)

        let coordinator = makeCoordinator(root: root, defaults: defaults)
        let appState = coordinator.makeWindowState(windowID: UUID())
        let workspace = appState.addWorkspace(url: wsURL)
        let tab1 = try #require(workspace.tabs.first)
        let tab2 = appState.addTab(to: workspace, name: "Server")

        var promptedScopes: [CloseGuardScope] = []
        var pendingConfirm: (() -> Void)?
        var pendingCancel: (() -> Void)?
        coordinator.confirmCloseHandler = { scope, _, onConfirm, onCancel in
            promptedScopes.append(scope)
            pendingConfirm = onConfirm
            pendingCancel = onCancel
        }

        // Single busy tab prompts with activeTabCount == 1; cancel keeps workspace open.
        tab1.focusedPane.isCommandRunning = true
        coordinator.requestRemoveWorkspace(id: workspace.id, in: appState)
        #expect(promptedScopes == [.workspace(workspaceName: workspace.name, activeTabCount: 1)])
        #expect(appState.workspaces.contains(where: { $0.id == workspace.id }))
        pendingCancel?()
        #expect(appState.workspaces.contains(where: { $0.id == workspace.id }))

        // Multi-tab busy case prompts with activeTabCount == 2 and removes only on confirm.
        tab2.focusedPane.isCommandRunning = true
        coordinator.requestRemoveWorkspace(id: workspace.id, in: appState)
        #expect(
            promptedScopes.last == .workspace(workspaceName: workspace.name, activeTabCount: 2)
        )
        #expect(appState.workspaces.contains(where: { $0.id == workspace.id }))
        pendingConfirm?()
        #expect(!appState.workspaces.contains(where: { $0.id == workspace.id }))
    }

    @Test func windowCloseDelegateProxyForwardsUnrelatedMethodsAndRestoresOriginalDelegate() {
        final class RecordingDelegate: NSObject, NSWindowDelegate {
            var didResizeCount = 0
            var shouldCloseResult = true

            func windowDidResize(_ notification: Notification) {
                didResizeCount += 1
            }

            func windowShouldClose(_ sender: NSWindow) -> Bool {
                shouldCloseResult
            }
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let original = RecordingDelegate()
        window.delegate = original

        @MainActor
        final class ClosePolicyBox {
            var allowClose = true
        }
        let policyBox = ClosePolicyBox()
        let proxy = WindowCloseDelegateProxy()
        proxy.onShouldClose = { _ in policyBox.allowClose }
        proxy.install(on: window)

        #expect(window.delegate === proxy)
        #expect(proxy.originalDelegate === original)

        // Installing again on the same window does not double-wrap.
        proxy.install(on: window)
        #expect(proxy.originalDelegate === original)

        // Unrelated delegate methods forward cleanly to originalDelegate.
        #expect(proxy.responds(to: #selector(NSWindowDelegate.windowDidResize(_:))))
        let target = proxy.forwardingTarget(for: #selector(NSWindowDelegate.windowDidResize(_:)))
        #expect((target as AnyObject?) === original)
        (target as? NSWindowDelegate)?.windowDidResize?(
            Notification(name: NSWindow.didResizeNotification, object: window)
        )
        #expect(original.didResizeCount == 1)

        // When no active process is running, close is allowed.
        #expect(proxy.windowShouldClose(window) == true)

        // When guard blocks close, windowShouldClose returns false.
        policyBox.allowClose = false
        #expect(proxy.windowShouldClose(window) == false)

        // Uninstalling restores the original delegate cleanly.
        proxy.uninstall()
        #expect(window.delegate === original)
    }
}
