import AppKit
import SwiftUI

/// Theme-synchronized Calm Monochrome color tokens shared across all Conch chrome.
nonisolated struct ConchPalette: Equatable, Sendable {
    let colorScheme: ColorScheme
    let nsAppearanceName: NSAppearance.Name
    let dragShadowOpacity: Double
    let popoverShadowOpacity: Double
    let unfocusedPaneScrim: Color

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

    init(
        colorScheme: ColorScheme,
        nsAppearanceName: NSAppearance.Name,
        dragShadowOpacity: Double,
        popoverShadowOpacity: Double,
        canvas: Color,
        sidebar: Color,
        elevated: Color,
        hairline: Color,
        hairlineElevated: Color,
        activeRow: Color,
        hoverRow: Color,
        textPrimary: Color,
        textSecondary: Color,
        textMuted: Color,
        errorRose: Color,
        diffGreen: Color,
        diffRed: Color,
        nsCanvas: NSColor,
        nsTextPrimary: NSColor,
        nsLinkUnderlineColor: NSColor
    ) {
        self.colorScheme = colorScheme
        self.nsAppearanceName = nsAppearanceName
        self.dragShadowOpacity = dragShadowOpacity
        self.popoverShadowOpacity = popoverShadowOpacity
        self.unfocusedPaneScrim = Color.black.opacity(colorScheme == .light ? 0.055 : 0.24)
        self.canvas = canvas
        self.sidebar = sidebar
        self.elevated = elevated
        self.hairline = hairline
        self.hairlineElevated = hairlineElevated
        self.activeRow = activeRow
        self.hoverRow = hoverRow
        self.textPrimary = textPrimary
        self.textSecondary = textSecondary
        self.textMuted = textMuted
        self.errorRose = errorRose
        self.diffGreen = diffGreen
        self.diffRed = diffRed
        self.nsCanvas = nsCanvas
        self.nsTextPrimary = nsTextPrimary
        self.nsLinkUnderlineColor = nsLinkUnderlineColor
    }

    // MARK: - Dark Themes

    static let conchAbyss = ConchPalette(
        colorScheme: .dark,
        nsAppearanceName: .darkAqua,
        dragShadowOpacity: 0.35,
        popoverShadowOpacity: 0.45,
        canvas: Color(.sRGB, red: 22 / 255, green: 21 / 255, blue: 32 / 255, opacity: 1),
        sidebar: Color(.sRGB, red: 17 / 255, green: 16 / 255, blue: 25 / 255, opacity: 1),
        elevated: Color(.sRGB, red: 30 / 255, green: 29 / 255, blue: 43 / 255, opacity: 1),
        hairline: Color(.sRGB, red: 212 / 255, green: 208 / 255, blue: 236 / 255, opacity: 0.085),
        hairlineElevated: Color(
            .sRGB, red: 212 / 255, green: 208 / 255, blue: 236 / 255, opacity: 0.16),
        activeRow: Color(.sRGB, red: 207 / 255, green: 201 / 255, blue: 237 / 255, opacity: 0.08),
        hoverRow: Color(.sRGB, red: 207 / 255, green: 201 / 255, blue: 237 / 255, opacity: 0.045),
        textPrimary: Color(.sRGB, red: 230 / 255, green: 228 / 255, blue: 240 / 255, opacity: 0.95),
        textSecondary: Color(
            .sRGB, red: 168 / 255, green: 164 / 255, blue: 189 / 255, opacity: 0.82),
        textMuted: Color(.sRGB, red: 113 / 255, green: 109 / 255, blue: 135 / 255, opacity: 0.86),
        errorRose: Color(.sRGB, red: 244 / 255, green: 106 / 255, blue: 155 / 255, opacity: 1),
        diffGreen: Color(.sRGB, red: 124 / 255, green: 224 / 255, blue: 184 / 255, opacity: 0.95),
        diffRed: Color(.sRGB, red: 244 / 255, green: 106 / 255, blue: 155 / 255, opacity: 0.95),
        nsCanvas: NSColor(srgbRed: 22 / 255, green: 21 / 255, blue: 32 / 255, alpha: 1),
        nsTextPrimary: NSColor(
            srgbRed: 230 / 255, green: 228 / 255, blue: 240 / 255, alpha: 0.95),
        nsLinkUnderlineColor: NSColor(
            srgbRed: 168 / 255, green: 164 / 255, blue: 189 / 255, alpha: 0.72)
    )

    static let ghosttyDark = ConchPalette(
        colorScheme: .dark,
        nsAppearanceName: .darkAqua,
        dragShadowOpacity: 0.35,
        popoverShadowOpacity: 0.45,
        canvas: Color(.sRGB, red: 40 / 255, green: 44 / 255, blue: 52 / 255, opacity: 1),
        sidebar: Color(.sRGB, red: 33 / 255, green: 37 / 255, blue: 43 / 255, opacity: 1),
        elevated: Color(.sRGB, red: 47 / 255, green: 52 / 255, blue: 63 / 255, opacity: 1),
        hairline: Color.white.opacity(0.08),
        hairlineElevated: Color.white.opacity(0.14),
        activeRow: Color.white.opacity(0.075),
        hoverRow: Color.white.opacity(0.04),
        textPrimary: Color.white.opacity(0.94),
        textSecondary: Color(.sRGB, red: 196 / 255, green: 200 / 255, blue: 198 / 255, opacity: 0.74),
        textMuted: Color(.sRGB, red: 196 / 255, green: 200 / 255, blue: 198 / 255, opacity: 0.46),
        errorRose: Color(.sRGB, red: 204 / 255, green: 101 / 255, blue: 102 / 255, opacity: 1),
        diffGreen: Color(.sRGB, red: 182 / 255, green: 189 / 255, blue: 104 / 255, opacity: 0.95),
        diffRed: Color(.sRGB, red: 204 / 255, green: 101 / 255, blue: 102 / 255, opacity: 0.95),
        nsCanvas: NSColor(srgbRed: 40 / 255, green: 44 / 255, blue: 52 / 255, alpha: 1),
        nsTextPrimary: NSColor(white: 1.0, alpha: 0.94),
        nsLinkUnderlineColor: NSColor(
            srgbRed: 196 / 255, green: 200 / 255, blue: 198 / 255, alpha: 0.70)
    )

    static let tokyoNight = ConchPalette(
        colorScheme: .dark,
        nsAppearanceName: .darkAqua,
        dragShadowOpacity: 0.35,
        popoverShadowOpacity: 0.45,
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
        popoverShadowOpacity: 0.45,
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

    static let dracula = ConchPalette(
        colorScheme: .dark,
        nsAppearanceName: .darkAqua,
        dragShadowOpacity: 0.35,
        popoverShadowOpacity: 0.45,
        canvas: Color(.sRGB, red: 40 / 255, green: 42 / 255, blue: 54 / 255, opacity: 1),
        sidebar: Color(.sRGB, red: 33 / 255, green: 34 / 255, blue: 44 / 255, opacity: 1),
        elevated: Color(.sRGB, red: 52 / 255, green: 55 / 255, blue: 70 / 255, opacity: 1),
        hairline: Color(.sRGB, red: 248 / 255, green: 248 / 255, blue: 242 / 255, opacity: 0.08),
        hairlineElevated: Color(
            .sRGB, red: 248 / 255, green: 248 / 255, blue: 242 / 255, opacity: 0.14),
        activeRow: Color(.sRGB, red: 248 / 255, green: 248 / 255, blue: 242 / 255, opacity: 0.08),
        hoverRow: Color(.sRGB, red: 248 / 255, green: 248 / 255, blue: 242 / 255, opacity: 0.04),
        textPrimary: Color(.sRGB, red: 248 / 255, green: 248 / 255, blue: 242 / 255, opacity: 0.95),
        textSecondary: Color(.sRGB, red: 248 / 255, green: 248 / 255, blue: 242 / 255, opacity: 0.68),
        textMuted: Color(.sRGB, red: 98 / 255, green: 114 / 255, blue: 164 / 255, opacity: 0.92),
        errorRose: Color(.sRGB, red: 255 / 255, green: 85 / 255, blue: 85 / 255, opacity: 1),
        diffGreen: Color(.sRGB, red: 80 / 255, green: 250 / 255, blue: 123 / 255, opacity: 0.95),
        diffRed: Color(.sRGB, red: 255 / 255, green: 85 / 255, blue: 85 / 255, opacity: 0.95),
        nsCanvas: NSColor(srgbRed: 40 / 255, green: 42 / 255, blue: 54 / 255, alpha: 1),
        nsTextPrimary: NSColor(
            srgbRed: 248 / 255, green: 248 / 255, blue: 242 / 255, alpha: 0.95),
        nsLinkUnderlineColor: NSColor(
            srgbRed: 248 / 255, green: 248 / 255, blue: 242 / 255, alpha: 0.68)
    )

    static let nightOwl = ConchPalette(
        colorScheme: .dark,
        nsAppearanceName: .darkAqua,
        dragShadowOpacity: 0.35,
        popoverShadowOpacity: 0.45,
        canvas: Color(.sRGB, red: 1 / 255, green: 22 / 255, blue: 39 / 255, opacity: 1),
        sidebar: Color(.sRGB, red: 1 / 255, green: 17 / 255, blue: 29 / 255, opacity: 1),
        elevated: Color(.sRGB, red: 11 / 255, green: 41 / 255, blue: 66 / 255, opacity: 1),
        hairline: Color(.sRGB, red: 214 / 255, green: 222 / 255, blue: 235 / 255, opacity: 0.09),
        hairlineElevated: Color(
            .sRGB, red: 214 / 255, green: 222 / 255, blue: 235 / 255, opacity: 0.16),
        activeRow: Color(.sRGB, red: 214 / 255, green: 222 / 255, blue: 235 / 255, opacity: 0.08),
        hoverRow: Color(.sRGB, red: 214 / 255, green: 222 / 255, blue: 235 / 255, opacity: 0.04),
        textPrimary: Color(.sRGB, red: 214 / 255, green: 222 / 255, blue: 235 / 255, opacity: 0.95),
        textSecondary: Color(
            .sRGB, red: 128 / 255, green: 164 / 255, blue: 194 / 255, opacity: 0.82),
        textMuted: Color(.sRGB, red: 95 / 255, green: 126 / 255, blue: 151 / 255, opacity: 0.85),
        errorRose: Color(.sRGB, red: 239 / 255, green: 83 / 255, blue: 80 / 255, opacity: 1),
        diffGreen: Color(.sRGB, red: 34 / 255, green: 218 / 255, blue: 110 / 255, opacity: 0.95),
        diffRed: Color(.sRGB, red: 239 / 255, green: 83 / 255, blue: 80 / 255, opacity: 0.95),
        nsCanvas: NSColor(srgbRed: 1 / 255, green: 22 / 255, blue: 39 / 255, alpha: 1),
        nsTextPrimary: NSColor(
            srgbRed: 214 / 255, green: 222 / 255, blue: 235 / 255, alpha: 0.95),
        nsLinkUnderlineColor: NSColor(
            srgbRed: 128 / 255, green: 164 / 255, blue: 194 / 255, alpha: 0.72)
    )

    static let gruvboxDark = ConchPalette(
        colorScheme: .dark,
        nsAppearanceName: .darkAqua,
        dragShadowOpacity: 0.35,
        popoverShadowOpacity: 0.45,
        canvas: Color(.sRGB, red: 40 / 255, green: 40 / 255, blue: 40 / 255, opacity: 1),
        sidebar: Color(.sRGB, red: 29 / 255, green: 32 / 255, blue: 33 / 255, opacity: 1),
        elevated: Color(.sRGB, red: 60 / 255, green: 56 / 255, blue: 54 / 255, opacity: 1),
        hairline: Color(.sRGB, red: 235 / 255, green: 219 / 255, blue: 178 / 255, opacity: 0.09),
        hairlineElevated: Color(
            .sRGB, red: 235 / 255, green: 219 / 255, blue: 178 / 255, opacity: 0.15),
        activeRow: Color(.sRGB, red: 235 / 255, green: 219 / 255, blue: 178 / 255, opacity: 0.08),
        hoverRow: Color(.sRGB, red: 235 / 255, green: 219 / 255, blue: 178 / 255, opacity: 0.04),
        textPrimary: Color(.sRGB, red: 235 / 255, green: 219 / 255, blue: 178 / 255, opacity: 0.95),
        textSecondary: Color(
            .sRGB, red: 189 / 255, green: 174 / 255, blue: 147 / 255, opacity: 0.80),
        textMuted: Color(.sRGB, red: 146 / 255, green: 131 / 255, blue: 116 / 255, opacity: 0.88),
        errorRose: Color(.sRGB, red: 251 / 255, green: 73 / 255, blue: 52 / 255, opacity: 1),
        diffGreen: Color(.sRGB, red: 184 / 255, green: 187 / 255, blue: 38 / 255, opacity: 0.95),
        diffRed: Color(.sRGB, red: 251 / 255, green: 73 / 255, blue: 52 / 255, opacity: 0.95),
        nsCanvas: NSColor(srgbRed: 40 / 255, green: 40 / 255, blue: 40 / 255, alpha: 1),
        nsTextPrimary: NSColor(
            srgbRed: 235 / 255, green: 219 / 255, blue: 178 / 255, alpha: 0.95),
        nsLinkUnderlineColor: NSColor(
            srgbRed: 189 / 255, green: 174 / 255, blue: 147 / 255, alpha: 0.70)
    )

    // MARK: - Light Themes

    static let conchPearl = ConchPalette(
        colorScheme: .light,
        nsAppearanceName: .aqua,
        dragShadowOpacity: 0.14,
        popoverShadowOpacity: 0.14,
        canvas: Color(.sRGB, red: 250 / 255, green: 248 / 255, blue: 246 / 255, opacity: 1),
        sidebar: Color(.sRGB, red: 241 / 255, green: 236 / 255, blue: 232 / 255, opacity: 1),
        elevated: Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 1),
        hairline: Color(.sRGB, red: 61 / 255, green: 53 / 255, blue: 82 / 255, opacity: 0.11),
        hairlineElevated: Color(
            .sRGB, red: 61 / 255, green: 53 / 255, blue: 82 / 255, opacity: 0.21),
        activeRow: Color(.sRGB, red: 61 / 255, green: 53 / 255, blue: 82 / 255, opacity: 0.08),
        hoverRow: Color(.sRGB, red: 61 / 255, green: 53 / 255, blue: 82 / 255, opacity: 0.045),
        textPrimary: Color(.sRGB, red: 35 / 255, green: 31 / 255, blue: 48 / 255, opacity: 0.95),
        textSecondary: Color(.sRGB, red: 84 / 255, green: 77 / 255, blue: 104 / 255, opacity: 0.86),
        textMuted: Color(.sRGB, red: 132 / 255, green: 125 / 255, blue: 153 / 255, opacity: 0.86),
        errorRose: Color(.sRGB, red: 196 / 255, green: 61 / 255, blue: 103 / 255, opacity: 1),
        diffGreen: Color(.sRGB, red: 31 / 255, green: 124 / 255, blue: 90 / 255, opacity: 0.95),
        diffRed: Color(.sRGB, red: 196 / 255, green: 61 / 255, blue: 103 / 255, opacity: 0.95),
        nsCanvas: NSColor(srgbRed: 250 / 255, green: 248 / 255, blue: 246 / 255, alpha: 1),
        nsTextPrimary: NSColor(
            srgbRed: 35 / 255, green: 31 / 255, blue: 48 / 255, alpha: 0.95),
        nsLinkUnderlineColor: NSColor(
            srgbRed: 61 / 255, green: 53 / 255, blue: 82 / 255, alpha: 0.55)
    )

    static let tomorrowLight = ConchPalette(
        colorScheme: .light,
        nsAppearanceName: .aqua,
        dragShadowOpacity: 0.14,
        popoverShadowOpacity: 0.14,
        canvas: Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 1),
        sidebar: Color(.sRGB, red: 243 / 255, green: 243 / 255, blue: 243 / 255, opacity: 1),
        elevated: Color(.sRGB, red: 239 / 255, green: 239 / 255, blue: 239 / 255, opacity: 1),
        hairline: Color(.sRGB, red: 77 / 255, green: 77 / 255, blue: 76 / 255, opacity: 0.11),
        hairlineElevated: Color(
            .sRGB, red: 77 / 255, green: 77 / 255, blue: 76 / 255, opacity: 0.21),
        activeRow: Color(.sRGB, red: 77 / 255, green: 77 / 255, blue: 76 / 255, opacity: 0.08),
        hoverRow: Color(.sRGB, red: 77 / 255, green: 77 / 255, blue: 76 / 255, opacity: 0.045),
        textPrimary: Color(.sRGB, red: 77 / 255, green: 77 / 255, blue: 76 / 255, opacity: 0.96),
        textSecondary: Color(.sRGB, red: 77 / 255, green: 77 / 255, blue: 76 / 255, opacity: 0.76),
        textMuted: Color(.sRGB, red: 142 / 255, green: 144 / 255, blue: 140 / 255, opacity: 0.92),
        errorRose: Color(.sRGB, red: 200 / 255, green: 40 / 255, blue: 41 / 255, opacity: 1),
        diffGreen: Color(.sRGB, red: 113 / 255, green: 140 / 255, blue: 0, opacity: 0.95),
        diffRed: Color(.sRGB, red: 200 / 255, green: 40 / 255, blue: 41 / 255, opacity: 0.95),
        nsCanvas: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
        nsTextPrimary: NSColor(
            srgbRed: 77 / 255, green: 77 / 255, blue: 76 / 255, alpha: 0.96),
        nsLinkUnderlineColor: NSColor(
            srgbRed: 77 / 255, green: 77 / 255, blue: 76 / 255, alpha: 0.55)
    )

    static let tokyoNightDay = ConchPalette(
        colorScheme: .light,
        nsAppearanceName: .aqua,
        dragShadowOpacity: 0.14,
        popoverShadowOpacity: 0.14,
        canvas: Color(.sRGB, red: 225 / 255, green: 226 / 255, blue: 231 / 255, opacity: 1),
        sidebar: Color(.sRGB, red: 208 / 255, green: 213 / 255, blue: 227 / 255, opacity: 1),
        elevated: Color(.sRGB, red: 235 / 255, green: 236 / 255, blue: 239 / 255, opacity: 1),
        hairline: Color(.sRGB, red: 55 / 255, green: 96 / 255, blue: 191 / 255, opacity: 0.12),
        hairlineElevated: Color(
            .sRGB, red: 55 / 255, green: 96 / 255, blue: 191 / 255, opacity: 0.22),
        activeRow: Color(.sRGB, red: 55 / 255, green: 96 / 255, blue: 191 / 255, opacity: 0.09),
        hoverRow: Color(.sRGB, red: 55 / 255, green: 96 / 255, blue: 191 / 255, opacity: 0.05),
        textPrimary: Color(.sRGB, red: 55 / 255, green: 96 / 255, blue: 191 / 255, opacity: 0.96),
        textSecondary: Color(.sRGB, red: 97 / 255, green: 114 / 255, blue: 176 / 255, opacity: 0.88),
        textMuted: Color(.sRGB, red: 97 / 255, green: 114 / 255, blue: 176 / 255, opacity: 0.62),
        errorRose: Color(.sRGB, red: 245 / 255, green: 42 / 255, blue: 101 / 255, opacity: 1),
        diffGreen: Color(.sRGB, red: 88 / 255, green: 117 / 255, blue: 57 / 255, opacity: 0.95),
        diffRed: Color(.sRGB, red: 245 / 255, green: 42 / 255, blue: 101 / 255, opacity: 0.95),
        nsCanvas: NSColor(srgbRed: 225 / 255, green: 226 / 255, blue: 231 / 255, alpha: 1),
        nsTextPrimary: NSColor(
            srgbRed: 55 / 255, green: 96 / 255, blue: 191 / 255, alpha: 0.96),
        nsLinkUnderlineColor: NSColor(
            srgbRed: 55 / 255, green: 96 / 255, blue: 191 / 255, alpha: 0.55)
    )

    static let catppuccinLatte = ConchPalette(
        colorScheme: .light,
        nsAppearanceName: .aqua,
        dragShadowOpacity: 0.14,
        popoverShadowOpacity: 0.14,
        canvas: Color(.sRGB, red: 239 / 255, green: 241 / 255, blue: 245 / 255, opacity: 1),
        sidebar: Color(.sRGB, red: 230 / 255, green: 233 / 255, blue: 239 / 255, opacity: 1),
        elevated: Color(.sRGB, red: 247 / 255, green: 248 / 255, blue: 251 / 255, opacity: 1),
        hairline: Color(.sRGB, red: 76 / 255, green: 79 / 255, blue: 105 / 255, opacity: 0.12),
        hairlineElevated: Color(
            .sRGB, red: 76 / 255, green: 79 / 255, blue: 105 / 255, opacity: 0.22),
        activeRow: Color(.sRGB, red: 76 / 255, green: 79 / 255, blue: 105 / 255, opacity: 0.09),
        hoverRow: Color(.sRGB, red: 76 / 255, green: 79 / 255, blue: 105 / 255, opacity: 0.045),
        textPrimary: Color(.sRGB, red: 76 / 255, green: 79 / 255, blue: 105 / 255, opacity: 0.96),
        textSecondary: Color(.sRGB, red: 92 / 255, green: 95 / 255, blue: 119 / 255, opacity: 0.78),
        textMuted: Color(.sRGB, red: 108 / 255, green: 111 / 255, blue: 133 / 255, opacity: 0.62),
        errorRose: Color(.sRGB, red: 210 / 255, green: 15 / 255, blue: 57 / 255, opacity: 1),
        diffGreen: Color(.sRGB, red: 64 / 255, green: 160 / 255, blue: 43 / 255, opacity: 0.95),
        diffRed: Color(.sRGB, red: 210 / 255, green: 15 / 255, blue: 57 / 255, opacity: 0.95),
        nsCanvas: NSColor(srgbRed: 239 / 255, green: 241 / 255, blue: 245 / 255, alpha: 1),
        nsTextPrimary: NSColor(
            srgbRed: 76 / 255, green: 79 / 255, blue: 105 / 255, alpha: 0.96),
        nsLinkUnderlineColor: NSColor(
            srgbRed: 76 / 255, green: 79 / 255, blue: 105 / 255, alpha: 0.55)
    )

    static let alucard = ConchPalette(
        colorScheme: .light,
        nsAppearanceName: .aqua,
        dragShadowOpacity: 0.14,
        popoverShadowOpacity: 0.14,
        canvas: Color(.sRGB, red: 255 / 255, green: 251 / 255, blue: 235 / 255, opacity: 1),
        sidebar: Color(.sRGB, red: 236 / 255, green: 233 / 255, blue: 223 / 255, opacity: 1),
        elevated: Color(.sRGB, red: 239 / 255, green: 237 / 255, blue: 220 / 255, opacity: 1),
        hairline: Color(.sRGB, red: 108 / 255, green: 102 / 255, blue: 75 / 255, opacity: 0.16),
        hairlineElevated: Color(
            .sRGB, red: 108 / 255, green: 102 / 255, blue: 75 / 255, opacity: 0.28),
        activeRow: Color(.sRGB, red: 108 / 255, green: 102 / 255, blue: 75 / 255, opacity: 0.10),
        hoverRow: Color(.sRGB, red: 108 / 255, green: 102 / 255, blue: 75 / 255, opacity: 0.055),
        textPrimary: Color(.sRGB, red: 31 / 255, green: 31 / 255, blue: 31 / 255, opacity: 0.96),
        textSecondary: Color(.sRGB, red: 31 / 255, green: 31 / 255, blue: 31 / 255, opacity: 0.74),
        textMuted: Color(.sRGB, red: 108 / 255, green: 102 / 255, blue: 75 / 255, opacity: 0.88),
        errorRose: Color(.sRGB, red: 203 / 255, green: 58 / 255, blue: 42 / 255, opacity: 1),
        diffGreen: Color(.sRGB, red: 20 / 255, green: 113 / 255, blue: 10 / 255, opacity: 0.95),
        diffRed: Color(.sRGB, red: 203 / 255, green: 58 / 255, blue: 42 / 255, opacity: 0.95),
        nsCanvas: NSColor(srgbRed: 255 / 255, green: 251 / 255, blue: 235 / 255, alpha: 1),
        nsTextPrimary: NSColor(
            srgbRed: 31 / 255, green: 31 / 255, blue: 31 / 255, alpha: 0.96),
        nsLinkUnderlineColor: NSColor(
            srgbRed: 31 / 255, green: 31 / 255, blue: 31 / 255, alpha: 0.55)
    )

    static let lightOwl = ConchPalette(
        colorScheme: .light,
        nsAppearanceName: .aqua,
        dragShadowOpacity: 0.14,
        popoverShadowOpacity: 0.14,
        canvas: Color(.sRGB, red: 251 / 255, green: 251 / 255, blue: 251 / 255, opacity: 1),
        sidebar: Color(.sRGB, red: 240 / 255, green: 240 / 255, blue: 240 / 255, opacity: 1),
        elevated: Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 1),
        hairline: Color(.sRGB, red: 64 / 255, green: 63 / 255, blue: 83 / 255, opacity: 0.11),
        hairlineElevated: Color(
            .sRGB, red: 64 / 255, green: 63 / 255, blue: 83 / 255, opacity: 0.21),
        activeRow: Color(.sRGB, red: 64 / 255, green: 63 / 255, blue: 83 / 255, opacity: 0.08),
        hoverRow: Color(.sRGB, red: 64 / 255, green: 63 / 255, blue: 83 / 255, opacity: 0.045),
        textPrimary: Color(.sRGB, red: 64 / 255, green: 63 / 255, blue: 83 / 255, opacity: 0.96),
        textSecondary: Color(.sRGB, red: 64 / 255, green: 63 / 255, blue: 83 / 255, opacity: 0.76),
        textMuted: Color(.sRGB, red: 152 / 255, green: 159 / 255, blue: 177 / 255, opacity: 0.95),
        errorRose: Color(.sRGB, red: 222 / 255, green: 61 / 255, blue: 59 / 255, opacity: 1),
        diffGreen: Color(.sRGB, red: 8 / 255, green: 145 / 255, blue: 106 / 255, opacity: 0.95),
        diffRed: Color(.sRGB, red: 222 / 255, green: 61 / 255, blue: 59 / 255, opacity: 0.95),
        nsCanvas: NSColor(srgbRed: 251 / 255, green: 251 / 255, blue: 251 / 255, alpha: 1),
        nsTextPrimary: NSColor(
            srgbRed: 64 / 255, green: 63 / 255, blue: 83 / 255, alpha: 0.96),
        nsLinkUnderlineColor: NSColor(
            srgbRed: 64 / 255, green: 63 / 255, blue: 83 / 255, alpha: 0.55)
    )

    static let gruvboxLight = ConchPalette(
        colorScheme: .light,
        nsAppearanceName: .aqua,
        dragShadowOpacity: 0.14,
        popoverShadowOpacity: 0.14,
        canvas: Color(.sRGB, red: 251 / 255, green: 241 / 255, blue: 199 / 255, opacity: 1),
        sidebar: Color(.sRGB, red: 235 / 255, green: 219 / 255, blue: 178 / 255, opacity: 1),
        elevated: Color(.sRGB, red: 249 / 255, green: 245 / 255, blue: 215 / 255, opacity: 1),
        hairline: Color(.sRGB, red: 60 / 255, green: 56 / 255, blue: 54 / 255, opacity: 0.12),
        hairlineElevated: Color(
            .sRGB, red: 60 / 255, green: 56 / 255, blue: 54 / 255, opacity: 0.22),
        activeRow: Color(.sRGB, red: 60 / 255, green: 56 / 255, blue: 54 / 255, opacity: 0.085),
        hoverRow: Color(.sRGB, red: 60 / 255, green: 56 / 255, blue: 54 / 255, opacity: 0.045),
        textPrimary: Color(.sRGB, red: 60 / 255, green: 56 / 255, blue: 54 / 255, opacity: 0.96),
        textSecondary: Color(.sRGB, red: 80 / 255, green: 73 / 255, blue: 69 / 255, opacity: 0.82),
        textMuted: Color(.sRGB, red: 124 / 255, green: 111 / 255, blue: 100 / 255, opacity: 0.82),
        errorRose: Color(.sRGB, red: 157 / 255, green: 0, blue: 6 / 255, opacity: 1),
        diffGreen: Color(.sRGB, red: 121 / 255, green: 116 / 255, blue: 14 / 255, opacity: 0.95),
        diffRed: Color(.sRGB, red: 157 / 255, green: 0, blue: 6 / 255, opacity: 0.95),
        nsCanvas: NSColor(srgbRed: 251 / 255, green: 241 / 255, blue: 199 / 255, alpha: 1),
        nsTextPrimary: NSColor(
            srgbRed: 60 / 255, green: 56 / 255, blue: 54 / 255, alpha: 0.96),
        nsLinkUnderlineColor: NSColor(
            srgbRed: 60 / 255, green: 56 / 255, blue: 54 / 255, alpha: 0.55)
    )

    // MARK: - Automatic Custom Theme Derivation

    static func derived(from theme: CustomTheme) -> ConchPalette {
        typealias RGB = (red: Double, green: Double, blue: Double)
        let isLight = theme.isLight
        let fallbackBG: RGB =
            isLight
            ? (250.0 / 255.0, 248.0 / 255.0, 246.0 / 255.0)
            : (22.0 / 255.0, 21.0 / 255.0, 32.0 / 255.0)
        let fallbackFG: RGB =
            isLight
            ? (35.0 / 255.0, 31.0 / 255.0, 48.0 / 255.0)
            : (230.0 / 255.0, 228.0 / 255.0, 240.0 / 255.0)
        let fallbackRed: RGB =
            isLight
            ? (196.0 / 255.0, 61.0 / 255.0, 103.0 / 255.0)
            : (244.0 / 255.0, 106.0 / 255.0, 155.0 / 255.0)
        let fallbackGreen: RGB =
            isLight
            ? (31.0 / 255.0, 124.0 / 255.0, 90.0 / 255.0)
            : (124.0 / 255.0, 224.0 / 255.0, 184.0 / 255.0)

        let bg: RGB = CustomTheme.rgbComponents(fromHex: theme.background) ?? fallbackBG
        let fg: RGB = CustomTheme.rgbComponents(fromHex: theme.foreground) ?? fallbackFG
        let ansiRed: RGB =
            (theme.ansi.indices.contains(1) ? CustomTheme.rgbComponents(fromHex: theme.ansi[1]) : nil)
            ?? fallbackRed
        let ansiGreen: RGB =
            (theme.ansi.indices.contains(2) ? CustomTheme.rgbComponents(fromHex: theme.ansi[2]) : nil)
            ?? fallbackGreen

        func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB {
            (
                red: min(max(a.red + (b.red - a.red) * t, 0), 1),
                green: min(max(a.green + (b.green - a.green) * t, 0), 1),
                blue: min(max(a.blue + (b.blue - a.blue) * t, 0), 1)
            )
        }

        func swiftColor(_ rgb: RGB, opacity: Double = 1) -> Color {
            Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue, opacity: opacity)
        }

        let bgLuminance = CustomTheme.relativeLuminance(hex: theme.background)
        let sidebarRGB: RGB
        let elevatedRGB: RGB

        if isLight {
            sidebarRGB = mix(bg, fg, 0.06)
            if bgLuminance > 0.95 {
                elevatedRGB = mix(bg, fg, 0.04)
            } else {
                elevatedRGB = mix(bg, (1, 1, 1), 0.45)
            }
        } else {
            if bgLuminance < 0.005 {
                sidebarRGB = mix(bg, fg, 0.035)
            } else {
                sidebarRGB = mix(bg, (0, 0, 0), 0.22)
            }
            elevatedRGB = mix(bg, fg, 0.075)
        }

        return ConchPalette(
            colorScheme: isLight ? .light : .dark,
            nsAppearanceName: isLight ? .aqua : .darkAqua,
            dragShadowOpacity: isLight ? 0.14 : 0.35,
            popoverShadowOpacity: isLight ? 0.14 : 0.45,
            canvas: swiftColor(bg),
            sidebar: swiftColor(sidebarRGB),
            elevated: swiftColor(elevatedRGB),
            hairline: swiftColor(fg, opacity: isLight ? 0.12 : 0.085),
            hairlineElevated: swiftColor(fg, opacity: isLight ? 0.22 : 0.15),
            activeRow: swiftColor(fg, opacity: isLight ? 0.085 : 0.08),
            hoverRow: swiftColor(fg, opacity: 0.045),
            textPrimary: swiftColor(fg, opacity: isLight ? 0.96 : 0.95),
            textSecondary: swiftColor(fg, opacity: isLight ? 0.76 : 0.72),
            textMuted: swiftColor(fg, opacity: isLight ? 0.56 : 0.46),
            errorRose: swiftColor(ansiRed),
            diffGreen: swiftColor(ansiGreen, opacity: 0.95),
            diffRed: swiftColor(ansiRed, opacity: 0.95),
            nsCanvas: NSColor(srgbRed: bg.red, green: bg.green, blue: bg.blue, alpha: 1),
            nsTextPrimary: NSColor(
                srgbRed: fg.red, green: fg.green, blue: fg.blue, alpha: isLight ? 0.96 : 0.95),
            nsLinkUnderlineColor: NSColor(
                srgbRed: fg.red, green: fg.green, blue: fg.blue, alpha: isLight ? 0.55 : 0.70)
        )
    }
}

