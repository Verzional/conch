import Foundation
import Testing

@testable import Conch

struct ConchConfigTests {
    @Test func defaultsMatchSpec() {
        let config = ConchConfig.default
        #expect(config.fontFamily == "SF Mono")
        #expect(config.fontSize == 13.0)
        #expect(config.theme == .conchAbyss)
        #expect(config.followSystemAppearance == false)
        #expect(config.defaultShell.isEmpty)
        #expect(config.externalEditor == "")
        #expect(config.notificationsEnabled == true)
        #expect(config.notificationThresholdSeconds == 5)
        #expect(config.normalizedDefaultShell == nil)
        #expect(config.dockedInputBar == true)
        #expect(config.cursorStyle == .block)
        #expect(config.cursorBlink == true)
        #expect(config.fontLigatures == true)
        #expect(config.fontFeatures == "")
        #expect(config.lineHeight == 1.0)
        #expect(config.backgroundOpacity == 1.0)
        #expect(config.backgroundBlur == false)
        #expect(config.copyOnSelect == false)
        #expect(config.keybindings == .default)
        #expect(config.isOpaqueBackground == true)
        #expect(config.lineHeightAdjustmentPercent == 0)
        #expect(config.normalizedFontFeatures.isEmpty)
    }

    @Test func parsesSerializesAndRoundTripsDockedInputBar() {
        #expect(ConchConfig.parse("docked_input_bar = false").dockedInputBar == false)
        #expect(ConchConfig.parse("docked-input-bar = false").dockedInputBar == false)
        #expect(ConchConfig.parse("docked_input_bar = true").dockedInputBar == true)
        #expect(ConchConfig.parse("docked_input_bar = \"nope\"").dockedInputBar == true)
        #expect(ConchConfig.parse("font_family = \"Menlo\"").dockedInputBar == true)

        var classic = ConchConfig.default
        classic.dockedInputBar = false
        let classicTOML = classic.serializedTOML()
        #expect(classicTOML.contains("docked_input_bar = false"))
        #expect(ConchConfig.parse(classicTOML) == classic)

        let dockedTOML = ConchConfig.default.serializedTOML()
        #expect(dockedTOML.contains("docked_input_bar = true"))
        #expect(ConchConfig.parse(dockedTOML) == .default)
    }

    @Test func parsesQuotedBareAndCommentedValues() {
        let toml = """
            # leading comment
            font_family = "JetBrains Mono" # trailing comment
            font-size = 15
            theme = 'tokyo-night'
            default_shell = "/bin/zsh"
            external_editor = zed
            unknown_key = "ignored"
            """
        let config = ConchConfig.parse(toml)
        #expect(config.fontFamily == "JetBrains Mono")
        #expect(config.fontSize == 15)
        #expect(config.theme == .tokyoNight)
        #expect(config.defaultShell == "/bin/zsh")
        #expect(config.externalEditor == "zed")
    }

    @Test func hashInsideQuotesIsNotAComment() {
        let config = ConchConfig.parse(#"font_family = "Font #1""#)
        #expect(config.fontFamily == "Font #1")
    }

    @Test func clampsFontSizeAndFallsBackOnInvalidTheme() {
        #expect(ConchConfig.parse("font_size = 4").fontSize == 9)
        #expect(ConchConfig.parse("font_size = 500").fontSize == 32)
        #expect(ConchConfig.parse(#"theme = "solarized""#).theme == .conchAbyss)
        #expect(ConchConfig.clampedFontSize(.nan) == 13)
        #expect(ConchConfig.clampedFontSize(.infinity) == 13)
    }

    @Test func serializationRoundTrips() {
        var config = ConchConfig()
        config.fontFamily = #"Quote "Mono" \ Slash"#
        config.fontSize = 14.5
        config.theme = .catppuccinMocha
        config.defaultShell = "/opt/homebrew/bin/fish"
        config.externalEditor = "cursor"
        config.notificationsEnabled = false
        config.notificationThresholdSeconds = 18
        #expect(ConchConfig.parse(config.serializedTOML()) == config)
    }

    @Test func parsesClampsAndSerializesNotificationSettings() {
        let kebab = ConchConfig.parse(
            """
            notifications-enabled = false
            notification-threshold-seconds = 12
            """
        )
        #expect(kebab.notificationsEnabled == false)
        #expect(kebab.notificationThresholdSeconds == 12)

        let snake = ConchConfig.parse(
            """
            notifications_enabled = 1
            notification_threshold_seconds = 999
            """
        )
        #expect(snake.notificationsEnabled == true)
        #expect(snake.notificationThresholdSeconds == 300)

        let minClamped = ConchConfig.parse("notification_threshold_seconds = 0")
        #expect(minClamped.notificationThresholdSeconds == 1)

        // Invalid boolean falls back cleanly to default `true`.
        let invalidBool = ConchConfig.parse(#"notifications_enabled = "maybe""#)
        #expect(invalidBool.notificationsEnabled == true)

        let serialized = kebab.serializedTOML()
        #expect(serialized.contains("notifications_enabled = false"))
        #expect(serialized.contains("notification_threshold_seconds = 12"))
        #expect(ConchConfig.parse(serialized) == kebab)
    }

    @Test func saveAndLoadUseTemporaryDirectory() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-config-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("nested/config.toml")

        var config = ConchConfig()
        config.fontSize = 18
        config.theme = .tokyoNight
        try config.save(to: url)

        #expect(ConchConfig.load(from: url) == config)
        #expect(
            ConchConfig.load(from: directory.appendingPathComponent("missing.toml")) == .default)
    }

