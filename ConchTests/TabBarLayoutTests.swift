import AppKit
import CoreGraphics
import SwiftUI
import Testing

@testable import Conch

struct TabBarLayoutTests {
    @Test func spaciousShowsHintsAndCapsWidth() {
        let layout = TabBarLayout.compute(availableWidth: 800, tabCount: 3)
        #expect(layout.showShortcutHints)
        #expect(!layout.isOverflowing)
        #expect(layout.tabMaxWidth == 144)
    }

    @Test func tightHidesHintsButKeepsTabsVisible() {
        let layout = TabBarLayout.compute(availableWidth: 360, tabCount: 3)
        #expect(!layout.showShortcutHints)
        #expect(!layout.isOverflowing)
        #expect(layout.tabMaxWidth >= 84)
        #expect(layout.tabMaxWidth < 112)
    }

    @Test func overflowClampsToMinWidth() {
        let layout = TabBarLayout.compute(availableWidth: 250, tabCount: 3)
        #expect(!layout.showShortcutHints)
        #expect(layout.isOverflowing)
        #expect(layout.tabMaxWidth == 84)
    }

    @Test func zeroTabsAndZeroWidthAreSafe() {
        let empty = TabBarLayout.compute(availableWidth: 500, tabCount: 0)
        #expect(!empty.isOverflowing)
        #expect(empty.tabMaxWidth == 144)

        let collapsed = TabBarLayout.compute(availableWidth: 0, tabCount: 2)
        #expect(collapsed.isOverflowing)
        #expect(collapsed.tabMaxWidth == 84)
    }

    @Test func singleTabNeverOverflowsInNormalWindow() {
        let layout = TabBarLayout.compute(availableWidth: 400, tabCount: 1)
        #expect(!layout.isOverflowing)
        #expect(layout.showShortcutHints)
    }

    @Test func nonOverflowingStripNeverExceedsAvailableWidthAcrossCountsAndFractionalWidths() {
        let widths: [CGFloat] = [
            320.3, 417.5, 512.7, 640.25, 731.9, 800.0, 913.4, 1024.5, 1187.8, 1440.1,
        ]

        for availableWidth in widths {
            for tabCount in 1...16 {
                let layout = TabBarLayout.compute(
                    availableWidth: availableWidth,
                    tabCount: tabCount
                )
                guard !layout.isOverflowing else { continue }

                let renderedStripWidth =
                    CGFloat(tabCount) * layout.tabMaxWidth
                    + CGFloat(max(0, tabCount - 1)) * TabBarLayout.tabSpacing
                    + TabBarLayout.addButtonReservedWidth

                #expect(
                    renderedStripWidth <= availableWidth,
                    "Strip width \(renderedStripWidth) exceeded availableWidth \(availableWidth) for \(tabCount) tabs"
                )
            }
        }
    }

    @Test @MainActor func themePalettesAreDistinctAndMatchTerminalCanvas() {
        let presets = ConchThemePreset.allCases
        let palettes = presets.map { ($0, ConchTheme.palette(for: $0)) }
        #expect(palettes.count == 14)
        for i in 0..<palettes.count {
            for j in (i + 1)..<palettes.count {
                #expect(palettes[i].1 != palettes[j].1)
            }
        }

        for (preset, palette) in palettes {
            var config = ConchConfig.default
            config.theme = preset
            #expect(palette.canvas == TerminalConfigAdapter.backgroundColor(for: config))
            #expect(palette.unfocusedPaneScrim != .clear)
            #expect(palette.focusedPaneAccent != .clear)
            if preset.isLight {
                #expect(palette.colorScheme == .light)
                #expect(palette.nsAppearanceName == .aqua)
                #expect(palette.unfocusedPaneScrim == .black.opacity(0.055))
                #expect(palette.focusedPaneAccent == palette.textSecondary.opacity(0.45))
            } else {
                #expect(palette.colorScheme == .dark)
                #expect(palette.nsAppearanceName == .darkAqua)
                #expect(palette.unfocusedPaneScrim == .black.opacity(0.24))
                #expect(palette.focusedPaneAccent == palette.textSecondary.opacity(0.55))
            }
        }
    }
}
