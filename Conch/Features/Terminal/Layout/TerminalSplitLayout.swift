import CoreGraphics
import Foundation

nonisolated struct SplitDividerGeometry: Identifiable, Equatable, Sendable {
    let id: UUID
    let axis: SplitAxis
    let lineFrame: CGRect
    let hitFrame: CGRect
    let containerOrigin: CGFloat
    let containerLength: CGFloat
    let currentRatio: CGFloat
}

nonisolated struct TerminalSplitLayoutResult: Equatable, Sendable {
    let paneFrames: [UUID: CGRect]
    let dividers: [SplitDividerGeometry]
}

nonisolated enum TerminalSplitLayout {
    static let dividerVisualThickness: CGFloat = 1
    static let dividerHitThickness: CGFloat = 7
    static let minRatio: CGFloat = 0.15
    static let maxRatio: CGFloat = 0.85

    @MainActor
    static func compute(
        node: TerminalSplitNode,
        in size: CGSize,
        dividerThickness: CGFloat = dividerVisualThickness,
        zoomedPaneID: UUID? = nil
    ) -> TerminalSplitLayoutResult {
        let clampedSize = CGSize(width: max(0, size.width), height: max(0, size.height))
        let bounds = CGRect(origin: .zero, size: clampedSize)

        var paneFrames: [UUID: CGRect] = [:]
        var dividers: [SplitDividerGeometry] = []

        if clampedSize.width <= 0 || clampedSize.height <= 0 {
            for pane in node.allPanes {
                paneFrames[pane.id] = .zero
            }
            return TerminalSplitLayoutResult(paneFrames: paneFrames, dividers: dividers)
        }

        partition(
            node: node,
            in: bounds,
            containerBounds: bounds,
            dividerThickness: max(0, dividerThickness),
            paneFrames: &paneFrames,
            dividers: &dividers
        )

        if let zoomedPaneID, paneFrames.count > 1, paneFrames[zoomedPaneID] != nil {
            paneFrames[zoomedPaneID] = bounds
            dividers = []
        }

        return TerminalSplitLayoutResult(paneFrames: paneFrames, dividers: dividers)
    }

    static func ratio(forDragLocation location: CGFloat, in divider: SplitDividerGeometry) -> CGFloat {
        guard location.isFinite else { return clampedRatio(divider.currentRatio) }
        let raw = (location - divider.containerOrigin) / max(1, divider.containerLength)
        return clampedRatio(raw)
    }

    private static func clampedRatio(_ ratio: CGFloat) -> CGFloat {
        guard ratio.isFinite else { return 0.5 }
        return min(max(ratio, minRatio), maxRatio)
    }

    @MainActor
    private static func partition(
        node: TerminalSplitNode,
        in rect: CGRect,
        containerBounds: CGRect,
        dividerThickness: CGFloat,
        paneFrames: inout [UUID: CGRect],
        dividers: inout [SplitDividerGeometry]
    ) {
        switch node {
        case .leaf(let pane):
            paneFrames[pane.id] = rect

        case .split(let id, let axis, let ratio, let first, let second):
            let clamped = clampedRatio(ratio)
            switch axis {
            case .horizontal:
                let available = max(0, rect.width)
                let thickness = min(dividerThickness, available)
                let usable = max(0, available - thickness)
                let firstWidth = floor(usable * clamped)
                let secondWidth = max(0, usable - firstWidth)

                let firstRect = CGRect(
                    x: rect.minX,
                    y: rect.minY,
                    width: firstWidth,
                    height: rect.height
                )
                let dividerX = rect.minX + firstWidth
                let lineFrame = CGRect(
                    x: dividerX,
                    y: rect.minY,
                    width: thickness,
                    height: rect.height
                )
                let secondRect = CGRect(
                    x: dividerX + thickness,
                    y: rect.minY,
                    width: secondWidth,
                    height: rect.height
                )

                let hitWidth = min(dividerHitThickness, containerBounds.width)
                let rawHitMinX = lineFrame.midX - hitWidth / 2
                let clampedHitMinX = max(
                    containerBounds.minX,
                    min(rawHitMinX, containerBounds.maxX - hitWidth)
                )
                let hitFrame = CGRect(
                    x: clampedHitMinX,
                    y: rect.minY,
                    width: hitWidth,
                    height: rect.height
                )

                dividers.append(
                    SplitDividerGeometry(
                        id: id,
                        axis: axis,
                        lineFrame: lineFrame,
                        hitFrame: hitFrame,
                        containerOrigin: rect.minX,
                        containerLength: available,
                        currentRatio: clamped
                    )
                )

                partition(
                    node: first,
                    in: firstRect,
                    containerBounds: containerBounds,
                    dividerThickness: dividerThickness,
                    paneFrames: &paneFrames,
                    dividers: &dividers
                )
                partition(
                    node: second,
                    in: secondRect,
                    containerBounds: containerBounds,
                    dividerThickness: dividerThickness,
                    paneFrames: &paneFrames,
                    dividers: &dividers
                )

            case .vertical:
                let available = max(0, rect.height)
                let thickness = min(dividerThickness, available)
                let usable = max(0, available - thickness)
                let firstHeight = floor(usable * clamped)
                let secondHeight = max(0, usable - firstHeight)

                let firstRect = CGRect(
                    x: rect.minX,
                    y: rect.minY,
                    width: rect.width,
                    height: firstHeight
                )
                let dividerY = rect.minY + firstHeight
                let lineFrame = CGRect(
                    x: rect.minX,
                    y: dividerY,
                    width: rect.width,
                    height: thickness
                )
                let secondRect = CGRect(
                    x: rect.minX,
                    y: dividerY + thickness,
                    width: rect.width,
                    height: secondHeight
                )

                let hitHeight = min(dividerHitThickness, containerBounds.height)
                let rawHitMinY = lineFrame.midY - hitHeight / 2
                let clampedHitMinY = max(
                    containerBounds.minY,
                    min(rawHitMinY, containerBounds.maxY - hitHeight)
                )
                let hitFrame = CGRect(
                    x: rect.minX,
                    y: clampedHitMinY,
                    width: rect.width,
                    height: hitHeight
                )

                dividers.append(
                    SplitDividerGeometry(
                        id: id,
                        axis: axis,
                        lineFrame: lineFrame,
                        hitFrame: hitFrame,
                        containerOrigin: rect.minY,
                        containerLength: available,
                        currentRatio: clamped
                    )
                )

                partition(
                    node: first,
                    in: firstRect,
                    containerBounds: containerBounds,
                    dividerThickness: dividerThickness,
                    paneFrames: &paneFrames,
                    dividers: &dividers
                )
                partition(
                    node: second,
                    in: secondRect,
                    containerBounds: containerBounds,
                    dividerThickness: dividerThickness,
                    paneFrames: &paneFrames,
                    dividers: &dividers
                )
            }
        }
    }
}

