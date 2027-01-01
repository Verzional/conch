import AppKit
import GhosttyTerminal
import SwiftUI

enum TerminalConfigAdapter {
    nonisolated static let windowPaddingX: CGFloat = 10
    nonisolated static let windowPaddingY: CGFloat = 6
    nonisolated static let windowPaddingBottom: CGFloat = 0

    /// Resolves a guaranteed fixed-pitch `NSFont` matching the user's configured terminal font.
    /// Never passes `"SF Mono"` to `NSFont(name:size:)` (which fails on macOS and falls back
    /// to proportional SF Pro); always falls back to `NSFont.monospacedSystemFont`.
    static func monospacedNSFont(
        for config: ConchConfig,
        size overrideSize: CGFloat? = nil,
        weight: NSFont.Weight = .regular
    ) -> NSFont {
        let resolvedSize = overrideSize ?? CGFloat(ConchConfig.clampedFontSize(config.fontSize))
        let family = config.normalizedFontFamily

        if family.isEmpty || family.caseInsensitiveCompare("SF Mono") == .orderedSame {
            return NSFont.monospacedSystemFont(ofSize: resolvedSize, weight: weight)
        }

        let fontManagerWeight: Int
        switch weight {
        case .bold, .heavy, .black: fontManagerWeight = 9
        case .semibold: fontManagerWeight = 8
        case .medium: fontManagerWeight = 6
        default: fontManagerWeight = 5
        }
        if let familyFont = NSFontManager.shared.font(
            withFamily: family,
            traits: [],
            weight: fontManagerWeight,
            size: resolvedSize
        ),
            familyFont.isFixedPitch
                || familyFont.familyName?.caseInsensitiveCompare(family) == .orderedSame
        {
            return familyFont
        }

        if let directFont = NSFont(name: family, size: resolvedSize),
            directFont.isFixedPitch
                || directFont.familyName?.caseInsensitiveCompare(family) == .orderedSame
        {
            return directFont
        }

        let descriptor = NSFontDescriptor(fontAttributes: [.family: family])
        if let descriptorFont = NSFont(descriptor: descriptor, size: resolvedSize),
            descriptorFont.familyName?.caseInsensitiveCompare(family) == .orderedSame,
            descriptorFont.isFixedPitch
        {
            return descriptorFont
        }

        return NSFont.monospacedSystemFont(ofSize: resolvedSize, weight: weight)
    }

    static func monospacedFont(
        for config: ConchConfig,
        size overrideSize: CGFloat? = nil,
        weight: NSFont.Weight = .regular
    ) -> Font {
        let resolvedSize = overrideSize ?? CGFloat(ConchConfig.clampedFontSize(config.fontSize))
        let family = config.normalizedFontFamily
        if family.isEmpty || family.caseInsensitiveCompare("SF Mono") == .orderedSame {
            return .system(
                size: resolvedSize,
                weight: weight == .regular ? .regular : .medium,
                design: .monospaced
            )
        }
        return Font(monospacedNSFont(for: config, size: resolvedSize, weight: weight))
    }

    static func backgroundHex(for preset: ConchThemePreset) -> String {
        spec(for: preset).background
    }

    static func backgroundHex(for resolved: ResolvedConchTheme) -> String {
        switch resolved {
        case .builtIn(let preset):
            return backgroundHex(for: preset)
        case .custom(let custom):
            return stripLeadingHash(custom.background)
        }
    }

    static func backgroundRGB(for preset: ConchThemePreset) -> (
        red: Double, green: Double, blue: Double
    ) {
        rgb(fromHex: spec(for: preset).background)
    }

    static func backgroundRGB(for resolved: ResolvedConchTheme) -> (
        red: Double, green: Double, blue: Double
    ) {
        rgb(fromHex: backgroundHex(for: resolved))
    }

    static func backgroundColor(
        for config: ConchConfig,
        theme: ConchThemePreset? = nil
    ) -> Color {
        backgroundColor(for: config, theme: .builtIn(theme ?? config.theme))
    }

    static func backgroundColor(
        for config: ConchConfig,
        theme: ResolvedConchTheme
    ) -> Color {
        let components = backgroundRGB(for: theme)
        return Color(
            .sRGB,
            red: components.red,
            green: components.green,
            blue: components.blue,
            opacity: 1
        )
    }

    static func backgroundNSColor(
        for config: ConchConfig,
        theme: ConchThemePreset? = nil
    ) -> NSColor {
        backgroundNSColor(for: config, theme: .builtIn(theme ?? config.theme))
    }

