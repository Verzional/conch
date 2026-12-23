import CoreGraphics
import Foundation
import Testing

@testable import Conch

@MainActor
struct TerminalSplitLayoutTests {
    @Test func singleLeafFillsContainerWithNoDividers() {
        let pane = TerminalPane()
        let size = CGSize(width: 960, height: 640)
        let result = TerminalSplitLayout.compute(node: .leaf(pane), in: size)

        #expect(result.dividers.isEmpty)
        #expect(result.paneFrames.count == 1)
        #expect(result.paneFrames[pane.id] == CGRect(origin: .zero, size: size))
    }

    @Test func horizontalAndVerticalSplitsPartitionExactlyAcrossFractionalSizes() throws {
        let paneA = TerminalPane()
        let paneB = TerminalPane()
        let size = CGSize(width: 801.5, height: 503.25)

        let horizontalTree = TerminalSplitNode.leaf(paneA).splitting(
            paneID: paneA.id, axis: .horizontal, newPane: paneB, ratio: 0.5
        )
        let horizontal = TerminalSplitLayout.compute(node: horizontalTree, in: size)
        let frameA = try #require(horizontal.paneFrames[paneA.id])
        let frameB = try #require(horizontal.paneFrames[paneB.id])
        let dividerH = try #require(horizontal.dividers.first)

        #expect(horizontal.dividers.count == 1)
        #expect(dividerH.axis == .horizontal)
        #expect(dividerH.lineFrame.width == TerminalSplitLayout.dividerVisualThickness)
        #expect(dividerH.lineFrame.height == size.height)
        #expect(dividerH.hitFrame.width == TerminalSplitLayout.dividerHitThickness)
        #expect(frameA.minX == 0)
        #expect(frameA.maxX == dividerH.lineFrame.minX)
        #expect(dividerH.lineFrame.maxX == frameB.minX)
        #expect(abs(frameB.maxX - size.width) < 1e-6)
        #expect(frameA.height == size.height)
        #expect(frameB.height == size.height)
        #expect(!frameA.intersects(frameB))

        let verticalTree = TerminalSplitNode.leaf(paneA).splitting(
            paneID: paneA.id, axis: .vertical, newPane: paneB, ratio: 0.4
        )
        let vertical = TerminalSplitLayout.compute(node: verticalTree, in: size)
        let topFrame = try #require(vertical.paneFrames[paneA.id])
        let bottomFrame = try #require(vertical.paneFrames[paneB.id])
        let dividerV = try #require(vertical.dividers.first)

        #expect(vertical.dividers.count == 1)
        #expect(dividerV.axis == .vertical)
        #expect(dividerV.lineFrame.height == TerminalSplitLayout.dividerVisualThickness)
        #expect(dividerV.lineFrame.width == size.width)
        #expect(dividerV.hitFrame.height == TerminalSplitLayout.dividerHitThickness)
        #expect(topFrame.minY == 0)
        #expect(topFrame.maxY == dividerV.lineFrame.minY)
        #expect(dividerV.lineFrame.maxY == bottomFrame.minY)
        #expect(abs(bottomFrame.maxY - size.height) < 1e-6)
        #expect(topFrame.width == size.width)
        #expect(bottomFrame.width == size.width)
        #expect(!topFrame.intersects(bottomFrame))
    }

