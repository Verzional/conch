import AppKit
import SwiftUI

/// Theme-synchronized Calm Monochrome color tokens shared across all Conch chrome.
nonisolated struct ConchPalette: Equatable, Sendable {
    let colorScheme: ColorScheme
    let nsAppearanceName: NSAppearance.Name
    let dragShadowOpacity: Double

    let canvas: Color
    let sidebar: Color
    let elevated: Color
    let hairline: Color
    let hairlineElevated: Color
    let activeRow: Color
    let hoverRow: Color

    let textPrimary: Color
    let textSecondary: Color
    let textMuted: Color

    let errorRose: Color
    let diffGreen: Color
    let diffRed: Color

    let nsCanvas: NSColor
    let nsTextPrimary: NSColor
    let nsLinkUnderlineColor: NSColor

    static let ghosttyDark = ConchPalette(
        colorScheme: .dark,
        nsAppearanceName: .darkAqua,
        dragShadowOpacity: 0.35,
        canvas: Color(.sRGB, red: 17 / 255, green: 18 / 255, blue: 22 / 255, opacity: 1),
        sidebar: Color(.sRGB, red: 22 / 255, green: 24 / 255, blue: 30 / 255, opacity: 1),
        elevated: Color(.sRGB, red: 28 / 255, green: 31 / 255, blue: 39 / 255, opacity: 1),
        hairline: Color.white.opacity(0.07),
        hairlineElevated: Color.white.opacity(0.11),
        activeRow: Color.white.opacity(0.065),
        hoverRow: Color.white.opacity(0.035),
        textPrimary: Color.white.opacity(0.92),
        textSecondary: Color.white.opacity(0.62),
        textMuted: Color.white.opacity(0.38),
        errorRose: Color(.sRGB, red: 244 / 255, green: 63 / 255, blue: 94 / 255, opacity: 1),
        diffGreen: Color(.sRGB, red: 74 / 255, green: 222 / 255, blue: 128 / 255, opacity: 0.95),
        diffRed: Color(.sRGB, red: 248 / 255, green: 113 / 255, blue: 113 / 255, opacity: 0.95),
        nsCanvas: NSColor(srgbRed: 17 / 255, green: 18 / 255, blue: 22 / 255, alpha: 1),
        nsTextPrimary: NSColor(white: 1.0, alpha: 0.92),
        nsLinkUnderlineColor: NSColor(white: 1.0, alpha: 0.62)
    )

    static let tokyoNight = ConchPalette(
        colorScheme: .dark,
        nsAppearanceName: .darkAqua,
        dragShadowOpacity: 0.35,
        canvas: Color(.sRGB, red: 26 / 255, green: 27 / 255, blue: 38 / 255, opacity: 1),
        sidebar: Color(.sRGB, red: 22 / 255, green: 22 / 255, blue: 30 / 255, opacity: 1),
        elevated: Color(.sRGB, red: 31 / 255, green: 35 / 255, blue: 53 / 255, opacity: 1),
        hairline: Color(.sRGB, red: 192 / 255, green: 202 / 255, blue: 245 / 255, opacity: 0.08),
        hairlineElevated: Color(
            .sRGB, red: 192 / 255, green: 202 / 255, blue: 245 / 255, opacity: 0.13),
        activeRow: Color(.sRGB, red: 192 / 255, green: 202 / 255, blue: 245 / 255, opacity: 0.075),
        hoverRow: Color(.sRGB, red: 192 / 255, green: 202 / 255, blue: 245 / 255, opacity: 0.04),
        textPrimary: Color(.sRGB, red: 192 / 255, green: 202 / 255, blue: 245 / 255, opacity: 0.94),
        textSecondary: Color(
            .sRGB, red: 169 / 255, green: 177 / 255, blue: 214 / 255, opacity: 0.68),
        textMuted: Color(.sRGB, red: 169 / 255, green: 177 / 255, blue: 214 / 255, opacity: 0.42),
        errorRose: Color(.sRGB, red: 247 / 255, green: 118 / 255, blue: 142 / 255, opacity: 1),
        diffGreen: Color(.sRGB, red: 158 / 255, green: 206 / 255, blue: 106 / 255, opacity: 0.95),
        diffRed: Color(.sRGB, red: 247 / 255, green: 118 / 255, blue: 142 / 255, opacity: 0.95),
        nsCanvas: NSColor(srgbRed: 26 / 255, green: 27 / 255, blue: 38 / 255, alpha: 1),
        nsTextPrimary: NSColor(
            srgbRed: 192 / 255, green: 202 / 255, blue: 245 / 255, alpha: 0.94),
        nsLinkUnderlineColor: NSColor(
            srgbRed: 169 / 255, green: 177 / 255, blue: 214 / 255, alpha: 0.68)
    )

    static let catppuccinMocha = ConchPalette(
        colorScheme: .dark,
        nsAppearanceName: .darkAqua,
        dragShadowOpacity: 0.35,
        canvas: Color(.sRGB, red: 30 / 255, green: 30 / 255, blue: 46 / 255, opacity: 1),
        sidebar: Color(.sRGB, red: 24 / 255, green: 24 / 255, blue: 37 / 255, opacity: 1),
        elevated: Color(.sRGB, red: 36 / 255, green: 36 / 255, blue: 54 / 255, opacity: 1),
        hairline: Color(.sRGB, red: 205 / 255, green: 214 / 255, blue: 244 / 255, opacity: 0.08),
        hairlineElevated: Color(
            .sRGB, red: 205 / 255, green: 214 / 255, blue: 244 / 255, opacity: 0.13),
        activeRow: Color(.sRGB, red: 205 / 255, green: 214 / 255, blue: 244 / 255, opacity: 0.075),
        hoverRow: Color(.sRGB, red: 205 / 255, green: 214 / 255, blue: 244 / 255, opacity: 0.04),
        textPrimary: Color(.sRGB, red: 205 / 255, green: 214 / 255, blue: 244 / 255, opacity: 0.94),
        textSecondary: Color(
            .sRGB, red: 186 / 255, green: 194 / 255, blue: 222 / 255, opacity: 0.68),
        textMuted: Color(.sRGB, red: 186 / 255, green: 194 / 255, blue: 222 / 255, opacity: 0.42),
        errorRose: Color(.sRGB, red: 243 / 255, green: 139 / 255, blue: 168 / 255, opacity: 1),
        diffGreen: Color(.sRGB, red: 166 / 255, green: 227 / 255, blue: 161 / 255, opacity: 0.95),
        diffRed: Color(.sRGB, red: 243 / 255, green: 139 / 255, blue: 168 / 255, opacity: 0.95),
        nsCanvas: NSColor(srgbRed: 30 / 255, green: 30 / 255, blue: 46 / 255, alpha: 1),
        nsTextPrimary: NSColor(
            srgbRed: 205 / 255, green: 214 / 255, blue: 244 / 255, alpha: 0.94),
        nsLinkUnderlineColor: NSColor(
            srgbRed: 186 / 255, green: 194 / 255, blue: 222 / 255, alpha: 0.68)
    )
}