    static func backgroundNSColor(
        for config: ConchConfig,
        theme: ResolvedConchTheme
    ) -> NSColor {
        let components = backgroundRGB(for: theme)
        return NSColor(
            srgbRed: components.red,
            green: components.green,
            blue: components.blue,
            alpha: 1
        )
    }

    static func backgroundCGColor(
        for config: ConchConfig,
        theme: ConchThemePreset? = nil
    ) -> CGColor {
        backgroundNSColor(for: config, theme: theme).cgColor
    }

    static func backgroundCGColor(
        for config: ConchConfig,
        theme: ResolvedConchTheme
    ) -> CGColor {
        backgroundNSColor(for: config, theme: theme).cgColor
    }

    static func terminalTheme(
        for config: ConchConfig,
        theme: ConchThemePreset? = nil
    ) -> TerminalTheme {
        terminalTheme(for: config, theme: .builtIn(theme ?? config.theme))
    }

    static func terminalTheme(
        for config: ConchConfig,
        theme: ResolvedConchTheme
    ) -> TerminalTheme {
        let palette = paletteConfiguration(for: theme)
        return TerminalTheme(light: palette, dark: palette)
    }

    static func terminalConfiguration(
        for config: ConchConfig,
        theme: ConchThemePreset? = nil
    ) -> TerminalConfiguration {
        terminalConfiguration(for: config, theme: .builtIn(theme ?? config.theme))
    }

    static let backgroundBlurRadius: Int = 20

    static func ghosttyCursorStyle(for style: CursorStyle) -> TerminalCursorStyle {
        switch style {
        case .block: .block
        case .bar: .bar
        case .underline: .underline
        }
    }

    static func resolvedFontFeatures(for config: ConchConfig) -> [String] {
        let userFeatures = config.normalizedFontFeatures
        guard !config.fontLigatures else {
            return userFeatures
        }
        let overriddenTags = Set(userFeatures.map(normalizedFeatureTagName))
        var features: [String] = []
        for tag in ["calt", "liga", "dlig"] where !overriddenTags.contains(tag) {
            features.append("-\(tag)")
        }
        features.append(contentsOf: userFeatures)
        return features
    }

    static func resolvedBackgroundOpacity(for config: ConchConfig) -> Double {
        ConchConfig.clampedBackgroundOpacity(config.backgroundOpacity)
    }

    static func resolvedBackgroundBlurRadius(for config: ConchConfig) -> Int {
        config.backgroundBlur && !config.isOpaqueBackground ? backgroundBlurRadius : 0
    }

    private static func normalizedFeatureTagName(_ entry: String) -> String {
        var trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasPrefix("+") || trimmed.hasPrefix("-") {
            trimmed.removeFirst()
        }
        let endIndex =
            trimmed.firstIndex(where: { $0 == "=" || $0 == "[" || $0.isWhitespace })
            ?? trimmed.endIndex
        return String(trimmed[..<endIndex]).lowercased()
    }

    static func terminalConfiguration(
        for config: ConchConfig,
        theme: ResolvedConchTheme
    ) -> TerminalConfiguration {
        TerminalConfiguration { builder in
            builder.withFontFamily(config.normalizedFontFamily)
            builder.withFontSize(Float(ConchConfig.clampedFontSize(config.fontSize)))
            builder.withCursorStyle(ghosttyCursorStyle(for: config.cursorStyle))
            builder.withCursorStyleBlink(config.cursorBlink)
            for feature in resolvedFontFeatures(for: config) {
                builder.withCustom("font-feature", feature)
            }
            let lineHeightDelta = config.lineHeightAdjustmentPercent
            if lineHeightDelta != 0 {
                builder.withCustom("adjust-cell-height", "\(lineHeightDelta)%")
            }
            builder.withBackgroundOpacity(resolvedBackgroundOpacity(for: config))
            let blurRadius = resolvedBackgroundBlurRadius(for: config)
            if blurRadius > 0 {
                builder.withBackgroundBlur(blurRadius)
            }
            builder.withWindowPaddingX(Int(windowPaddingX))
            builder.withCustom(
                "window-padding-y",
                "\(Int(windowPaddingY)),\(Int(windowPaddingBottom))"
            )
            builder.withCustom("link-url", "true")
            builder.withCustom("link-previews", "true")
            builder.withCustom("macos-option-as-alt", config.optionAsAlt.rawValue)
            builder.withCustom("copy-on-select", config.copyOnSelect ? "clipboard" : "false")
            builder.withCustom("minimum-contrast", theme.isLight ? "3" : "1")
        }
    }