    @Test func normalizesBlankValues() {
        var config = ConchConfig()
        config.fontFamily = "   "
        config.defaultShell = "  /bin/bash  "
        #expect(config.normalizedFontFamily == "SF Mono")
        #expect(config.normalizedDefaultShell == "/bin/bash")
    }

    @Test func parsesSerializesAndResolvesGlobalPresets() {
        let toml = """
            font_family = "SF Mono"
            font_size = 13

            [[presets.web.tabs]]
            name = "API"
            kind = "server"
            cmd = "pnpm api"

            [[presets.web.tabs]]
            name = "Web"
            kind = "server"
            cmd = "pnpm dev"

            [[presets.default.tabs]]
            name = "Custom Agent"
            kind = "agent"
            cmd = "agy"
            """

        let parsed = ConchConfig.parse(toml)
        #expect(
            parsed.resolvedPreset(named: "web") == [
                TabRecipe(name: "API", kind: .server, cmd: "pnpm api"),
                TabRecipe(name: "Web", kind: .server, cmd: "pnpm dev"),
            ]
        )
        #expect(
            parsed.resolvedPreset(named: nil) == [
                TabRecipe(name: "Custom Agent", kind: .agent, cmd: "agy")
            ]
        )
        #expect(parsed.resolvedPreset(named: "missing") == nil)

        // Serialization emits `default` first with the header comment, then other presets sorted.
        let serialized = parsed.serializedTOML()
        #expect(serialized.contains("# Tab presets for `conch spawn` and `conch spawn <name>`"))
        if let defaultRange = serialized.range(of: "[[presets.default.tabs]]"),
            let webRange = serialized.range(of: "[[presets.web.tabs]]")
        {
            #expect(defaultRange.lowerBound < webRange.lowerBound)
        } else {
            Issue.record("Expected both default and web preset blocks in serialized TOML")
        }

        let roundTripped = ConchConfig.parse(serialized)
        #expect(roundTripped == parsed)

        // Default config and v0.1.0 configs without `[presets.` inherit `presets["default"]`.
        let emptyPresets = ConchConfig.default
        #expect(emptyPresets.presets["default"] == ConchConfig.builtInDefaultPreset)
        #expect(emptyPresets.resolvedPreset(named: nil) == ConchConfig.builtInDefaultPreset)
        #expect(emptyPresets.resolvedPreset(named: "default") == ConchConfig.builtInDefaultPreset)

        let legacyV010 = ConchConfig.parse("font_family = \"Menlo\"\nfont_size = 14\n")
        #expect(legacyV010.presets["default"] == ConchConfig.builtInDefaultPreset)
    }

    @Test @MainActor func appStateMaterializesDefaultConfigWithPresetsOnStartup() async throws {
        let root = try TestFixtures.makeTempDirectory(prefix: "conch-materialize")
        defer { try? FileManager.default.removeItem(at: root) }

        let configURL = root.appendingPathComponent("config.toml")
        let dbURL = root.appendingPathComponent("conch.sqlite")
        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(
            prefix: "conch.materialize"
        )
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(!FileManager.default.fileExists(atPath: configURL.path))

        let state = AppState(
            userDefaults: defaults,
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: dbURL,
            loadPersistedWorkspaces: true
        )
        await state.flushPersistence()

        #expect(FileManager.default.fileExists(atPath: configURL.path))
        let written = try String(contentsOf: configURL, encoding: .utf8)
        #expect(written.contains("[[presets.default.tabs]]"))
        #expect(written.contains("name = \"Shell\""))
        #expect(!written.split(separator: "\n").contains { $0 == "name = \"Agent\"" })
        #expect(written.contains("# Example: add an AI agent"))
        #expect(ConchConfig.load(from: configURL) == .default)
    }

    @Test func builtInDefaultPresetIsNeutralShell() {
        #expect(ConchConfig.builtInDefaultPreset == [TabRecipe(name: "Shell", kind: .shell, cmd: nil)])
        #expect(ConchConfig.default.externalEditor == "")
        #expect(ConchConfig.default.presets == ["default": ConchConfig.builtInDefaultPreset])
    }

    @Test func loadOrMaterializeFirstRunWithDetectedAgentCLIMaterializesAgentPreset() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-materialize-agent-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let configURL = root.appendingPathComponent("nested/config.toml")
        let loaded = ConchConfig.loadOrMaterialize(from: configURL) {
            FirstRunDefaults(externalEditor: "cursor", detectedAgentCLI: "claude")
        }

        let expectedPreset = [
            TabRecipe(name: "Agent", kind: .agent, cmd: "claude"),
            TabRecipe(name: "Shell", kind: .shell, cmd: nil),
        ]
        #expect(loaded.externalEditor == "cursor")
        #expect(loaded.presets["default"] == expectedPreset)

        let written = try String(contentsOf: configURL, encoding: .utf8)
        #expect(written.contains("external_editor = \"cursor\""))
        #expect(written.contains("cmd = \"claude\""))
        #expect(!written.contains("# Example:"))
        #expect(ConchConfig.load(from: configURL) == loaded)
    }

    @Test func loadOrMaterializeFirstRunWithoutAgentCLIWritesNeutralPresetAndTemplate() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-materialize-none-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let configURL = root.appendingPathComponent("nested/config.toml")
        let loaded = ConchConfig.loadOrMaterialize(from: configURL) { .none }
        #expect(loaded == .default)

        let written = try String(contentsOf: configURL, encoding: .utf8)
        #expect(written.contains("[[presets.default.tabs]]"))
        #expect(written.contains("# Example: add an AI agent or dev server tab to `conch spawn`:"))
        #expect(written.contains("# [[presets.default.tabs]]"))
        #expect(written.contains("# cmd = \"claude\""))
        #expect(written.contains("# cmd = \"npm run dev\""))
        #expect(ConchConfig.load(from: configURL) == loaded)
        #expect(ConchConfig.load(from: configURL).presets["default"] == ConchConfig.builtInDefaultPreset)
    }

    @Test func loadOrMaterializeSkipsDetectionWhenConfigAlreadyExists() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-materialize-skip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let configURL = root.appendingPathComponent("config.toml")
        try "font_family = \"Menlo\"\n".write(to: configURL, atomically: true, encoding: .utf8)

        var probed = false
        let loaded = ConchConfig.loadOrMaterialize(from: configURL) {
            probed = true
            return FirstRunDefaults(externalEditor: "cursor", detectedAgentCLI: "claude")
        }
        #expect(!probed)
        #expect(loaded.externalEditor == "")
        #expect(loaded.presets["default"] == ConchConfig.builtInDefaultPreset)
    }

    @Test func loadOrMaterializeBackfillsLegacyConfigWhilePreservingUserKeys() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-materialize-legacy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let configURL = root.appendingPathComponent("config.toml")
        let legacyTOML = """
            # Conch global configuration
            font_family = "JetBrains Mono"
            font_size = 15
            theme = "tokyo-night"
            default_shell = "/opt/homebrew/bin/zsh"
            external_editor = "cursor"
            """
        try legacyTOML.write(to: configURL, atomically: true, encoding: .utf8)

        let loaded = ConchConfig.loadOrMaterialize(from: configURL)
        #expect(loaded.fontFamily == "JetBrains Mono")
        #expect(loaded.fontSize == 15)
        #expect(loaded.theme == .tokyoNight)
        #expect(loaded.defaultShell == "/opt/homebrew/bin/zsh")
        #expect(loaded.externalEditor == "cursor")
        #expect(loaded.presets["default"] == ConchConfig.builtInDefaultPreset)

        let rewritten = try String(contentsOf: configURL, encoding: .utf8)
        #expect(rewritten.contains("font_family = \"JetBrains Mono\""))
        #expect(rewritten.contains("theme = \"tokyo-night\""))
        #expect(rewritten.contains("external_editor = \"cursor\""))
        #expect(rewritten.contains("[[presets.default.tabs]]"))
    }

    @Test func loadOrMaterializeDoesNotRewriteConfigWithExistingPresets() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-materialize-existing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let configURL = root.appendingPathComponent("config.toml")
        let customTOML = """
            # Custom user comment that must stay untouched
            font_family = "Menlo"

            [[presets.web.tabs]]
            name = "Dev"
            kind = "server"
            cmd = "pnpm dev"
            """
        try customTOML.write(to: configURL, atomically: true, encoding: .utf8)

        let loaded = ConchConfig.loadOrMaterialize(from: configURL)
        #expect(loaded.fontFamily == "Menlo")
        #expect(loaded.presets["web"] == [TabRecipe(name: "Dev", kind: .server, cmd: "pnpm dev")])

        let onDisk = try String(contentsOf: configURL, encoding: .utf8)
        #expect(onDisk == customTOML)
    }

    @Test func parsesCustomizedDefaultPresetCommandWithoutFallingBack() {
        let toml = """
            font_family = "SF Mono"

            [[presets.default.tabs]]
            name = "Agent"
            kind = "agent"
            cmd = "agcyolo"

            [[presets.default.tabs]]
            name = "Shell"
            kind = "shell"
            """
        let parsed = ConchConfig.parse(toml)
        #expect(
            parsed.resolvedPreset(named: nil) == [
                TabRecipe(name: "Agent", kind: .agent, cmd: "agcyolo"),
                TabRecipe(name: "Shell", kind: .shell, cmd: nil),
            ]
        )
    }

    @Test func parsesSerializesAndResolvesPresetTabIcons() {
        let toml = """
            font_family = "SF Mono"

            [[presets.default.tabs]]
            name = "Agent"
            kind = "agent"
            cmd = "antigravity"
            icon = "wand.and.stars"

            [[presets.default.tabs]]
            name = "Server"
            kind = "server"
            cmd = "pnpm dev"

            [[presets.ops.tabs]]
            name = "Logs"
            kind = "shell"
            icon = "doc.text.magnifyingglass"
            """
        let parsed = ConchConfig.parse(toml)
        #expect(parsed.presets["default"]?[0].icon == "wand.and.stars")
        #expect(parsed.presets["default"]?[1].icon == nil)
        #expect(parsed.presets["ops"]?[0].icon == "doc.text.magnifyingglass")

        let serialized = parsed.serializedTOML()
        #expect(serialized.contains("icon = \"wand.and.stars\""))
        #expect(serialized.contains("icon = \"doc.text.magnifyingglass\""))
        #expect(ConchConfig.parse(serialized) == parsed)

        // Preset match (case-insensitive, trimmed) prefers explicit icon then kind symbol.
        #expect(parsed.resolvedTabIconSymbol(forTabName: "  agent ") == "wand.and.stars")
        #expect(parsed.resolvedTabIconSymbol(forTabName: "SERVER") == "server.rack")
        #expect(parsed.resolvedTabIconSymbol(forTabName: "logs") == "doc.text.magnifyingglass")
        // Built-in kind fallback when not listed in presets.
        #expect(parsed.resolvedTabIconSymbol(forTabName: "shell") == "terminal")
        // Arbitrary custom name returns nil.
        #expect(parsed.resolvedTabIconSymbol(forTabName: "Scratchpad") == nil)
    }

    @Test func allFourteenThemesGroupSevenDarkSevenLightAndRoundTrip() {
        let presets = ConchThemePreset.allCases
        #expect(
            presets == [
                .conchAbyss, .ghosttyDark, .tokyoNight, .catppuccinMocha, .dracula, .nightOwl,
                .gruvboxDark,
                .conchPearl, .tomorrowLight, .tokyoNightDay, .catppuccinLatte, .alucard, .lightOwl,
                .gruvboxLight,
            ]
        )
        #expect(presets.prefix(7).allSatisfy { !$0.isLight })
        #expect(presets.dropFirst(7).allSatisfy { $0.isLight })

        let expectedPairs: [(ConchThemePreset, String)] = [
            (.conchAbyss, "conch-abyss"),
            (.ghosttyDark, "ghostty-dark"),
            (.tokyoNight, "tokyo-night"),
            (.catppuccinMocha, "catppuccin-mocha"),
            (.dracula, "dracula"),
            (.nightOwl, "night-owl"),
            (.gruvboxDark, "gruvbox-dark"),
            (.conchPearl, "conch-pearl"),
            (.tomorrowLight, "tomorrow-light"),
            (.tokyoNightDay, "tokyo-night-day"),
            (.catppuccinLatte, "catppuccin-latte"),
            (.alucard, "alucard"),
            (.lightOwl, "light-owl"),
            (.gruvboxLight, "gruvbox-light"),
        ]
        for (preset, raw) in expectedPairs {
            #expect(preset.rawValue == raw)
            var config = ConchConfig.default
            config.theme = preset
            let serialized = config.serializedTOML()
            #expect(serialized.contains("theme = \"\(raw)\""))
            let result = ConchConfig.parseWithDiagnostics(serialized)
            #expect(result.warnings.isEmpty)
            #expect(result.config.theme == preset)
        }
    }

    @Test func optionAsAltParsesAndSerializesRoundTrip() {
        #expect(OptionAsAltMode.off.displayName == "Off")
        #expect(OptionAsAltMode.both.displayName == "Both Option Keys")
        #expect(OptionAsAltMode.left.displayName == "Left Option")
        #expect(OptionAsAltMode.right.displayName == "Right Option")

        for mode in OptionAsAltMode.allCases {
            var config = ConchConfig.default
            config.optionAsAlt = mode
            let serialized = config.serializedTOML()
            #expect(serialized.contains("option_as_alt = \"\(mode.rawValue)\""))
            let result = ConchConfig.parseWithDiagnostics(serialized)
            #expect(result.warnings.isEmpty)
            #expect(result.config.optionAsAlt == mode)
        }

        // Dash variant & case-insensitivity.
        let dashResult = ConchConfig.parseWithDiagnostics("option-as-alt = \"LEFT\"\n")
        #expect(dashResult.warnings.isEmpty)
        #expect(dashResult.config.optionAsAlt == .left)
    }

    @Test func parseWithDiagnosticsReportsExactOneBasedLineNumbers() {
        let toml = [
            "# Line 1 comment",
            "",
            "font_size = not-a-number",
            "theme = \"nonexistent-theme\"",
            "",
            "notifications_enabled = maybe",
            "docked_input_bar = nope",
            "notification_threshold_seconds = soon",
            "option_as_alt = sideways",
            "unknown_key = 42",
            "malformed line without equals",
            "[unknown_section]",
            "[[presets.default.tabs]]",
            "name = \"Shell\"",
            "bogus_preset_key = 1",
        ].joined(separator: "\n")

        let result = ConchConfig.parseWithDiagnostics(toml)
        #expect(result.config.fontSize == ConchConfig.fallbackFontSize)
        #expect(result.config.theme == .conchAbyss)
        #expect(result.config.notificationsEnabled == true)
        #expect(result.config.dockedInputBar == true)
        #expect(
            result.config.notificationThresholdSeconds
                == ConchConfig.fallbackNotificationThresholdSeconds)
        #expect(result.config.optionAsAlt == .off)

        let warningLines = result.warnings.map(\.line)
        #expect(warningLines == [3, 4, 6, 7, 8, 9, 10, 11, 12, 15])
    }

    @Test func followSystemAppearanceParsesSerializesRoundTripsAndEmitsLineDiagnostics() {
        #expect(ConchConfig.parse("follow_system_appearance = true").followSystemAppearance == true)
        #expect(ConchConfig.parse("follow-system-appearance = true").followSystemAppearance == true)
        #expect(ConchConfig.parse("follow_system_appearance = false").followSystemAppearance == false)
        #expect(ConchConfig.parse("follow_system_appearance = 1").followSystemAppearance == true)
        #expect(ConchConfig.parse("follow_system_appearance = 0").followSystemAppearance == false)

        let invalid = ConchConfig.parseWithDiagnostics("# comment\nfollow_system_appearance = auto\n")
        #expect(invalid.config.followSystemAppearance == false)
        #expect(invalid.warnings.count == 1)
        #expect(invalid.warnings[0].line == 2)
        #expect(invalid.warnings[0].diagnosticsSummary == "Invalid boolean value")

        var enabled = ConchConfig.default
        enabled.theme = .tokyoNight
        enabled.followSystemAppearance = true
        let serialized = enabled.serializedTOML()
        let lines = serialized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let themeIndex = lines.firstIndex { $0.hasPrefix("theme = ") }
        let followIndex = lines.firstIndex { $0 == "follow_system_appearance = true" }
        #expect(themeIndex != nil)
        #expect(followIndex == themeIndex.map { $0 + 1 })
        #expect(ConchConfig.parse(serialized) == enabled)
    }

    @Test func themePairingIsBijectiveSevenToSevenAndRespectsFollowSystemFlag() {
        #expect(ConchThemePreset.darkPresets.count == 7)
        #expect(ConchThemePreset.lightPresets.count == 7)
        #expect(ConchThemePreset.darkPresets.allSatisfy { !$0.isLight })
        #expect(ConchThemePreset.lightPresets.allSatisfy { $0.isLight })

        let expectedPairs: [(dark: ConchThemePreset, light: ConchThemePreset, label: String)] = [
            (.conchAbyss, .conchPearl, "Conch"),
            (.ghosttyDark, .tomorrowLight, "Ghostty / Tomorrow"),
            (.tokyoNight, .tokyoNightDay, "Tokyo Night"),
            (.catppuccinMocha, .catppuccinLatte, "Catppuccin"),
            (.dracula, .alucard, "Dracula / Alucard"),
            (.nightOwl, .lightOwl, "Night / Light Owl"),
            (.gruvboxDark, .gruvboxLight, "Gruvbox"),
        ]

        #expect(ConchThemePreset.darkPresets == expectedPairs.map(\.dark))
        #expect(ConchThemePreset.lightPresets == expectedPairs.map(\.light))

        for pair in expectedPairs {
            #expect(pair.dark.darkVariant == pair.dark)
            #expect(pair.dark.lightVariant == pair.light)
            #expect(pair.dark.pairedVariant == pair.light)
            #expect(pair.dark.resolved(forSystemIsDark: true) == pair.dark)
            #expect(pair.dark.resolved(forSystemIsDark: false) == pair.light)
            #expect(pair.dark.pairDisplayName == pair.label)

            #expect(pair.light.darkVariant == pair.dark)
            #expect(pair.light.lightVariant == pair.light)
            #expect(pair.light.pairedVariant == pair.dark)
            #expect(pair.light.resolved(forSystemIsDark: true) == pair.dark)
            #expect(pair.light.resolved(forSystemIsDark: false) == pair.light)
            #expect(pair.light.pairDisplayName == pair.label)

            // Follow System enabled switches polarity cleanly.
            var following = ConchConfig.default
            following.theme = pair.dark
            following.followSystemAppearance = true
            #expect(following.resolvedTheme(systemIsDark: true) == pair.dark)
            #expect(following.resolvedTheme(systemIsDark: false) == pair.light)

            // Manual mode ignores system polarity.
            var manualLight = ConchConfig.default
            manualLight.theme = pair.light
            manualLight.followSystemAppearance = false
            #expect(manualLight.resolvedTheme(systemIsDark: true) == pair.light)
            #expect(manualLight.resolvedTheme(systemIsDark: false) == pair.light)
        }
    }

    @Test func customThemesParseSerializeRoundTripAndDiagnoseMissingTheme() throws {
        let root = try TestFixtures.makeTempDirectory(prefix: "conch-config-custom-theme")
        defer { try? FileManager.default.removeItem(at: root) }

        let themesDir = root.appendingPathComponent("themes", isDirectory: true)
        try FileManager.default.createDirectory(at: themesDir, withIntermediateDirectories: true)
        try "background = #191724\nforeground = #e0def4\n".write(
            to: themesDir.appendingPathComponent("rose-pine.conf"),
            atomically: true,
            encoding: .utf8
        )

        let configURL = root.appendingPathComponent("config.toml")
        try "theme = \"ROSE-PINE\"\n".write(to: configURL, atomically: true, encoding: .utf8)

        let loaded = ConchConfig.loadWithDiagnostics(from: configURL)
        #expect(loaded.warnings.isEmpty)
        #expect(loaded.customThemes.count == 1)
        #expect(loaded.config.customThemeName == "rose-pine")
        #expect(loaded.config.activeThemeName == "rose-pine")

        let serialized = loaded.config.serializedTOML()
        #expect(serialized.contains("theme = \"rose-pine\""))
        let reparsed = ConchConfig.parseWithDiagnostics(
            serialized,
            availableCustomThemes: loaded.customThemes
        )
        #expect(reparsed.warnings.isEmpty)
        #expect(reparsed.config == loaded.config)

        // Missing custom theme emits diagnostic and falls back cleanly.
        let missing = ConchConfig.parseWithDiagnostics(
            "theme = \"does-not-exist\"\n",
            availableCustomThemes: loaded.customThemes
        )
        #expect(missing.config.customThemeName == nil)
        #expect(missing.config.theme == .conchAbyss)
        #expect(missing.warnings.count == 1)
        #expect(missing.warnings[0].diagnosticsSummary == "Unknown theme")
        #expect(missing.warnings[0].message.contains("~/.config/conch/themes/"))
    }

    @Test func loadOrMaterializeCreatesEmptyThemesDirectoryOnFirstRunAndExistingConfig() throws {
        // First run (no config.toml yet).
        let firstRunRoot = try TestFixtures.makeTempDirectory(prefix: "conch-themes-first-run")
        defer { try? FileManager.default.removeItem(at: firstRunRoot) }

        let firstRunConfigURL = firstRunRoot.appendingPathComponent("config.toml")
        let firstRunThemesURL = firstRunRoot.appendingPathComponent("themes", isDirectory: true)
        #expect(!FileManager.default.fileExists(atPath: firstRunThemesURL.path))

        _ = ConchConfig.loadOrMaterializeWithDiagnostics(from: firstRunConfigURL) { .none }

        var isDir: ObjCBool = false
        #expect(
            FileManager.default.fileExists(atPath: firstRunThemesURL.path, isDirectory: &isDir)
        )
        #expect(isDir.boolValue == true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: firstRunThemesURL.path).isEmpty)

        // Existing config.toml (upgrading user without themes/ directory yet).
        let upgradeRoot = try TestFixtures.makeTempDirectory(prefix: "conch-themes-upgrade")
        defer { try? FileManager.default.removeItem(at: upgradeRoot) }

        let upgradeConfigURL = upgradeRoot.appendingPathComponent("config.toml")
        let upgradeThemesURL = upgradeRoot.appendingPathComponent("themes", isDirectory: true)
        try "font_family = \"Menlo\"\n".write(
            to: upgradeConfigURL,
            atomically: true,
            encoding: .utf8
        )
        #expect(!FileManager.default.fileExists(atPath: upgradeThemesURL.path))

        _ = ConchConfig.loadOrMaterializeWithDiagnostics(from: upgradeConfigURL) { .none }

        var upgradeIsDir: ObjCBool = false
        #expect(
            FileManager.default.fileExists(
                atPath: upgradeThemesURL.path,
                isDirectory: &upgradeIsDir
            )
        )
        #expect(upgradeIsDir.boolValue == true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: upgradeThemesURL.path).isEmpty)
    }

    @Test func visualConfigKnobsParseClampDiagnoseAndRoundTrip() {
        #expect(CursorStyle.block.displayName == "Block")
        #expect(CursorStyle.bar.displayName == "Bar")
        #expect(CursorStyle.underline.displayName == "Underline")

        #expect(ConchConfig.clampedLineHeight(0.5) == 0.8)
        #expect(ConchConfig.clampedLineHeight(2.5) == 2.0)
        #expect(ConchConfig.clampedLineHeight(1.236) == 1.24)
        #expect(ConchConfig.clampedLineHeight(.nan) == 1.0)
        #expect(ConchConfig.clampedLineHeight(.infinity) == 1.0)

        #expect(ConchConfig.clampedBackgroundOpacity(0.2) == 0.5)
        #expect(ConchConfig.clampedBackgroundOpacity(1.4) == 1.0)
        #expect(ConchConfig.clampedBackgroundOpacity(0.876) == 0.88)
        #expect(ConchConfig.clampedBackgroundOpacity(.nan) == 1.0)
        #expect(ConchConfig.clampedBackgroundOpacity(.infinity) == 1.0)

        var custom = ConchConfig.default
        custom.cursorStyle = .bar
        custom.cursorBlink = false
        custom.fontLigatures = false
        custom.fontFeatures = " ss01 , , -calt, +zero "
        custom.lineHeight = 1.2
        custom.backgroundOpacity = 0.85
        custom.backgroundBlur = true

        #expect(custom.normalizedFontFeatures == ["ss01", "-calt", "+zero"])
        #expect(custom.lineHeightAdjustmentPercent == 20)
        #expect(custom.isOpaqueBackground == false)

        var tight = ConchConfig.default
        tight.lineHeight = 0.9
        #expect(tight.lineHeightAdjustmentPercent == -10)

        let serialized = custom.serializedTOML()
        #expect(serialized.contains("cursor_style = \"bar\""))
        #expect(serialized.contains("cursor_blink = false"))
        #expect(serialized.contains("font_ligatures = false"))
        #expect(serialized.contains("font_features = \" ss01 , , -calt, +zero \""))
        #expect(serialized.contains("line_height = 1.2"))
        #expect(serialized.contains("background_opacity = 0.85"))
        #expect(serialized.contains("background_blur = true"))

        let roundTripped = ConchConfig.parseWithDiagnostics(serialized)
        #expect(roundTripped.warnings.isEmpty)
        #expect(roundTripped.config == custom)

        // Kebab-case parsing.
        let kebab = ConchConfig.parseWithDiagnostics(
            """
            cursor-style = "UNDERLINE"
            cursor-blink = false
            font-ligatures = 0
            font-features = "ss02, -liga"
            line-height = 1.15
            background-opacity = 0.9
            background-blur = 1
            """
        )
        #expect(kebab.warnings.isEmpty)
        #expect(kebab.config.cursorStyle == .underline)
        #expect(kebab.config.cursorBlink == false)
        #expect(kebab.config.fontLigatures == false)
        #expect(kebab.config.fontFeatures == "ss02, -liga")
        #expect(kebab.config.lineHeight == 1.15)
        #expect(kebab.config.backgroundOpacity == 0.9)
        #expect(kebab.config.backgroundBlur == true)

        // Invalid and out-of-range diagnostics with exact 1-based line numbers.
        let invalidTOML = [
            "cursor_style = \"beam\"",
            "cursor_blink = \"sometimes\"",
            "font_ligatures = \"auto\"",
            "line_height = \"tall\"",
            "line_height = 2.5",
            "background_opacity = \"clear\"",
            "background_opacity = 0.2",
            "background_blur = \"glass\"",
        ].joined(separator: "\n")

        let diag = ConchConfig.parseWithDiagnostics(invalidTOML)
        #expect(diag.config.cursorStyle == .block)
        #expect(diag.config.cursorBlink == true)
        #expect(diag.config.fontLigatures == true)
        #expect(diag.config.lineHeight == 2.0)
        #expect(diag.config.backgroundOpacity == 0.5)
        #expect(diag.config.backgroundBlur == false)
        #expect(diag.warnings.map(\.line) == [1, 2, 3, 4, 5, 6, 7, 8])
        #expect(
            diag.warnings.map(\.diagnosticsSummary) == [
                "Invalid cursor_style",
                "Invalid boolean value",
                "Invalid boolean value",
                "Invalid line_height",
                "Out-of-range line_height",
                "Invalid background_opacity",
                "Out-of-range background_opacity",
                "Invalid boolean value",
            ]
        )
    }

    @Test func copyOnSelectAndKeybindingsParseDiagnoseAndRoundTrip() throws {
        // Default TOML emits `copy_on_select = false` and omits `[keybindings]`.
        let defaultTOML = ConchConfig.default.serializedTOML()
        #expect(defaultTOML.contains("copy_on_select = false"))
        #expect(!defaultTOML.contains("[keybindings]"))

        // Kebab and snake case `copy_on_select`.
        #expect(ConchConfig.parse("copy_on_select = true").copyOnSelect == true)
        #expect(ConchConfig.parse("copy-on-select = 1").copyOnSelect == true)
        #expect(ConchConfig.parse("copy_on_select = false").copyOnSelect == false)

        let invalidCopyOnSelect = ConchConfig.parseWithDiagnostics("copy_on_select = maybe\n")
        #expect(invalidCopyOnSelect.config.copyOnSelect == false)
        #expect(invalidCopyOnSelect.warnings.map(\.line) == [1])
        #expect(invalidCopyOnSelect.warnings.map(\.diagnosticsSummary) == ["Invalid boolean value"])

        // Valid `[keybindings]` including swap and explicit `"none"` / `""` unbinding.
        let validTOML = """
            copy_on_select = true

            [keybindings]
            new_tab = "cmd+k"
            clear_scrollback = "cmd+t"
            reopen_closed = "none"
            split_down = ""
            """
        let validResult = ConchConfig.parseWithDiagnostics(validTOML)
        #expect(validResult.warnings.isEmpty)
        #expect(validResult.config.copyOnSelect == true)
        #expect(
            validResult.config.keybindings.combo(for: .newTab)
                == KeyCombo(modifiers: .command, key: .letter("k"))
        )
        #expect(
            validResult.config.keybindings.combo(for: .clearScrollback)
                == KeyCombo(modifiers: .command, key: .letter("t"))
        )
        #expect(validResult.config.keybindings.combo(for: .reopenClosed) == nil)
        #expect(validResult.config.keybindings.combo(for: .splitDown) == nil)

        // Serialized `[keybindings]` emits sorted keys + `"none"` and round-trips cleanly.
        let serialized = validResult.config.serializedTOML()
        #expect(serialized.contains("copy_on_select = true"))
        #expect(serialized.contains("[keybindings]"))
        #expect(serialized.contains("clear_scrollback = \"cmd+t\""))
        #expect(serialized.contains("new_tab = \"cmd+k\""))
        #expect(serialized.contains("reopen_closed = \"none\""))
        #expect(serialized.contains("split_down = \"none\""))
        let reparsed = ConchConfig.parseWithDiagnostics(serialized)
        #expect(reparsed.warnings.isEmpty)
        #expect(reparsed.config == validResult.config)

        // Diagnostics for unknown action, malformed combo, reserved chords, and duplicates.
        let invalidKeybindingsTOML = [
            "[keybindings]",
            "not_a_real_action = \"cmd+j\"",
            "new_tab = \"bare_t\"",
            "split_right = \"cmd+q\"",
            "split_down = \"ctrl+r\"",
            "find = \"cmd+j\"",
            "find_next = \"cmd+j\"",
            "toggle_sidebar = \"cmd+o\"",
        ].joined(separator: "\n")

        let diag = ConchConfig.parseWithDiagnostics(invalidKeybindingsTOML)
        #expect(diag.warnings.map(\.line) == [2, 3, 4, 5, 7, 8])
        #expect(
            diag.warnings.map(\.diagnosticsSummary) == [
                "Unknown keybinding action",
                "Invalid keybinding",
                "Reserved keybinding",
                "Reserved keybinding",
                "Duplicate keybinding",
                "Duplicate keybinding",
            ]
        )
        // Valid first assignment (`find = "cmd+j"`) survived while conflicting ones fell back.
        #expect(
            diag.config.keybindings.combo(for: .find)
                == KeyCombo(modifiers: .command, key: .letter("j"))
        )
        #expect(diag.config.keybindings.combo(for: .findNext) == KeybindingAction.findNext.defaultCombo)
        #expect(
            diag.config.keybindings.combo(for: .toggleSidebar)
                == KeybindingAction.toggleSidebar.defaultCombo
        )
    }

    @Test func quickTerminalConfigParsesClampsDiagnosesAndRoundTrips() throws {
        // Defaults: unbound hotkey, top position, 0.40 size, autohide true.
        let defaults = ConchConfig.default
        #expect(defaults.quickTerminalHotkey == nil)
        #expect(defaults.quickTerminalPosition == .top)
        #expect(defaults.quickTerminalSize == 0.40)
        #expect(defaults.quickTerminalAutoHide == true)

        let defaultTOML = defaults.serializedTOML()
        #expect(defaultTOML.contains("quick_terminal_hotkey = \"\""))
        #expect(defaultTOML.contains("quick_terminal_position = \"top\""))
        #expect(defaultTOML.contains("quick_terminal_size = 0.4"))
        #expect(defaultTOML.contains("quick_terminal_autohide = true"))

        let quickCombo = try #require(KeyCombo.parse("ctrl+`"))
        var custom = ConchConfig.default
        custom.quickTerminalHotkey = quickCombo
        custom.quickTerminalPosition = .bottom
        custom.quickTerminalSize = 0.55
        custom.quickTerminalAutoHide = false

        let serialized = custom.serializedTOML()
        #expect(serialized.contains("quick_terminal_hotkey = \"ctrl+grave\""))
        #expect(serialized.contains("quick_terminal_position = \"bottom\""))
        #expect(serialized.contains("quick_terminal_size = 0.55"))
        #expect(serialized.contains("quick_terminal_autohide = false"))

        let roundTripped = ConchConfig.parseWithDiagnostics(serialized)
        #expect(roundTripped.warnings.isEmpty)
        #expect(roundTripped.config == custom)

        // Explicit "none" clears hotkey; kebab-case keys work.
        let cleared = ConchConfig.parseWithDiagnostics(
            """
            quick-terminal-hotkey = "none"
            quick-terminal-position = "BOTTOM"
            quick-terminal-size = 0.35
            quick-terminal-autohide = 0
            """
        )
        #expect(cleared.warnings.isEmpty)
        #expect(cleared.config.quickTerminalHotkey == nil)
        #expect(cleared.config.quickTerminalPosition == .bottom)
        #expect(cleared.config.quickTerminalSize == 0.35)
        #expect(cleared.config.quickTerminalAutoHide == false)

        // Invalid values, out-of-range size clamping, and reserved chord rejection.
        let invalidTOML = [
            "quick_terminal_hotkey = \"cmd+q\"",
            "quick_terminal_hotkey = \"ctrl+r\"",
            "quick_terminal_hotkey = \"bare_grave\"",
            "quick_terminal_position = \"left\"",
            "quick_terminal_size = \"huge\"",
            "quick_terminal_size = 0.95",
            "quick_terminal_autohide = \"maybe\"",
        ].joined(separator: "\n")

        let diag = ConchConfig.parseWithDiagnostics(invalidTOML)
        #expect(diag.config.quickTerminalHotkey == nil)
        #expect(diag.config.quickTerminalPosition == .top)
        #expect(diag.config.quickTerminalSize == 0.75)
        #expect(diag.config.quickTerminalAutoHide == true)
        #expect(diag.warnings.map(\.line) == [1, 2, 3, 4, 5, 6, 7])
        #expect(
            diag.warnings.map(\.diagnosticsSummary) == [
                "Reserved quick_terminal_hotkey",
                "Reserved quick_terminal_hotkey",
                "Invalid quick_terminal_hotkey",
                "Invalid quick_terminal_position",
                "Invalid quick_terminal_size",
                "Out-of-range quick_terminal_size",
                "Invalid boolean value",
            ]
        )
    }
}
