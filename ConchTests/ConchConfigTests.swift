import Foundation
import Testing

@testable import Conch

struct ConchConfigTests {
    @Test func defaultsMatchSpec() {
        let config = ConchConfig.default
        #expect(config.fontFamily == "SF Mono")
        #expect(config.fontSize == 13.0)
        #expect(config.theme == .ghosttyDark)
        #expect(config.defaultShell.isEmpty)
        #expect(config.externalEditor == "code")
        #expect(config.normalizedDefaultShell == nil)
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
        #expect(ConchConfig.parse(#"theme = "solarized""#).theme == .ghosttyDark)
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
        #expect(ConchConfig.parse(config.serializedTOML()) == config)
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
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-materialize-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let configURL = root.appendingPathComponent("config.toml")
        let dbURL = root.appendingPathComponent("conch.sqlite")
        let suiteName = "conch.materialize.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(!FileManager.default.fileExists(atPath: configURL.path))

        let state = AppState(
            userDefaults: defaults,
            configURL: configURL,
            databaseURL: dbURL,
            loadPersistedWorkspaces: true
        )
        await state.flushPersistence()

        #expect(FileManager.default.fileExists(atPath: configURL.path))
        let written = try String(contentsOf: configURL, encoding: .utf8)
        #expect(written.contains("[[presets.default.tabs]]"))
        #expect(written.contains("name = \"Agent\""))
        #expect(written.contains("name = \"Server\""))
        #expect(written.contains("name = \"Shell\""))
        #expect(ConchConfig.load(from: configURL) == .default)
    }

    @Test func loadOrMaterializeCreatesMissingConfigWithDefaultPresets() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-materialize-missing-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let configURL = root.appendingPathComponent("nested/config.toml")
        #expect(!FileManager.default.fileExists(atPath: configURL.path))

        let loaded = ConchConfig.loadOrMaterialize(from: configURL)
        #expect(loaded == .default)
        #expect(FileManager.default.fileExists(atPath: configURL.path))

        let written = try String(contentsOf: configURL, encoding: .utf8)
        #expect(written.contains("[[presets.default.tabs]]"))
        #expect(ConchConfig.load(from: configURL) == .default)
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
}

struct WorkspaceRecipeTests {
    @Test func parsesAgentServerShellTabs() {
        let toml = """
            [[tabs]]
            name = "Agent"
            kind = "agent"
            cmd = "antigravity"

            [[tabs]]
            name = "Server"
            kind = "server"
            cmd = "pnpm dev"

            [[tabs]]
            name = "Shell"
            kind = "shell"
            """
        let recipe = WorkspaceRecipe.parse(toml)
        #expect(
            recipe.tabs == [
                TabRecipe(name: "Agent", kind: .agent, cmd: "antigravity"),
                TabRecipe(name: "Server", kind: .server, cmd: "pnpm dev"),
                TabRecipe(name: "Shell", kind: .shell, cmd: nil),
            ])
    }

    @Test func invalidKindFallsBackToShellAndMissingNameIsDerived() {
        let toml = """
            [[tabs]]
            kind = "bogus"

            [[tabs]]
            kind = "server"
            cmd = "   "
            """
        let recipe = WorkspaceRecipe.parse(toml)
        #expect(recipe.tabs.count == 2)
        #expect(recipe.tabs[0] == TabRecipe(name: "Shell", kind: .shell, cmd: nil))
        #expect(recipe.tabs[1] == TabRecipe(name: "Server", kind: .server, cmd: nil))
    }

    @Test func dropsEmptyBlocksAndIgnoresUnknownSections() {
        let toml = """
            [settings]
            name = "ignored"

            [[tabs]]

            [[tabs]]
            name = "Only"
            """
        let recipe = WorkspaceRecipe.parse(toml)
        #expect(recipe.tabs == [TabRecipe(name: "Only", kind: .shell, cmd: nil)])
        #expect(WorkspaceRecipe.parse("not toml at all").tabs.isEmpty)
    }

    @Test func loadsFromWorkspaceDirectory() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-recipe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        #expect(WorkspaceRecipe.load(forWorkspaceAt: directory) == nil)

        let toml = "[[tabs]]\nname = \"Dev\"\nkind = \"server\"\ncmd = \"go run .\"\n"
        try toml.write(
            to: directory.appendingPathComponent(WorkspaceRecipe.fileName),
            atomically: true, encoding: .utf8)

        #expect(
            WorkspaceRecipe.load(forWorkspaceAt: directory)?.tabs == [
                TabRecipe(name: "Dev", kind: .server, cmd: "go run .")
            ])
    }
}