    private static func paletteConfiguration(
        for resolved: ResolvedConchTheme
    ) -> TerminalConfiguration {
        switch resolved {
        case .builtIn(let preset):
            return paletteConfiguration(for: preset)
        case .custom(let custom):
            return paletteConfiguration(for: custom)
        }
    }

    private static func paletteConfiguration(for preset: ConchThemePreset) -> TerminalConfiguration {
        let spec = spec(for: preset)
        return TerminalConfiguration { builder in
            builder.withBackground(spec.background)
            builder.withForeground(spec.foreground)
            builder.withCursorColor(spec.cursor)
            builder.withSelectionBackground(spec.selection)
            for (index, color) in spec.ansi.enumerated() {
                builder.withPalette(index, color: "#\(color)")
            }
        }
    }

    private static func paletteConfiguration(for custom: CustomTheme) -> TerminalConfiguration {
        TerminalConfiguration { builder in
            builder.withBackground(stripLeadingHash(custom.background))
            builder.withForeground(stripLeadingHash(custom.foreground))
            builder.withCursorColor(stripLeadingHash(custom.cursor))
            builder.withSelectionBackground(stripLeadingHash(custom.selectionBackground))
            if let selectionForeground = custom.selectionForeground {
                builder.withCustom("selection-foreground", selectionForeground)
            }
            for (index, color) in custom.ansi.enumerated() {
                builder.withPalette(index, color: color)
            }
        }
    }

    private static func stripLeadingHash(_ hex: String) -> String {
        hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
    }

