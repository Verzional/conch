import SwiftUI

/// Crisp vector Git branch mark drawn on a normalized 11×11 grid:
/// vertical trunk on the left connecting top-left and bottom-left nodes, with a top-right
/// branch node merging smoothly into the lower trunk via a cubic Bezier curve.
@MainActor
struct GitBranchGlyph: View {
    var size: CGFloat = 11
    var lineWidth: CGFloat = 1.15

    var body: some View {
        GitBranchShape()
            .stroke(
                style: StrokeStyle(
                    lineWidth: lineWidth,
                    lineCap: .round,
                    lineJoin: .round
                )
            )
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private nonisolated struct GitBranchShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let xLeft = rect.minX + w * 0.26
        let xRight = rect.minX + w * 0.74
        let yTop = rect.minY + h * 0.20
        let yBottom = rect.minY + h * 0.80
        let nodeRadius = min(w, h) * 0.125

        var path = Path()

        // Top-left node
        path.addEllipse(
            in: CGRect(
                x: xLeft - nodeRadius,
                y: yTop - nodeRadius,
                width: nodeRadius * 2,
                height: nodeRadius * 2
            )
        )

        // Bottom-left node
        path.addEllipse(
            in: CGRect(
                x: xLeft - nodeRadius,
                y: yBottom - nodeRadius,
                width: nodeRadius * 2,
                height: nodeRadius * 2
            )
        )

        // Top-right branch node
        path.addEllipse(
            in: CGRect(
                x: xRight - nodeRadius,
                y: yTop - nodeRadius,
                width: nodeRadius * 2,
                height: nodeRadius * 2
            )
        )

        // Vertical trunk joining top-left and bottom-left nodes
        path.move(to: CGPoint(x: xLeft, y: yTop + nodeRadius))
        path.addLine(to: CGPoint(x: xLeft, y: yBottom - nodeRadius))

        // Smooth cubic Bezier curve merging top-right branch into lower trunk
        let mergeY = yBottom - nodeRadius
        path.move(to: CGPoint(x: xRight, y: yTop + nodeRadius))
        path.addCurve(
            to: CGPoint(x: xLeft, y: mergeY),
            control1: CGPoint(x: xRight, y: rect.minY + h * 0.56),
            control2: CGPoint(x: xLeft, y: rect.minY + h * 0.48)
        )

        return path
    }
}
