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