private struct ConchPaletteKey: EnvironmentKey {
    static let defaultValue: ConchPalette = .ghosttyDark
}

extension EnvironmentValues {
    var conchPalette: ConchPalette {
        get { self[ConchPaletteKey.self] }
        set { self[ConchPaletteKey.self] = newValue }
    }
}

enum ConchTheme {
    static let canvas = ConchPalette.ghosttyDark.canvas
    static let sidebar = ConchPalette.ghosttyDark.sidebar
    static let elevated = ConchPalette.ghosttyDark.elevated
    static let hairline = ConchPalette.ghosttyDark.hairline
    static let hairlineElevated = ConchPalette.ghosttyDark.hairlineElevated
    static let activeRow = ConchPalette.ghosttyDark.activeRow
    static let hoverRow = ConchPalette.ghosttyDark.hoverRow

    static let textPrimary = ConchPalette.ghosttyDark.textPrimary
    static let textSecondary = ConchPalette.ghosttyDark.textSecondary
    static let textMuted = ConchPalette.ghosttyDark.textMuted

    static let errorRose = ConchPalette.ghosttyDark.errorRose
    static let diffGreen = ConchPalette.ghosttyDark.diffGreen
    static let diffRed = ConchPalette.ghosttyDark.diffRed

    static let headerHeight: CGFloat = 32
    static let sidebarWidth: CGFloat = 224
    static let collapsedTabLeadingPadding: CGFloat = 119
    static let collapsedTabFullScreenLeadingPadding: CGFloat = 51
    static let tabMinWidth: CGFloat = 84
    static let tabMaxWidth: CGFloat = 144

    static let sidebarAnimation: Animation = .snappy(duration: 0.22, extraBounce: 0)
    static let tabAnimation: Animation = .snappy(duration: 0.16, extraBounce: 0)

    nonisolated static func palette(for preset: ConchThemePreset) -> ConchPalette {
        switch preset {
        case .ghosttyDark: .ghosttyDark
        case .tokyoNight: .tokyoNight
        case .catppuccinMocha: .catppuccinMocha
        }
    }
}
