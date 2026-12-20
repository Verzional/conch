import CoreGraphics
import Foundation
import GhosttyTerminal
import Testing

@testable import Conch

@MainActor
struct TerminalPaneTreeTests {
    @Test func splitHorizontalVerticalAndNestedPreservesOrder() {
        let paneA = TerminalPane()
        let paneB = TerminalPane()
        let paneC = TerminalPane()

        let root = TerminalSplitNode.leaf(paneA)
        let horizontal = root.splitting(paneID: paneA.id, axis: .horizontal, newPane: paneB)
        #expect(horizontal.allPanes.map(\.id) == [paneA.id, paneB.id])
        #expect(horizontal.pane(id: paneA.id) === paneA)
        #expect(horizontal.pane(id: paneB.id) === paneB)

        let nested = horizontal.splitting(
            paneID: paneB.id, axis: .vertical, newPane: paneC, ratio: 0.4
        )
        #expect(nested.allPanes.map(\.id) == [paneA.id, paneB.id, paneC.id])
        #expect(nested.pane(id: paneC.id) === paneC)
        #expect(nested.pane(id: UUID()) == nil)
    }

    @Test func ratioClampingOnSplitAndUpdate() {
        let paneA = TerminalPane()
        let paneB = TerminalPane()

        let split = TerminalSplitNode.leaf(paneA).splitting(
            paneID: paneA.id, axis: .horizontal, newPane: paneB, ratio: 0.02
        )
        guard case .split(let splitID, _, let initialRatio, _, _) = split else {
            Issue.record("Expected split node")
            return
        }
        #expect(initialRatio == TerminalSplitNode.minRatio)

        let updatedHigh = split.updatingRatio(splitID: splitID, ratio: 0.99)
        guard case .split(_, _, let highRatio, _, _) = updatedHigh else {
            Issue.record("Expected split node")
            return
        }
        #expect(highRatio == TerminalSplitNode.maxRatio)

        let updatedMid = split.updatingRatio(splitID: splitID, ratio: 0.62)
        guard case .split(_, _, let midRatio, _, _) = updatedMid else {
            Issue.record("Expected split node")
            return
        }
        #expect(midRatio == 0.62)
    }

    @Test func removingPaneCollapsesParentSplitIntoSurvivingSibling() {
        let paneA = TerminalPane()
        let paneB = TerminalPane()
        let paneC = TerminalPane()

        let leafOnly = TerminalSplitNode.leaf(paneA)
        #expect(leafOnly.removing(paneID: paneA.id) == nil)
        #expect(leafOnly.removing(paneID: UUID())?.allPanes.map(\.id) == [paneA.id])

        let tree =
            leafOnly
            .splitting(paneID: paneA.id, axis: .horizontal, newPane: paneB)
            .splitting(paneID: paneB.id, axis: .vertical, newPane: paneC)

        // Removing paneB collapses the nested vertical split into paneC.
        let afterRemovingB = tree.removing(paneID: paneB.id)
        #expect(afterRemovingB?.allPanes.map(\.id) == [paneA.id, paneC.id])
        if case .split(_, let axis, _, let first, let second) = afterRemovingB {
            #expect(axis == .horizontal)
            #expect(first.id == paneA.id)
            #expect(second.id == paneC.id)
        } else {
            Issue.record("Expected top-level horizontal split after collapsing inner split")
        }

        // Removing paneA collapses the remaining split into a single leaf (paneC).
        let afterRemovingA = afterRemovingB?.removing(paneID: paneA.id)
        if case .leaf(let surviving) = afterRemovingA {
            #expect(surviving.id == paneC.id)
        } else {
            Issue.record("Expected single surviving leaf")
        }
    }

    @Test func adjacentPaneIDCyclesInOrderWithWrapping() {
        let paneA = TerminalPane()
        let paneB = TerminalPane()
        let paneC = TerminalPane()

        let tree = TerminalSplitNode.leaf(paneA)
            .splitting(paneID: paneA.id, axis: .horizontal, newPane: paneB)
            .splitting(paneID: paneB.id, axis: .vertical, newPane: paneC)

        #expect(tree.adjacentPaneID(from: paneA.id, offset: 1) == paneB.id)
        #expect(tree.adjacentPaneID(from: paneB.id, offset: 1) == paneC.id)
        #expect(tree.adjacentPaneID(from: paneC.id, offset: 1) == paneA.id)
        #expect(tree.adjacentPaneID(from: paneA.id, offset: -1) == paneC.id)
        #expect(tree.adjacentPaneID(from: UUID(), offset: 1) == nil)
    }