// MARK: - Environment

private struct ConchPaletteKey: EnvironmentKey {
    static let defaultValue: ConchPalette = .conchAbyss
}

extension EnvironmentValues {
    var conchPalette: ConchPalette {
        get { self[ConchPaletteKey.self] }
        set { self[ConchPaletteKey.self] = newValue }
    }
}

// MARK: - Theme Constants & Lookup

enum ConchTheme {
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
        case .conchAbyss: .conchAbyss
        case .ghosttyDark: .ghosttyDark
        case .tokyoNight: .tokyoNight
        case .catppuccinMocha: .catppuccinMocha
        case .dracula: .dracula
        case .nightOwl: .nightOwl
        case .gruvboxDark: .gruvboxDark
        case .conchPearl: .conchPearl
        case .tomorrowLight: .tomorrowLight
        case .tokyoNightDay: .tokyoNightDay
        case .catppuccinLatte: .catppuccinLatte
        case .alucard: .alucard
        case .lightOwl: .lightOwl
        case .gruvboxLight: .gruvboxLight
        }
    }

    nonisolated static func palette(for resolved: ResolvedConchTheme) -> ConchPalette {
        switch resolved {
        case .builtIn(let preset): palette(for: preset)
        case .custom(let custom): .derived(from: custom)
        }
    }
}
