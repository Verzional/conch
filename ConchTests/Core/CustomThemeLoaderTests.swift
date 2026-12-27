import Foundation
import Testing

@testable import Conch

struct CustomThemeLoaderTests {
    @Test func parsesGhosttyFormatWithCommentsQuotesAndPaletteSpaces() throws {
        let ghosttyTheme = """
            # Rosé Pine (Ghostty format)
            background = #191724 # canvas
            foreground = "#e0def4" # primary text
            cursor-color = 524f67
            selection-background = '#403d52'
            selection-foreground = #e0def4

            palette = 0=#26233a
            palette = 1 = #eb6f92 # red
            palette = 2 = 31748f
            palette = 3=#f6c177
            palette = 4=#9ccfd8
            palette = 5=#c4a7e7
            palette = 6=#ebbcba
            palette = 7=#e0def4
            palette = 8=#6e6a86
            palette = 9=#eb6f92
            palette = 10=#31748f
            palette = 11=#f6c177
            palette = 12=#9ccfd8
            palette = 13=#c4a7e7
            palette = 14=#ebbcba
            palette = 15=#e0def4
            """

        let theme = try #require(CustomThemeLoader.parse(ghosttyTheme, name: "rose-pine"))
        #expect(theme.id == "rose-pine")
        #expect(theme.displayName == "rose-pine")
        #expect(theme.background == "#191724")
        #expect(theme.foreground == "#E0DEF4")
        #expect(theme.cursor == "#524F67")
        #expect(theme.selectionBackground == "#403D52")
        #expect(theme.selectionForeground == "#E0DEF4")
        #expect(theme.ansi.count == 16)
        #expect(theme.ansi[0] == "#26233A")
        #expect(theme.ansi[1] == "#EB6F92")
        #expect(theme.ansi[2] == "#31748F")
        #expect(theme.ansi[15] == "#E0DEF4")
        #expect(theme.isLight == false)
    }

    @Test func parsesKittyFormatWithWhitespaceSeparatedKeys() throws {
        let kittyTheme = """
            # Rosé Pine Dawn (Kitty format)
            background #faf4ed
            foreground #575279 # ink
            cursor #cecacd
            selection_background #dfdad9
            selection_foreground #575279
            color0 #f2e9e1
            color1 #b4637a
            color2 #286983
            color15 #575279
            """

        let theme = try #require(CustomThemeLoader.parse(kittyTheme, name: "Rose Pine Dawn"))
        #expect(theme.id == "Rose Pine Dawn")
        #expect(theme.background == "#FAF4ED")
        #expect(theme.foreground == "#575279")
        #expect(theme.cursor == "#CECACD")
        #expect(theme.selectionBackground == "#DFDAD9")
        #expect(theme.selectionForeground == "#575279")
        #expect(theme.ansi.count == 16)
        #expect(theme.ansi[0] == "#F2E9E1")
        #expect(theme.ansi[1] == "#B4637A")
        #expect(theme.ansi[2] == "#286983")
        #expect(theme.ansi[15] == "#575279")
        // Omitted ANSI slots fall back cleanly to ConchPearl for light themes.
        #expect(theme.ansi[3] == CustomTheme.conchPearlANSI[3])
        #expect(theme.isLight == true)
    }