    @Test func neighborPaneIDNavigatesGeometricallyInNestedSplits() {
        // Layout:
        // +-------+-------+
        // |       |   B   |
        // |   A   +-------+
        // |       |   C   |
        // +-------+-------+
        let paneA = TerminalPane()
        let paneB = TerminalPane()
        let paneC = TerminalPane()

        let tree = TerminalSplitNode.leaf(paneA)
            .splitting(paneID: paneA.id, axis: .horizontal, newPane: paneB, ratio: 0.5)
            .splitting(paneID: paneB.id, axis: .vertical, newPane: paneC, ratio: 0.5)

        #expect(tree.neighborPaneID(from: paneA.id, direction: .left) == nil)
        #expect(tree.neighborPaneID(from: paneA.id, direction: .up) == nil)
        #expect(tree.neighborPaneID(from: paneA.id, direction: .down) == nil)
        #expect(tree.neighborPaneID(from: paneA.id, direction: .right) == paneB.id)

        #expect(tree.neighborPaneID(from: paneB.id, direction: .left) == paneA.id)
        #expect(tree.neighborPaneID(from: paneB.id, direction: .down) == paneC.id)
        #expect(tree.neighborPaneID(from: paneB.id, direction: .up) == nil)
        #expect(tree.neighborPaneID(from: paneB.id, direction: .right) == nil)

        #expect(tree.neighborPaneID(from: paneC.id, direction: .left) == paneA.id)
        #expect(tree.neighborPaneID(from: paneC.id, direction: .up) == paneB.id)
        #expect(tree.neighborPaneID(from: paneC.id, direction: .down) == nil)
        #expect(tree.neighborPaneID(from: paneC.id, direction: .right) == nil)
    }

    @Test func persistedSplitNodeJSONRoundTripAndTreeConversion() throws {
        let paneA = TerminalPane(lastWorkingDirectory: URL(fileURLWithPath: "/tmp/a"))
        let paneB = TerminalPane(lastWorkingDirectory: URL(fileURLWithPath: "/tmp/b"))
        let paneC = TerminalPane(lastWorkingDirectory: nil)

        let tree = TerminalSplitNode.leaf(paneA)
            .splitting(paneID: paneA.id, axis: .horizontal, newPane: paneB, ratio: 0.4)
            .splitting(paneID: paneB.id, axis: .vertical, newPane: paneC, ratio: 0.65)

        let persisted = tree.toPersisted()
        let encoded = try JSONEncoder().encode(persisted)
        let decoded = try JSONDecoder().decode(PersistedSplitNode.self, from: encoded)
        #expect(decoded == persisted)

        let scrollbacks: [UUID: String] = [
            paneA.id: "scrollback-a",
            paneC.id: "scrollback-c",
        ]
        let restored = TerminalSplitNode.fromPersisted(
            decoded, kind: .shell, paneScrollbacks: scrollbacks
        )
        #expect(restored.allPanes.map(\.id) == [paneA.id, paneB.id, paneC.id])
        #expect(restored.pane(id: paneA.id)?.lastWorkingDirectory?.path == "/tmp/a")
        #expect(restored.pane(id: paneA.id)?.restoredScrollback == "scrollback-a")
        #expect(restored.pane(id: paneB.id)?.lastWorkingDirectory?.path == "/tmp/b")
        #expect(restored.pane(id: paneB.id)?.restoredScrollback == nil)
        #expect(restored.pane(id: paneC.id)?.restoredScrollback == "scrollback-c")
    }

    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-split-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func appStateSplitInheritsCWDConfiguresSurfaceAndPersistsAcrossRelaunch() async throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let workspaceDir = tempDir.appendingPathComponent("repo", isDirectory: true)
        let subDir = workspaceDir.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

