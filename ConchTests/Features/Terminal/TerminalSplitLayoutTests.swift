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

    @Test func dropZoneClassifiesOuterBandsCornerDiagonalsCenterAndOutOfBounds() {
        let frame = CGRect(x: 100, y: 200, width: 400, height: 200)

        // Out of bounds & empty frame return nil.
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 99, y: 250), in: frame) == nil)
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 500, y: 250), in: frame) == nil)
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 200, y: 199), in: frame) == nil)
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 200, y: 400), in: frame) == nil)
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 0, y: 0), in: .zero) == nil)

        // Interior 50% × 50% maps to .center (including the exact 25% boundary).
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 300, y: 300), in: frame) == .center)
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 200, y: 250), in: frame) == .center)
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 399, y: 349), in: frame) == .center)

        // Pure 25% edge bands.
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 140, y: 300), in: frame) == .left)
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 460, y: 300), in: frame) == .right)
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 300, y: 220), in: frame) == .top)
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 300, y: 380), in: frame) == .bottom)

        // Corner diagonal disambiguation using normalized distance to each edge.
        // Top-left corner: nx=0.05 (x=120), ny=0.15 (y=230) -> closer to left.
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 120, y: 230), in: frame) == .left)
        // Top-left corner: nx=0.15 (x=160), ny=0.05 (y=210) -> closer to top.
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 160, y: 210), in: frame) == .top)
        // Bottom-right corner: nx=0.95 (x=480), ny=0.85 (y=370) -> closer to right.
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 480, y: 370), in: frame) == .right)
        // Bottom-right corner: nx=0.85 (x=440), ny=0.95 (y=390) -> closer to bottom.
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 440, y: 390), in: frame) == .bottom)
    }

    @Test func dropZoneCapsEdgeBandsOnWideAndTallPanesForGenerousCenterSwapZone() {
        // Wide horizontal pane (1400×300): left/right bands cap at 140pt (not 350pt);
        // top/bottom stay at 25% (75pt < 120pt).
        let wideFrame = CGRect(x: 0, y: 0, width: 1400, height: 300)

        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 139, y: 150), in: wideFrame) == .left)
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 140, y: 150), in: wideFrame) == .center)
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 200, y: 150), in: wideFrame) == .center)
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 1200, y: 150), in: wideFrame) == .center)
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 1260, y: 150), in: wideFrame) == .center)
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 1261, y: 150), in: wideFrame) == .right)
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 700, y: 74), in: wideFrame) == .top)
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 700, y: 75), in: wideFrame) == .center)
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 700, y: 225), in: wideFrame) == .center)
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 700, y: 226), in: wideFrame) == .bottom)

        // Corner diagonal disambiguation uses normalized distance within capped bands:
        // (70, 30) -> normLeft = 70/140 = 0.50, normTop = 30/75 = 0.40 -> .top
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 70, y: 30), in: wideFrame) == .top)
        // (35, 30) -> normLeft = 35/140 = 0.25, normTop = 30/75 = 0.40 -> .left
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 35, y: 30), in: wideFrame) == .left)

        // Tall pane (400×800): top/bottom bands cap at 120pt (not 200pt); left/right stay at 100pt.
        let tallFrame = CGRect(x: 0, y: 0, width: 400, height: 800)
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 200, y: 119), in: tallFrame) == .top)
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 200, y: 120), in: tallFrame) == .center)
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 200, y: 680), in: tallFrame) == .center)
        #expect(SplitPaneDropGeometry.dropZone(at: CGPoint(x: 200, y: 681), in: tallFrame) == .bottom)
    }

    @Test func previewRectAndHitTestComputeExactHalfAndFullRectsWhileExcludingDraggedPane() throws {
        let frameA = CGRect(x: 0, y: 0, width: 400, height: 300)
        let frameB = CGRect(x: 401, y: 0, width: 400, height: 300)

        #expect(
            SplitPaneDropGeometry.previewRect(for: .left, in: frameA)
                == CGRect(x: 0, y: 0, width: 200, height: 300)
        )
        #expect(
            SplitPaneDropGeometry.previewRect(for: .right, in: frameA)
                == CGRect(x: 200, y: 0, width: 200, height: 300)
        )
        #expect(
            SplitPaneDropGeometry.previewRect(for: .top, in: frameA)
                == CGRect(x: 0, y: 0, width: 400, height: 150)
        )
        #expect(
            SplitPaneDropGeometry.previewRect(for: .bottom, in: frameA)
                == CGRect(x: 0, y: 150, width: 400, height: 150)
        )
        #expect(SplitPaneDropGeometry.previewRect(for: .center, in: frameA) == frameA)

        let paneA = UUID()
        let paneB = UUID()
        let frames: [UUID: CGRect] = [paneA: frameA, paneB: frameB]

        // Dropping onto the excluded dragged pane yields nil.
        #expect(
            SplitPaneDropGeometry.hitTest(
                point: CGPoint(x: 200, y: 150),
                paneFrames: frames,
                excludingPaneID: paneA
            ) == nil
        )

        // Dropping onto a sibling pane returns its zone and preview rect.
        let hit = try #require(
            SplitPaneDropGeometry.hitTest(
                point: CGPoint(x: 420, y: 150),
                paneFrames: frames,
                excludingPaneID: paneA
            )
        )
        #expect(hit.paneID == paneB)
        #expect(hit.zone == .left)
        #expect(hit.previewRect == CGRect(x: 401, y: 0, width: 200, height: 300))
    }
}
