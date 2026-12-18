import CoreGraphics
import Foundation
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

        let tree = leafOnly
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
}
