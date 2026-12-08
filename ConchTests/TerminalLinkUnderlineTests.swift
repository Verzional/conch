import CoreGraphics
import GhosttyTerminal
import Testing

@testable import Conch

struct TerminalLinkUnderlineTests {
    private let metrics = TerminalGridMetrics(
        columns: 80,
        rows: 24,
        widthPixels: 1320,
        heightPixels: 896,
        cellWidthPixels: 16,
        cellHeightPixels: 36
    )

    @Test func computesExactAppKitBottomUpRectForRowZero() {
        // scale = 2.0 => cellWidth = 8pt, cellHeight = 18pt, paddingX = 10, paddingY = 8
        // row 0 bottom from top = 8 + 18 = 26 -> AppKit y = 448 - 26 + 1 = 423
        let span = TerminalLinkSpan(row: 0, columnRange: 4..<14)
        let rect = TerminalLinkUnderlineLayout.underlineRect(
            for: span,
            metrics: metrics,
            viewHeight: 448,
            scale: 2.0
        )

        #expect(rect == CGRect(x: 42, y: 423, width: 80, height: 1))
    }

    @Test func flipsYAxisCorrectlyForLowerRows() {
        // row 10 bottom from top = 8 + 11 * 18 = 206 -> AppKit y = 448 - 206 + 1 = 243
        let span = TerminalLinkSpan(row: 10, columnRange: 0..<5)
        let rect = TerminalLinkUnderlineLayout.underlineRect(
            for: span,
            metrics: metrics,
            viewHeight: 448,
            scale: 2.0
        )

        #expect(rect == CGRect(x: 10, y: 243, width: 40, height: 1))
    }

    @Test func clampsColumnRangeToGridBounds() {
        let span = TerminalLinkSpan(row: 2, columnRange: -5..<120)
        let rect = TerminalLinkUnderlineLayout.underlineRect(
            for: span,
            metrics: metrics,
            viewHeight: 448,
            scale: 2.0
        )

        #expect(rect?.origin.x == 10)
        #expect(rect?.width == 640)
    }

    @Test func rejectsOutOfBoundsRowsEmptySpansAndInvalidMetrics() {
        #expect(
            TerminalLinkUnderlineLayout.underlineRect(
                for: TerminalLinkSpan(row: -1, columnRange: 0..<5),
                metrics: metrics,
                viewHeight: 448,
                scale: 2.0
            ) == nil
        )
        #expect(
            TerminalLinkUnderlineLayout.underlineRect(
                for: TerminalLinkSpan(row: 24, columnRange: 0..<5),
                metrics: metrics,
                viewHeight: 448,
                scale: 2.0
            ) == nil
        )
        #expect(
            TerminalLinkUnderlineLayout.underlineRect(
                for: TerminalLinkSpan(row: 1, columnRange: 5..<5),
                metrics: metrics,
                viewHeight: 448,
                scale: 2.0
            ) == nil
        )
        #expect(
            TerminalLinkUnderlineLayout.underlineRect(
                for: TerminalLinkSpan(row: 1, columnRange: 0..<4),
                metrics: metrics,
                viewHeight: 448,
                scale: 0
            ) == nil
        )
    }

    @Test func computesViewportRowFromTopDownSurfaceY() {
        // scale = 2.0 => cellHeight = 18pt, paddingY = 8pt
        #expect(
            TerminalLinkUnderlineLayout.viewportRow(atSurfaceY: 7, metrics: metrics, scale: 2.0)
                == nil)
        #expect(
            TerminalLinkUnderlineLayout.viewportRow(atSurfaceY: 8, metrics: metrics, scale: 2.0)
                == 0)
        #expect(
            TerminalLinkUnderlineLayout.viewportRow(atSurfaceY: 25.9, metrics: metrics, scale: 2.0)
                == 0)
        #expect(
            TerminalLinkUnderlineLayout.viewportRow(atSurfaceY: 26, metrics: metrics, scale: 2.0)
                == 1)
        #expect(
            TerminalLinkUnderlineLayout.viewportRow(atSurfaceY: 500, metrics: metrics, scale: 2.0)
                == nil)
    }

    @Test func computesAndClampsBlockAnchorY() {
        let topBlock = IndexedCommandBlock(
            command: "echo top",
            output: "top",
            promptStartRow: 0,
            commandRow: 0,
            endRow: 1,
            isTruncatedAtTop: false
        )
        // rawY = 8 + 0 = 8 -> clamped to inset 10
        #expect(
            TerminalLinkUnderlineLayout.blockAnchorY(
                for: topBlock,
                metrics: metrics,
                viewHeight: 448,
                scale: 2.0
            ) == 10
        )

        let midBlock = IndexedCommandBlock(
            command: "echo mid",
            output: "mid",
            promptStartRow: 5,
            commandRow: 5,
            endRow: 6,
            isTruncatedAtTop: false
        )
        // rawY = 8 + 5 * 18 = 98
        #expect(
            TerminalLinkUnderlineLayout.blockAnchorY(
                for: midBlock,
                metrics: metrics,
                viewHeight: 448,
                scale: 2.0
            ) == 98
        )

        let bottomBlock = IndexedCommandBlock(
            command: "echo bottom",
            output: "bottom",
            promptStartRow: 23,
            commandRow: 23,
            endRow: 23,
            isTruncatedAtTop: false
        )
        // rawY = 8 + 23 * 18 = 422 -> clamped to 448 - 28 - 10 = 410
        #expect(
            TerminalLinkUnderlineLayout.blockAnchorY(
                for: bottomBlock,
                metrics: metrics,
                viewHeight: 448,
                scale: 2.0
            ) == 410
        )
    }
}