// MARK: - Split Pane Drop-Zone Geometry

nonisolated enum SplitPaneDropGeometry {
    static let edgeZoneFraction: CGFloat = 0.25
    static let maxEdgeBandWidth: CGFloat = 140
    static let maxEdgeBandHeight: CGFloat = 120

    /// Classifies `point` within `paneFrame` into outer edge bands (`min(25%, maxEdgeBand)`)
    /// resolved along corner diagonals by normalized distance within each band, or the interior
    /// `.center` swap zone.
    static func dropZone(at point: CGPoint, in paneFrame: CGRect) -> PaneDropZone? {
        guard paneFrame.width > 0, paneFrame.height > 0, paneFrame.contains(point) else {
            return nil
        }
        let leftRightBand = min(paneFrame.width * edgeZoneFraction, maxEdgeBandWidth)
        let topBottomBand = min(paneFrame.height * edgeZoneFraction, maxEdgeBandHeight)

        let normLeft = (point.x - paneFrame.minX) / leftRightBand
        let normRight = (paneFrame.maxX - point.x) / leftRightBand
        let normTop = (point.y - paneFrame.minY) / topBottomBand
        let normBottom = (paneFrame.maxY - point.y) / topBottomBand

        let minNorm = min(min(normLeft, normRight), min(normTop, normBottom))
        if minNorm >= 1 {
            return .center
        }

        if normLeft <= normRight && normLeft <= normTop && normLeft <= normBottom {
            return .left
        }
        if normRight <= normLeft && normRight <= normTop && normRight <= normBottom {
            return .right
        }
        if normTop <= normBottom {
            return .top
        }
        return .bottom
    }

    /// Computes the Calm Monochrome drop preview rect (half-rect for edge splits, full rect for swap).
    static func previewRect(for zone: PaneDropZone, in paneFrame: CGRect) -> CGRect {
        switch zone {
        case .left:
            CGRect(
                x: paneFrame.minX,
                y: paneFrame.minY,
                width: paneFrame.width * 0.5,
                height: paneFrame.height
            )
        case .right:
            CGRect(
                x: paneFrame.minX + paneFrame.width * 0.5,
                y: paneFrame.minY,
                width: paneFrame.width * 0.5,
                height: paneFrame.height
            )
        case .top:
            CGRect(
                x: paneFrame.minX,
                y: paneFrame.minY,
                width: paneFrame.width,
                height: paneFrame.height * 0.5
            )
        case .bottom:
            CGRect(
                x: paneFrame.minX,
                y: paneFrame.minY + paneFrame.height * 0.5,
                width: paneFrame.width,
                height: paneFrame.height * 0.5
            )
        case .center:
            paneFrame
        }
    }

    /// Hit-tests `point` against `paneFrames`, ignoring `excludingPaneID` so a pane cannot drop onto itself.
    static func hitTest(
        point: CGPoint,
        paneFrames: [UUID: CGRect],
        excludingPaneID: UUID?
    ) -> (paneID: UUID, zone: PaneDropZone, previewRect: CGRect)? {
        for (paneID, frame) in paneFrames where paneID != excludingPaneID {
            if let zone = dropZone(at: point, in: frame) {
                return (paneID, zone, previewRect(for: zone, in: frame))
            }
        }
        return nil
    }
}
