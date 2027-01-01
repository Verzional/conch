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

    @Test func appStateSplitInheritsCWDConfiguresSurfaceAndPersistsAcrossRelaunch() async throws {
        let tempDir = try TestFixtures.makeTempDirectory(prefix: "conch-split-tests")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let workspaceDir = tempDir.appendingPathComponent("repo", isDirectory: true)
        let subDir = workspaceDir.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

        let dbURL = tempDir.appendingPathComponent("session.sqlite")
        let configURL = tempDir.appendingPathComponent("config.toml")
        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(
            prefix: "conch.test.split"
        )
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

    @Test func equalizingRatiosResetsNestedThreeAndFourPaneTreesPreservingStructure() {
        let paneA = TerminalPane()
        let paneB = TerminalPane()
        let paneC = TerminalPane()
        let paneD = TerminalPane()

        let threePane = TerminalSplitNode.leaf(paneA)
            .splitting(paneID: paneA.id, axis: .horizontal, newPane: paneB, ratio: 0.25)
            .splitting(paneID: paneB.id, axis: .vertical, newPane: paneC, ratio: 0.78)
        let fourPane = threePane.splitting(
            paneID: paneA.id, axis: .vertical, newPane: paneD, ratio: 0.31
        )

        func collectSplits(_ node: TerminalSplitNode) -> [(id: UUID, axis: SplitAxis, ratio: CGFloat)] {
            switch node {
            case .leaf:
                return []
            case .split(let id, let axis, let ratio, let first, let second):
                return [(id, axis, ratio)] + collectSplits(first) + collectSplits(second)
            }
        }

        let beforeThree = collectSplits(threePane)
        let equalizedThree = threePane.equalizingRatios()
        let afterThree = collectSplits(equalizedThree)
        #expect(equalizedThree.allPanes.map(\.id) == [paneA.id, paneB.id, paneC.id])
        #expect(beforeThree.map(\.id) == afterThree.map(\.id))
        #expect(beforeThree.map(\.axis) == afterThree.map(\.axis))
        #expect(afterThree.allSatisfy { abs($0.ratio - 0.5) < 1e-6 })

        let beforeFour = collectSplits(fourPane)
        let equalizedFour = fourPane.equalizingRatios()
        let afterFour = collectSplits(equalizedFour)
        #expect(equalizedFour.allPanes.map(\.id) == [paneA.id, paneD.id, paneB.id, paneC.id])
        #expect(beforeFour.map(\.id) == afterFour.map(\.id))
        #expect(beforeFour.map(\.axis) == afterFour.map(\.axis))
        #expect(afterFour.allSatisfy { abs($0.ratio - 0.5) < 1e-6 })
    }

    @Test func splitZoomToggleAutoUnzoomInvariantsAndEqualize() throws {
        let tempDir = try TestFixtures.makeTempDirectory(prefix: "conch-zoom-tests")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let workspaceDir = tempDir.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(prefix: "conch.test.zoom")
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let appState = AppState(
            userDefaults: defaults,
            configURL: tempDir.appendingPathComponent("config.toml"),
            dockedModeFileURL: nil,
            databaseURL: tempDir.appendingPathComponent("session.sqlite"),
            loadPersistedWorkspaces: false,
            startWatchingWorkspaces: false,
            persistsSession: false,
            initialConfig: .default,
            initialWorkspaceURL: workspaceDir
        )

        let workspace = try #require(appState.activeWorkspace)
        let tab = try #require(workspace.activeTab)
        let paneA = tab.focusedPane

        // Single-pane tab: toggleZoomFocusedPane is a no-op.
        appState.toggleZoomFocusedPane()
        #expect(tab.zoomedPaneID == nil)
        #expect(!tab.isZoomed)

        // Split tab: toggle zoom on and off.
        appState.splitFocusedPane(axis: .horizontal)
        let paneB = tab.focusedPane
        #expect(tab.isSplit)

        appState.toggleZoomFocusedPane()
        #expect(tab.zoomedPaneID == paneB.id)
        #expect(tab.isZoomed)

        appState.toggleZoomFocusedPane()
        #expect(tab.zoomedPaneID == nil)
        #expect(!tab.isZoomed)

        // Auto-unzoom on focusAdjacentPane.
        appState.toggleZoomFocusedPane()
        #expect(tab.isZoomed)
        appState.focusAdjacentPane(offset: -1)
        #expect(tab.focusedPaneID == paneA.id)
        #expect(tab.zoomedPaneID == nil)

        // Auto-unzoom on focusPane(direction:).
        appState.toggleZoomFocusedPane()
        #expect(tab.zoomedPaneID == paneA.id)
        appState.focusPane(direction: .right)
        #expect(tab.focusedPaneID == paneB.id)
        #expect(tab.zoomedPaneID == nil)

        // Auto-unzoom on focusPane(id:in:workspace:).
        appState.toggleZoomFocusedPane()
        #expect(tab.zoomedPaneID == paneB.id)
        appState.focusPane(id: paneA.id, in: tab, workspace: workspace)
        #expect(tab.focusedPaneID == paneA.id)
        #expect(tab.zoomedPaneID == nil)

        // Auto-unzoom on focusTab(..., paneID:).
        appState.toggleZoomFocusedPane()
        #expect(tab.zoomedPaneID == paneA.id)
        appState.focusTab(workspaceID: workspace.id, tabID: tab.id, paneID: paneB.id)
        #expect(tab.focusedPaneID == paneB.id)
        #expect(tab.zoomedPaneID == nil)

        // Auto-unzoom on splitFocusedPane.
        appState.toggleZoomFocusedPane()
        #expect(tab.zoomedPaneID == paneB.id)
        appState.splitFocusedPane(axis: .vertical)
        #expect(tab.allPanes.count == 3)
        #expect(tab.zoomedPaneID == nil)

        // Equalize resets custom ratios back to 0.5 and clears active split zoom.
        if case .split(let rootID, _, _, _, _) = tab.rootNode {
            appState.updateSplitRatio(splitID: rootID, ratio: 0.25, in: tab, persist: false)
        }
        appState.toggleZoomFocusedPane()
        #expect(tab.isZoomed)
        appState.equalizeSplitsInActiveTab()
        #expect(tab.zoomedPaneID == nil)
        #expect(!tab.isZoomed)
        if case .split(_, _, let rootRatio, _, _) = tab.rootNode {
            #expect(abs(rootRatio - 0.5) < 1e-6)
        } else {
            Issue.record("Expected split root node after equalize")
        }

        // Auto-unzoom on closeFocusedPane.
        appState.toggleZoomFocusedPane()
        #expect(tab.isZoomed)
        appState.closeFocusedPane()
        #expect(tab.allPanes.count == 2)
        #expect(tab.zoomedPaneID == nil)
    }

    @Test func clearScrollbackPersistsNilOnPrimaryAndSkipsScratchWindows() async throws {
        let tempDir = try TestFixtures.makeTempDirectory(prefix: "conch-clear-scrollback")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let workspaceDir = tempDir.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
        let dbURL = tempDir.appendingPathComponent("session.sqlite")
        let store = SQLiteSessionStore(databaseURL: dbURL)

        let workspace = Workspace(rootURL: workspaceDir)
        let tab = try #require(workspace.activeTab)
        let pane = tab.focusedPane
        pane.restoredScrollback = "old scrollback line"

        let snapshot = SessionSnapshot(
            workspaces: [
                PersistedWorkspaceSnapshot(
                    id: workspace.id,
                    path: workspace.rootURL.path,
                    sortOrder: 0,
                    activeTabID: tab.id,
                    tabs: [
                        PersistedTabSnapshot(
                            id: tab.id,
                            name: tab.name,
                            kind: tab.kind,
                            initialCommand: nil,
                            lastWorkingDirectory: workspace.rootURL.path,
                            sortOrder: 0,
                            splitLayout: tab.rootNode.toPersisted(),
                            focusedPaneID: pane.id
                        )
                    ]
                )
            ],
            activeWorkspaceID: workspace.id
        )
        store.saveSessionAndScrollbacksSync(
            snapshot: snapshot,
            paneScrollbacks: [pane.id: (tabID: tab.id, content: "persisted output")]
        )
        let beforeClear = await store.loadSnapshot()
        #expect(beforeClear.workspaces.first?.tabs.first?.paneScrollbacks[pane.id] == "persisted output")

        // Scratch window (`persistsSession == false`) must NOT write to SQLite.
        let scratchWrote = await TerminalLeafView.clearPersistedScrollback(
            for: pane,
            tabID: tab.id,
            sessionStore: store,
            persistsSession: false
        )
        #expect(!scratchWrote)
        #expect(pane.restoredScrollback == nil)
        #expect(pane.hasUserCommandActivity)
        let afterScratch = await store.loadSnapshot()
        #expect(afterScratch.workspaces.first?.tabs.first?.paneScrollbacks[pane.id] == "persisted output")

        // Primary window (`persistsSession == true`) deletes persisted scrollback and marks clean.
        let primaryWrote = await TerminalLeafView.clearPersistedScrollback(
            for: pane,
            tabID: tab.id,
            sessionStore: store,
            persistsSession: true
        )
        #expect(primaryWrote)
        #expect(!pane.hasPendingScrollbackCapture)
        let afterPrimary = await store.loadSnapshot()
        #expect(afterPrimary.workspaces.first?.tabs.first?.paneScrollbacks[pane.id] == nil)
    }

    @Test func appStateFocusNavigationAndCloseFocusedPaneBehavior() throws {
        let tempDir = try TestFixtures.makeTempDirectory(prefix: "conch-split-tests")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("session.sqlite")
        let configURL = tempDir.appendingPathComponent("config.toml")
        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(
            prefix: "conch.test.split.nav"
        )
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

    @Test func swappingPanesPreservesSplitIDsAxesRatiosAndExactIdentities() {
        let paneA = TerminalPane()
        let paneB = TerminalPane()
        let paneC = TerminalPane()

        let tree = TerminalSplitNode.leaf(paneA)
            .splitting(paneID: paneA.id, axis: .horizontal, newPane: paneB, ratio: 0.35)
            .splitting(paneID: paneB.id, axis: .vertical, newPane: paneC, ratio: 0.65)

        func collectSplitMetadata(_ node: TerminalSplitNode) -> [(UUID, SplitAxis, CGFloat)] {
            switch node {
            case .leaf:
                return []
            case .split(let id, let axis, let ratio, let first, let second):
                return [(id, axis, ratio)] + collectSplitMetadata(first) + collectSplitMetadata(second)
            }
        }

        let beforeMeta = collectSplitMetadata(tree)
        let swapped = tree.swapping(paneID: paneA.id, with: paneC.id)
        let afterMeta = collectSplitMetadata(swapped)

        #expect(swapped.allPanes.map(\.id) == [paneC.id, paneB.id, paneA.id])
        #expect(swapped.pane(id: paneA.id) === paneA)
        #expect(swapped.pane(id: paneB.id) === paneB)
        #expect(swapped.pane(id: paneC.id) === paneC)
        #expect(beforeMeta.map(\.0) == afterMeta.map(\.0))
        #expect(beforeMeta.map(\.1) == afterMeta.map(\.1))
        #expect(beforeMeta.map(\.2) == afterMeta.map(\.2))

        // No-op for self-swap or missing pane ID.
        let selfSwapped = tree.swapping(paneID: paneA.id, with: paneA.id)
        #expect(selfSwapped.allPanes.map(\.id) == [paneA.id, paneB.id, paneC.id])
        let missingSwapped = tree.swapping(paneID: paneA.id, with: UUID())
        #expect(missingSwapped.allPanes.map(\.id) == [paneA.id, paneB.id, paneC.id])
    }

    @Test func movingPaneWithinTreeAcrossAllFiveZonesAndNestedFourPaneTree() {
        let paneA = TerminalPane()
        let paneB = TerminalPane()
        let paneC = TerminalPane()
        let paneD = TerminalPane()

        let fourPane = TerminalSplitNode.leaf(paneA)
            .splitting(paneID: paneA.id, axis: .horizontal, newPane: paneB, ratio: 0.4)
            .splitting(paneID: paneB.id, axis: .vertical, newPane: paneC, ratio: 0.6)
            .splitting(paneID: paneA.id, axis: .vertical, newPane: paneD, ratio: 0.5)

        // Self-drop and missing pane ID are no-ops.
        #expect(
            fourPane.moving(paneID: paneA.id, onto: paneA.id, zone: .left).allPanes.map(\.id)
                == fourPane.allPanes.map(\.id)
        )
        #expect(
            fourPane.moving(paneID: UUID(), onto: paneB.id, zone: .right).allPanes.map(\.id)
                == fourPane.allPanes.map(\.id)
        )

        // Center zone swaps in place.
        let centered = fourPane.moving(paneID: paneD.id, onto: paneC.id, zone: .center)
        #expect(centered.allPanes.map(\.id) == [paneA.id, paneC.id, paneB.id, paneD.id])
        #expect(centered.pane(id: paneC.id) === paneC)
        #expect(centered.pane(id: paneD.id) === paneD)

        // Edge zones remove source cleanly and insert on the requested side at ratio 0.5.
        for zone in [PaneDropZone.left, .right, .top, .bottom] {
            let moved = fourPane.moving(paneID: paneD.id, onto: paneB.id, zone: zone)
            #expect(moved.allPanes.count == 4)
            #expect(moved.pane(id: paneD.id) === paneD)
            #expect(moved.pane(id: paneB.id) === paneB)

            let parentInfo = moved.parentSplitInfo(for: paneD.id)
            #expect(parentInfo?.siblingPaneID == paneB.id)
            #expect(parentInfo?.ratio == 0.5)
            switch zone {
            case .left:
                #expect(parentInfo?.axis == .horizontal)
                #expect(parentInfo?.isFirstChild == true)
            case .right:
                #expect(parentInfo?.axis == .horizontal)
                #expect(parentInfo?.isFirstChild == false)
            case .top:
                #expect(parentInfo?.axis == .vertical)
                #expect(parentInfo?.isFirstChild == true)
            case .bottom:
                #expect(parentInfo?.axis == .vertical)
                #expect(parentInfo?.isFirstChild == false)
            case .center:
                break
            }
        }
    }

    @Test func insertingExternalPaneAcrossAllZonesPreservesExactInstance() {
        let paneA = TerminalPane()
        let external = TerminalPane()
        let root = TerminalSplitNode.leaf(paneA)

        // Missing target is a no-op.
        let missing = root.inserting(pane: external, onto: UUID(), zone: .left)
        #expect(missing.allPanes.map(\.id) == [paneA.id])

        let leftTree = root.inserting(pane: external, onto: paneA.id, zone: .left)
        #expect(leftTree.allPanes.map(\.id) == [external.id, paneA.id])
        #expect(leftTree.pane(id: external.id) === external)
        if case .split(_, let axis, let ratio, _, _) = leftTree {
            #expect(axis == .horizontal)
            #expect(ratio == 0.5)
        } else {
            Issue.record("Expected horizontal split")
        }

        let rightTree = root.inserting(pane: external, onto: paneA.id, zone: .right)
        #expect(rightTree.allPanes.map(\.id) == [paneA.id, external.id])

        let topTree = root.inserting(pane: external, onto: paneA.id, zone: .top)
        #expect(topTree.allPanes.map(\.id) == [external.id, paneA.id])
        if case .split(_, let axis, _, _, _) = topTree {
            #expect(axis == .vertical)
        } else {
            Issue.record("Expected vertical split")
        }

        let bottomTree = root.inserting(pane: external, onto: paneA.id, zone: .bottom)
        #expect(bottomTree.allPanes.map(\.id) == [paneA.id, external.id])

        let centerTree = root.inserting(pane: external, onto: paneA.id, zone: .center)
        #expect(centerTree.allPanes.map(\.id) == [paneA.id, external.id])
    }
}