    @Test func partialThemeFillsDefaultsAndRejectsMissingRequiredColors() throws {
        let minimalDark = """
            background = #101218
            foreground = #D8DEE9
            """
        let darkTheme = try #require(CustomThemeLoader.parse(minimalDark, name: "minimal-dark"))
        #expect(darkTheme.cursor == "#D8DEE9")
        #expect(darkTheme.selectionBackground != darkTheme.background)
        #expect(darkTheme.selectionForeground == nil)
        #expect(darkTheme.ansi == CustomTheme.conchAbyssANSI)
        #expect(darkTheme.isLight == false)

        // Missing foreground or background must return nil.
        #expect(CustomThemeLoader.parse("background = #101218\n", name: "missing-fg") == nil)
        #expect(CustomThemeLoader.parse("foreground = #D8DEE9\n", name: "missing-bg") == nil)
        #expect(
            CustomThemeLoader.parse("background = #ZZZZZZ\nforeground = #FFFFFF\n", name: "bad")
                == nil
        )
    }

    @Test func directoryScanningFiltersEntriesResolvesSymlinksAndStripsExtensions() throws {
        let root = try TestFixtures.makeTempDirectory(prefix: "conch-custom-themes")
        defer { try? FileManager.default.removeItem(at: root) }

        let themesDir = root.appendingPathComponent("themes", isDirectory: true)
        try FileManager.default.createDirectory(at: themesDir, withIntermediateDirectories: true)

        let validGhostty = "background = #191724\nforeground = #e0def4\n"
        let validLight = "background #faf4ed\nforeground #575279\n"

        // Extensionless Ghostty filename preserved as-is.
        try validGhostty.write(
            to: themesDir.appendingPathComponent("Catppuccin Frappe"),
            atomically: true,
            encoding: .utf8
        )
        // Optional .conf, .theme, .toml extensions stripped.
        try validLight.write(
            to: themesDir.appendingPathComponent("rose-pine-dawn.conf"),
            atomically: true,
            encoding: .utf8
        )
        try validGhostty.write(
            to: themesDir.appendingPathComponent("nord.theme"),
            atomically: true,
            encoding: .utf8
        )
        try validGhostty.write(
            to: themesDir.appendingPathComponent("kanagawa.toml"),
            atomically: true,
            encoding: .utf8
        )

        // Symlinked regular file (e.g. Nix / Stow dotfiles) must be loaded using symlink name.
        let externalTarget = root.appendingPathComponent("nix-store-everforest")
        try validGhostty.write(to: externalTarget, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            at: themesDir.appendingPathComponent("everforest.conf"),
            withDestinationURL: externalTarget
        )

        // Hidden dotfile must be skipped silently.
        try validGhostty.write(
            to: themesDir.appendingPathComponent(".DS_Store"),
            atomically: true,
            encoding: .utf8
        )

        // Subdirectory must be skipped.
        let subDir = themesDir.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        try validGhostty.write(
            to: subDir.appendingPathComponent("ignored"),
            atomically: true,
            encoding: .utf8
        )

        // Oversized (>64 KB) file must be skipped with warning.
        let oversized =
            validGhostty + String(repeating: "# padding\n", count: 8_000)
        try oversized.write(
            to: themesDir.appendingPathComponent("huge.conf"),
            atomically: true,
            encoding: .utf8
        )

        // Malformed file must be skipped with warning.
        try "not a valid theme file\n".write(
            to: themesDir.appendingPathComponent("broken.conf"),
            atomically: true,
            encoding: .utf8
        )

        let result = CustomThemeLoader.loadAll(from: themesDir)
        #expect(
            result.themes.map(\.id) == [
                "Catppuccin Frappe",
                "everforest",
                "kanagawa",
                "nord",
                "rose-pine-dawn",
            ]
        )
        #expect(result.warnings.count == 2)
    }

    @Test @MainActor func luminancePolarityMatchesAllFourteenBuiltInPresets() {
        for preset in ConchThemePreset.allCases {
            let bgHex = "#\(TerminalConfigAdapter.backgroundHex(for: preset))"
            #expect(
                CustomTheme.isLightColor(hex: bgHex) == preset.isLight,
                "Luminance polarity mismatch for \(preset.rawValue) (\(bgHex))"
            )
        }
    }

    @Test func ensureThemesDirectoryCreatesEmptyDirectoryWhenMissing() throws {
        let root = try TestFixtures.makeTempDirectory(prefix: "conch-themes-create")
        defer { try? FileManager.default.removeItem(at: root) }

        let themesDir = root.appendingPathComponent("nested/themes", isDirectory: true)
        #expect(!FileManager.default.fileExists(atPath: themesDir.path))

        CustomThemeLoader.ensureThemesDirectoryExists(at: themesDir)

        var isDir: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: themesDir.path, isDirectory: &isDir))
        #expect(isDir.boolValue == true)
        let contents = try FileManager.default.contentsOfDirectory(atPath: themesDir.path)
        #expect(contents.isEmpty)
    }

    @Test func ensureThemesDirectoryIsIdempotentAndPreservesExistingFiles() throws {
        let root = try TestFixtures.makeTempDirectory(prefix: "conch-themes-existing")
        defer { try? FileManager.default.removeItem(at: root) }

        let themesDir = root.appendingPathComponent("themes", isDirectory: true)
        try FileManager.default.createDirectory(at: themesDir, withIntermediateDirectories: true)
        let userFile = themesDir.appendingPathComponent("my-theme.conf")
        let themeText = "background = #191724\nforeground = #e0def4\n"
        try themeText.write(to: userFile, atomically: true, encoding: .utf8)

        CustomThemeLoader.ensureThemesDirectoryExists(at: themesDir)

        let contents = try FileManager.default.contentsOfDirectory(atPath: themesDir.path)
        #expect(contents == ["my-theme.conf"])
        #expect(try String(contentsOf: userFile, encoding: .utf8) == themeText)
    }

    @Test func ensureThemesDirectoryPreservesValidAndDanglingDotfileSymlinks() throws {
        let root = try TestFixtures.makeTempDirectory(prefix: "conch-themes-symlink")
        defer { try? FileManager.default.removeItem(at: root) }

        let externalDir = root.appendingPathComponent("dotfiles/themes", isDirectory: true)
        try FileManager.default.createDirectory(at: externalDir, withIntermediateDirectories: true)
        let externalFile = externalDir.appendingPathComponent("nord.theme")
        try "background = #2e3440\nforeground = #eceff4\n".write(
            to: externalFile,
            atomically: true,
            encoding: .utf8
        )

        let validLink = root.appendingPathComponent("themes", isDirectory: true)
        try FileManager.default.createSymbolicLink(
            at: validLink,
            withDestinationURL: externalDir
        )

        CustomThemeLoader.ensureThemesDirectoryExists(at: validLink)

        let validDest = try FileManager.default.destinationOfSymbolicLink(atPath: validLink.path)
        #expect(validDest == externalDir.path)
        #expect(FileManager.default.fileExists(atPath: externalFile.path))

        let missingTarget = root.appendingPathComponent("dotfiles/unmounted-themes")
        let danglingLink = root.appendingPathComponent("dangling-themes", isDirectory: true)
        try FileManager.default.createSymbolicLink(
            at: danglingLink,
            withDestinationURL: missingTarget
        )

        CustomThemeLoader.ensureThemesDirectoryExists(at: danglingLink)

        let danglingDest = try FileManager.default.destinationOfSymbolicLink(
            atPath: danglingLink.path
        )
        #expect(danglingDest == missingTarget.path)
    }
}