        let dbURL = tempDir.appendingPathComponent("session.sqlite")
        let configURL = tempDir.appendingPathComponent("config.toml")
        let suiteName = "conch.test.split.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let appState = AppState(
            userDefaults: defaults,
            configURL: configURL,
            dockedModeFileURL: nil,
            databaseURL: dbURL,
            loadPersistedWorkspaces: false,
            startWatchingWorkspaces: false,
            persistsSession: true,
            initialConfig: .default,
            initialWorkspaceURL: workspaceDir
        )

        let workspace = try #require(appState.activeWorkspace)
        let tab = try #require(workspace.activeTab)
        let firstPane = tab.focusedPane
        appState.updatePaneWorkingDirectory(subDir, for: firstPane, in: workspace)

        appState.openTerminalSearch()
        #expect(appState.isTerminalSearchOpen)

        appState.splitFocusedPane(axis: .horizontal)
        #expect(!appState.isTerminalSearchOpen)
        #expect(tab.isSplit)
        #expect(tab.allPanes.count == 2)

        let secondPane = tab.focusedPane
        #expect(secondPane.id != firstPane.id)
        #expect(secondPane.lastWorkingDirectory?.standardizedFileURL == subDir.standardizedFileURL)
        #expect(secondPane.hasConfiguredSurface)
        #expect(secondPane.terminalState.isSurfaceVisible)

        guard case .split(let splitID, let axis, _, _, _) = tab.rootNode else {
            Issue.record("Expected split root node")
            return
        }
        #expect(axis == .horizontal)

        appState.updateSplitRatio(splitID: splitID, ratio: 0.99, in: tab, persist: true)
        if case .split(_, _, let updatedRatio, _, _) = tab.rootNode {
            #expect(updatedRatio == TerminalSplitNode.maxRatio)
        } else {
            Issue.record("Expected split root node after ratio update")
        }

        await appState.flushPersistence()

        let relaunched = AppState(
            userDefaults: defaults,
            configURL: configURL,
            dockedModeFileURL: nil,
            databaseURL: dbURL,
            loadPersistedWorkspaces: true,
            startWatchingWorkspaces: false,
            persistsSession: true,
            initialConfig: .default
        )

        let restoredTab = try #require(relaunched.activeWorkspace?.activeTab)
        #expect(restoredTab.isSplit)
        #expect(restoredTab.allPanes.map(\.id) == [firstPane.id, secondPane.id])
        #expect(restoredTab.focusedPaneID == secondPane.id)
        if case .split(_, let restoredAxis, let restoredRatio, _, _) = restoredTab.rootNode {
            #expect(restoredAxis == .horizontal)
            #expect(abs(restoredRatio - TerminalSplitNode.maxRatio) < 1e-6)
        } else {
            Issue.record("Expected restored split node")
        }
    }

    @Test func appStateFocusNavigationAndCloseFocusedPaneBehavior() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("session.sqlite")
        let configURL = tempDir.appendingPathComponent("config.toml")
        let suiteName = "conch.test.split.nav.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let appState = AppState(
            userDefaults: defaults,
            configURL: configURL,
            dockedModeFileURL: nil,
            databaseURL: dbURL,
            loadPersistedWorkspaces: false,
            startWatchingWorkspaces: false,
            persistsSession: false,
            initialConfig: .default,
            initialWorkspaceURL: tempDir
        )

        let workspace = try #require(appState.activeWorkspace)
        let firstTab = try #require(workspace.activeTab)
        let secondTab = appState.addTab(to: workspace, name: "Second")
        #expect(workspace.tabs.count == 2)
        #expect(workspace.activeTab?.id == secondTab.id)

        let paneA = secondTab.focusedPane
        appState.splitFocusedPane(axis: .horizontal)
        let paneB = secondTab.focusedPane
        appState.splitFocusedPane(axis: .vertical)
        let paneC = secondTab.focusedPane
        #expect(secondTab.allPanes.map(\.id) == [paneA.id, paneB.id, paneC.id])

        // Directional navigation closes search and moves geometrically.
        appState.openTerminalSearch()
        appState.focusPane(direction: .up)
        #expect(!appState.isTerminalSearchOpen)
        #expect(secondTab.focusedPaneID == paneB.id)

        appState.focusPane(direction: .left)
        #expect(secondTab.focusedPaneID == paneA.id)

        // Adjacent cycling wraps in order.
        appState.openTerminalSearch()
        appState.focusAdjacentPane(offset: -1)
        #expect(!appState.isTerminalSearchOpen)
        #expect(secondTab.focusedPaneID == paneC.id)

        appState.focusAdjacentPane(offset: 1)
        #expect(secondTab.focusedPaneID == paneA.id)

        // Closing focused pane removes only that pane while keeping the tab open.
        appState.closeFocusedPane()
        #expect(workspace.tabs.count == 2)
        #expect(secondTab.allPanes.map(\.id) == [paneB.id, paneC.id])
        #expect(secondTab.focusedPaneID == paneC.id)

        appState.closeFocusedPane()
        #expect(workspace.tabs.count == 2)
        #expect(!secondTab.isSplit)
        #expect(secondTab.allPanes.map(\.id) == [paneB.id])
        #expect(secondTab.focusedPaneID == paneB.id)

        // Closing when only 1 pane remains closes the tab.
        appState.closeFocusedPane()
        #expect(workspace.tabs.count == 1)
        #expect(workspace.activeTab?.id == firstTab.id)
    }
}