    @Test func nestedThreeAndFourPaneSplitsSumToContainerWithNoOverlap() throws {
        let paneA = TerminalPane()
        let paneB = TerminalPane()
        let paneC = TerminalPane()
        let paneD = TerminalPane()
        let size = CGSize(width: 1000, height: 700)

        let threePane = TerminalSplitNode.leaf(paneA)
            .splitting(paneID: paneA.id, axis: .horizontal, newPane: paneB, ratio: 0.4)
            .splitting(paneID: paneB.id, axis: .vertical, newPane: paneC, ratio: 0.6)

        let threeLayout = TerminalSplitLayout.compute(node: threePane, in: size)
        #expect(threeLayout.paneFrames.count == 3)
        #expect(threeLayout.dividers.count == 2)

        let rA = try #require(threeLayout.paneFrames[paneA.id])
        let rB = try #require(threeLayout.paneFrames[paneB.id])
        let rC = try #require(threeLayout.paneFrames[paneC.id])
        #expect(!rA.intersects(rB))
        #expect(!rA.intersects(rC))
        #expect(!rB.intersects(rC))

        let threeArea =
            (rA.width * rA.height)
            + (rB.width * rB.height)
            + (rC.width * rC.height)
            + threeLayout.dividers.reduce(CGFloat(0)) { $0 + $1.lineFrame.width * $1.lineFrame.height }
        #expect(abs(threeArea - size.width * size.height) < 1e-6)

        let fourPane = threePane.splitting(
            paneID: paneA.id, axis: .vertical, newPane: paneD, ratio: 0.5
        )
        let fourLayout = TerminalSplitLayout.compute(node: fourPane, in: size)
        #expect(fourLayout.paneFrames.count == 4)
        #expect(fourLayout.dividers.count == 3)

        let rects = Array(fourLayout.paneFrames.values)
        for i in 0..<rects.count {
            for j in (i + 1)..<rects.count {
                #expect(!rects[i].intersects(rects[j]))
            }
        }
        let fourArea =
            rects.reduce(CGFloat(0)) { $0 + $1.width * $1.height }
            + fourLayout.dividers.reduce(CGFloat(0)) { $0 + $1.lineFrame.width * $1.lineFrame.height }
        #expect(abs(fourArea - size.width * size.height) < 1e-6)
    }

    @Test func dragRatioClampsToBounds() {
        let divider = SplitDividerGeometry(
            id: UUID(),
            axis: .horizontal,
            lineFrame: CGRect(x: 300, y: 0, width: 1, height: 500),
            hitFrame: CGRect(x: 297, y: 0, width: 7, height: 500),
            containerOrigin: 100,
            containerLength: 400,
            currentRatio: 0.5
        )

        #expect(TerminalSplitLayout.ratio(forDragLocation: 50, in: divider) == 0.15)
        #expect(TerminalSplitLayout.ratio(forDragLocation: 110, in: divider) == 0.15)
        #expect(abs(TerminalSplitLayout.ratio(forDragLocation: 300, in: divider) - 0.5) < 1e-6)
        #expect(TerminalSplitLayout.ratio(forDragLocation: 490, in: divider) == 0.85)
        #expect(TerminalSplitLayout.ratio(forDragLocation: 900, in: divider) == 0.85)
    }

    @Test func zoomedLayoutExpandsZoomedPaneHidesDividersAndKeepsSiblingNonZeroFrames() throws {
        let paneA = TerminalPane()
        let paneB = TerminalPane()
        let paneC = TerminalPane()
        let size = CGSize(width: 1000, height: 700)

        let tree = TerminalSplitNode.leaf(paneA)
            .splitting(paneID: paneA.id, axis: .horizontal, newPane: paneB, ratio: 0.35)
            .splitting(paneID: paneB.id, axis: .vertical, newPane: paneC, ratio: 0.65)

        let zoomed = TerminalSplitLayout.compute(node: tree, in: size, zoomedPaneID: paneB.id)
        #expect(zoomed.dividers.isEmpty)
        #expect(zoomed.paneFrames[paneB.id] == CGRect(origin: .zero, size: size))

        // Sibling panes keep valid non-zero frames so Ghostty surfaces never receive a 0×0 resize.
        let siblingA = try #require(zoomed.paneFrames[paneA.id])
        let siblingC = try #require(zoomed.paneFrames[paneC.id])
        #expect(siblingA.width > 0 && siblingA.height > 0)
        #expect(siblingC.width > 0 && siblingC.height > 0)
    }
}