    private static func rgb(fromHex hex: String) -> (red: Double, green: Double, blue: Double) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else {
            return (22.0 / 255.0, 21.0 / 255.0, 32.0 / 255.0)
        }
        let red = Double((value >> 16) & 0xFF) / 255.0
        let green = Double((value >> 8) & 0xFF) / 255.0
        let blue = Double(value & 0xFF) / 255.0
        return (red, green, blue)
    }

    private struct ThemeSpec {
        let background: String
        let foreground: String
        let cursor: String
        let selection: String
        let ansi: [String]
    }

    private static func spec(for preset: ConchThemePreset) -> ThemeSpec {
        switch preset {
        case .conchAbyss:
            ThemeSpec(
                background: "161520",
                foreground: "E6E4F0",
                cursor: "E892D0",
                selection: "2B2840",
                ansi: [
                    "111019", "F46A9B", "7CE0B8", "F2C98A", "84A9FF", "D79BFF", "78D8F0", "D0CEE0",
                    "63607A", "FF85B3", "98F0CD", "FBE0AE", "A3C0FF", "E8B5FF", "9AE6FA", "F4F3FA",
                ]
            )
        case .ghosttyDark:
            ThemeSpec(
                background: "282C34",
                foreground: "FFFFFF",
                cursor: "FFFFFF",
                selection: "3E4451",
                ansi: [
                    "1D1F21", "CC6566", "B6BD68", "F0C674", "82A2BE", "B294BB", "8ABEB7", "C4C8C6",
                    "666666", "D54E53", "B9CA4B", "E7C547", "7AA6DA", "C397D8", "70C0B1", "EAEAEA",
                ]
            )
        case .tokyoNight:
            ThemeSpec(
                background: "1A1B26",
                foreground: "C0CAF5",
                cursor: "C0CAF5",
                selection: "283457",
                ansi: [
                    "15161E", "F7768E", "9ECE6A", "E0AF68", "7AA2F7", "BB9AF7", "7DCFFF", "A9B1D6",
                    "414868", "F7768E", "9ECE6A", "E0AF68", "7AA2F7", "BB9AF7", "7DCFFF", "C0CAF5",
                ]
            )
        case .catppuccinMocha:
            ThemeSpec(
                background: "1E1E2E",
                foreground: "CDD6F4",
                cursor: "F5E0DC",
                selection: "585B70",
                ansi: [
                    "45475A", "F38BA8", "A6E3A1", "F9E2AF", "89B4FA", "F5C2E7", "94E2D5", "BAC2DE",
                    "585B70", "F38BA8", "A6E3A1", "F9E2AF", "89B4FA", "F5C2E7", "94E2D5", "A6ADC8",
                ]
            )
        case .dracula:
            ThemeSpec(
                background: "282A36",
                foreground: "F8F8F2",
                cursor: "F8F8F2",
                selection: "44475A",
                ansi: [
                    "21222C", "FF5555", "50FA7B", "F1FA8C", "BD93F9", "FF79C6", "8BE9FD", "F8F8F2",
                    "6272A4", "FF6E6E", "69FF94", "FFFFA5", "D6ACFF", "FF92DF", "A4FFFF", "FFFFFF",
                ]
            )
        case .nightOwl:
            ThemeSpec(
                background: "011627",
                foreground: "D6DEEB",
                cursor: "80A4C2",
                selection: "1D3B53",
                ansi: [
                    "011627", "EF5350", "22DA6E", "C5E478", "82AAFF", "C792EA", "21C7A8", "FFFFFF",
                    "575656", "EF5350", "22DA6E", "FFEB95", "82AAFF", "C792EA", "7FDBCA", "FFFFFF",
                ]
            )
        case .gruvboxDark:
            ThemeSpec(
                background: "282828",
                foreground: "EBDBB2",
                cursor: "EBDBB2",
                selection: "504945",
                ansi: [
                    "282828", "CC241D", "98971A", "D79921", "458588", "B16286", "689D6A", "A89984",
                    "928374", "FB4934", "B8BB26", "FABD2F", "83A598", "D3869B", "8EC07C", "EBDBB2",
                ]
            )
        case .conchPearl:
            ThemeSpec(
                background: "FAF8F6",
                foreground: "231F30",
                cursor: "B94B8B",
                selection: "E4DDEC",
                ansi: [
                    "231F30", "C43D67", "1F7C5A", "9E6816", "3960B8", "7E49B3", "18798E", "6A6478",
                    "7E778F", "DB4C78", "28916A", "B57A1E", "4A73CF", "935CC9", "208FA6", "161520",
                ]
            )
        case .tomorrowLight:
            ThemeSpec(
                background: "FFFFFF",
                foreground: "4D4D4C",
                cursor: "4D4D4C",
                selection: "D6D6D6",
                ansi: [
                    "000000", "C82829", "718C00", "EAB700", "4271AE", "8959A8", "3E999F", "D6D6D6",
                    "8E908C", "C82829", "718C00", "F5871F", "4271AE", "8959A8", "3E999F", "4D4D4C",
                ]
            )
        case .tokyoNightDay:
            ThemeSpec(
                background: "E1E2E7",
                foreground: "3760BF",
                cursor: "3760BF",
                selection: "B7C1E3",
                ansi: [
                    "E9E9ED", "F52A65", "587539", "8C6C3E", "2E7DE9", "9854F1", "007197", "6172B0",
                    "A1A6C5", "F52A65", "587539", "8C6C3E", "2E7DE9", "9854F1", "007197", "3760BF",
                ]
            )
        case .catppuccinLatte:
            ThemeSpec(
                background: "EFF1F5",
                foreground: "4C4F69",
                cursor: "DC8A78",
                selection: "ACB0BE",
                ansi: [
                    "5C5F77", "D20F39", "40A02B", "DF8E1D", "1E66F5", "EA76CB", "179299", "ACB0BE",
                    "6C6F85", "DE293E", "49AF3D", "EEA02D", "456EFF", "FE85D8", "2D9FA8", "BCC0CC",
                ]
            )
        case .alucard:
            ThemeSpec(
                background: "FFFBEB",
                foreground: "1F1F1F",
                cursor: "1F1F1F",
                selection: "CFCFDE",
                ansi: [
                    "FFFBEB", "CB3A2A", "14710A", "846E15", "644AC9", "A3144D", "036A96", "1F1F1F",
                    "6C664B", "D74C3D", "198D0C", "9E841A", "7862D0", "BF185A", "047FB4", "2C2B31",
                ]
            )
        case .lightOwl:
            ThemeSpec(
                background: "FBFBFB",
                foreground: "403F53",
                cursor: "90A7B2",
                selection: "E0E0E0",
                ansi: [
                    "403F53", "DE3D3B", "08916A", "DAAA01", "288ED7", "D6438A", "2AA298", "989FB1",
                    "403F53", "DE3D3B", "08916A", "DAAA01", "288ED7", "D6438A", "2AA298", "989FB1",
                ]
            )
        case .gruvboxLight:
            ThemeSpec(
                background: "FBF1C7",
                foreground: "3C3836",
                cursor: "3C3836",
                selection: "D5C4A1",
                ansi: [
                    "FBF1C7", "CC241D", "98971A", "D79921", "458588", "B16286", "689D6A", "7C6F64",
                    "928374", "9D0006", "79740E", "B57614", "076678", "8F3F71", "427B58", "3C3836",
                ]
            )
        }
    }
}
