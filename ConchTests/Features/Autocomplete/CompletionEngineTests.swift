import Foundation
import Testing

@testable import Conch

struct CompletionEngineTests {
    // MARK: - CommandTokenizer

    @Test func tokenizerHandlesSpacesQuotesEscapesAndTrailingWhitespace() {
        let empty = CommandTokenizer.parse("   ")
        #expect(empty.isEmpty)
        #expect(empty.tokens.isEmpty)
        #expect(empty.activeToken == "")
        #expect(empty.tokenIndex == 0)

        let root = CommandTokenizer.parse("git")
        #expect(!root.isEmpty)
        #expect(root.tokens == ["git"])
        #expect(root.activeToken == "git")
        #expect(root.tokenIndex == 0)

        let trailingSpace = CommandTokenizer.parse("git ")
        #expect(trailingSpace.tokens == ["git"])
        #expect(trailingSpace.activeToken == "")
        #expect(trailingSpace.tokenIndex == 1)
        #expect(trailingSpace.activeTokenRange.isEmpty)

        let quoted = CommandTokenizer.parse(#"git commit -m "hello world" src/My\ File.swift"#)
        #expect(quoted.tokens == ["git", "commit", "-m", "hello world", "src/My File.swift"])
        #expect(quoted.activeToken == "src/My File.swift")
        #expect(quoted.tokenIndex == 4)
    }

    @Test func tokenizerAppliesReplacementsEscapesSpacesAndChainsDirectories() {
        let sub = CompletionItem(
            title: "checkout",
            kind: .subcommand,
            insertText: "checkout",
            appendSpaceOnAccept: true,
            score: 900
        )
        #expect(CommandTokenizer.applying(sub, to: "git ch") == "git checkout ")

        let dir = CompletionItem(
            title: "My Folder/",
            kind: .directory,
            insertText: "src/My Folder/",
            appendSpaceOnAccept: false,
            score: 850
        )
        #expect(CommandTokenizer.applying(dir, to: "cd src/My") == #"cd src/My\ Folder/"#)

        let history = CompletionItem(
            title: "pnpm test --watch",
            kind: .history,
            insertText: "pnpm test --watch",
            replacesEntireLine: true,
            appendSpaceOnAccept: false,
            score: 950
        )
        #expect(CommandTokenizer.applying(history, to: "pnpm te") == "pnpm test --watch")
    }

    // MARK: - Zsh History Parsing & Mtime Reload

    @Test func parsesZshHistoryExtendedFormatMetafiedBytesAndContinuations() {
        // Zsh metafies e.g. 0x83 followed by (byte ^ 0x20).
        // Encode UTF-8 "café" (0x63 0x61 0x66 0xC3 0xA9) with 0xA9 metafied as [0x83, 0x89].
        var raw = Data(": 1710000001:0;git status\n".utf8)
        raw.append(contentsOf: ": 1710000002:0;echo ".utf8)
        raw.append(contentsOf: [0x63, 0x61, 0x66, 0xC3, 0x83, 0x89, 0x0A])
        raw.append(contentsOf: "plain command\n".utf8)
        raw.append(contentsOf: ": 1710000003:0;echo one \\\ntwo\n".utf8)

        let parsed = CompletionTextMatcher.parseZshHistory(data: raw)
        #expect(parsed == ["git status", "echo café", "plain command", "echo one \ntwo"])
    }

    @Test func parsesBashHistoryWithTimestampsAndFishHistoryWithEscapes() {
        let bashRaw = Data(
            """
            #1710000001
            git status
            #1710000002
              pnpm test --watch  

            # not a timestamp comment
            echo hello
            """.utf8
        )
        #expect(
            CompletionTextMatcher.parseBashHistory(data: bashRaw)
                == ["git status", "pnpm test --watch", "# not a timestamp comment", "echo hello"]
        )

        let fishRaw = Data(
            """
            - cmd: git status
              when: 1710000001
            - cmd: echo foo\\\\bar\\\\baz
              when: 1710000002
              paths:
                - /tmp/file.txt
            - cmd: echo line1\\nline2
              when: 1710000003
            """.utf8
        )
        #expect(
            CompletionTextMatcher.parseFishHistory(data: fishRaw)
                == ["git status", #"echo foo\bar\baz"#, "echo line1\nline2"]
        )
    }

    @Test func switchesShellHistorySourcesWithoutStaleCacheBleed() async throws {
        let fakeHome = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-multish-hist-\(UUID().uuidString)", isDirectory: true)
        let fishShareDir = fakeHome.appendingPathComponent(".local/share/fish", isDirectory: true)
        try FileManager.default.createDirectory(at: fishShareDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fakeHome) }

        try Data(": 1710000001:0;zsh-only-cmd --flag\n".utf8).write(
            to: fakeHome.appendingPathComponent(".zsh_history")
        )
        try Data("#1710000002\nbash-only-cmd --flag\n".utf8).write(
            to: fakeHome.appendingPathComponent(".bash_history")
        )
        try Data("- cmd: fish-only-cmd --flag\n  when: 1710000003\n".utf8).write(
            to: fishShareDir.appendingPathComponent("fish_history")
        )

        let engine = CompletionEngine(homeDirectoryURL: fakeHome)

        let zshResults = await engine.suggest(for: "zsh-only", workingDirectory: fakeHome, shell: .zsh)
        #expect(zshResults.contains { $0.kind == .history && $0.insertText == "zsh-only-cmd --flag" })

        let bashResults = await engine.suggest(
            for: "bash-only",
            workingDirectory: fakeHome,
            shell: .bash
        )
        #expect(bashResults.contains { $0.kind == .history && $0.insertText == "bash-only-cmd --flag" })
        let bashBleed = await engine.suggest(for: "zsh-only", workingDirectory: fakeHome, shell: .bash)
        #expect(!bashBleed.contains { $0.insertText == "zsh-only-cmd --flag" })

        let fishResults = await engine.suggest(
            for: "fish-only",
            workingDirectory: fakeHome,
            shell: .fish
        )
        #expect(fishResults.contains { $0.kind == .history && $0.insertText == "fish-only-cmd --flag" })

        let unsupportedResults = await engine.suggest(
            for: "zsh-only",
            workingDirectory: fakeHome,
            shell: .unsupported
        )
        #expect(unsupportedResults.isEmpty)
    }

    @Test func historySuggestionsRankDeduplicateAndReloadOnMtimeChange() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-hist-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let historyURL = tempDir.appendingPathComponent(".zsh_history")
        let initial = """
            : 1710000001:0;echo alpha
            : 1710000002:0;echo beta
            : 1710000003:0;echo beta
            """
        try Data(initial.utf8).write(to: historyURL)

        let engine = CompletionEngine(historyFileURL: historyURL, homeDirectoryURL: tempDir)

        // Empty/whitespace input returns [] immediately.
        let emptyResults = await engine.suggest(for: "   ", workingDirectory: tempDir)
        #expect(emptyResults.isEmpty)

        let first = await engine.suggest(for: "echo ", workingDirectory: tempDir)
        let histItems = first.filter { $0.kind == .history }
        #expect(histItems.map(\.insertText) == ["echo beta", "echo alpha"])

        // Exact match with input is excluded.
        let exact = await engine.suggest(for: "echo beta", workingDirectory: tempDir)
        let hasExactEchoBeta = exact.contains { $0.kind == .history && $0.insertText == "echo beta" }
        #expect(!hasExactEchoBeta)

        // Update file with a new size/mtime and verify automatic reload.
        let updated = initial + "\n: 1710000099:0;echo gamma-new\n"
        try Data(updated.utf8).write(to: historyURL)
        let afterReload = await engine.suggest(for: "echo gam", workingDirectory: tempDir)
        let hasGamma = afterReload.contains {
            $0.kind == .history && $0.insertText == "echo gamma-new"
        }
        #expect(hasGamma)
    }

    // MARK: - Bundled JSON Specs & Nested Subcommands/Flags

    @Test func loadsAllTenBundledSpecsAndResolvesNestedSubcommandsAndAliases() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-specs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let emptyHistory = tempDir.appendingPathComponent(".zsh_history")
        let engine = CompletionEngine(
            historyFileURL: emptyHistory,
            homeDirectoryURL: tempDir,
            bundle: .main
        )

        // Verify all 10 root specs + `agy` alias resolve from Bundle.main.
        for root in [
            "git", "pnpm", "npm", "bun", "yarn", "go", "cargo", "docker", "gh", "antigravity", "agy",
        ] {
            let results = await engine.suggest(for: root, workingDirectory: tempDir)
            #expect(
                results.contains(where: { $0.kind == .command && $0.insertText == root }),
                "Expected bundled root spec for '\(root)'"
            )
        }

        // Nested subcommand: `docker compose ` -> `up`, `down`, `logs`
        let composeSubs = await engine.suggest(for: "docker compose ", workingDirectory: tempDir)
        #expect(composeSubs.contains(where: { $0.kind == .subcommand && $0.insertText == "up" }))
        #expect(composeSubs.contains(where: { $0.kind == .subcommand && $0.insertText == "down" }))

        // Nested subcommand + flags: `gh pr create --` -> `--draft`, `--fill`
        let prFlags = await engine.suggest(for: "gh pr create --", workingDirectory: tempDir)
        #expect(prFlags.contains(where: { $0.kind == .flag && $0.insertText == "--draft" }))
        #expect(prFlags.contains(where: { $0.kind == .flag && $0.insertText == "--fill" }))

        // Alias traversal: `agy ch` -> `chat`
        let agySubs = await engine.suggest(for: "agy ch", workingDirectory: tempDir)
        #expect(agySubs.contains(where: { $0.kind == .subcommand && $0.insertText == "chat" }))

        // Cargo flags: `cargo build --r` -> `--release`
        let cargoFlags = await engine.suggest(for: "cargo build --r", workingDirectory: tempDir)
        #expect(cargoFlags.contains(where: { $0.kind == .flag && $0.insertText == "--release" }))
    }

    // MARK: - Dynamic Generators & Live Filesystem Paths

    @Test func suggestsPackageScriptsGitBranchesAndLiveFilesystemPaths() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-dyn-\(UUID().uuidString)", isDirectory: true)
        let nestedDir = root.appendingPathComponent("packages/app", isDirectory: true)
        let hiddenDir = root.appendingPathComponent(".hidden-dir", isDirectory: true)
        let headsDir = root.appendingPathComponent(".git/refs/heads/feature", isDirectory: true)

        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: hiddenDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: headsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // package.json scripts
        let packageJSON = """
            {
              "name": "conch-fixture",
              "scripts": {
                "dev": "vite",
                "typecheck": "tsc --noEmit"
              }
            }
            """
        try Data(packageJSON.utf8).write(to: root.appendingPathComponent("package.json"))

        // Loose + packed git branches
        try Data("0123456789abcdef\n".utf8).write(
            to: root.appendingPathComponent(".git/refs/heads/main")
        )
        try Data("0123456789abcdef\n".utf8).write(
            to: headsDir.appendingPathComponent("autocomplete")
        )
        try Data("# pack-refs\n0123456789abcdef refs/heads/release/1.0\n".utf8).write(
            to: root.appendingPathComponent(".git/packed-refs")
        )

        // Regular files for path filtering
        try Data("hi\n".utf8).write(to: root.appendingPathComponent("README.md"))
        try Data("secret\n".utf8).write(to: root.appendingPathComponent(".env.local"))

        let engine = CompletionEngine(
            historyFileURL: root.appendingPathComponent(".missing_history"),
            homeDirectoryURL: root,
            bundle: .main
        )

        // 1. package.json scripts via `pnpm run `
        let scripts = await engine.suggest(for: "pnpm run typ", workingDirectory: root)
        let matchedTypecheck = scripts.first {
            $0.kind == .script && $0.insertText == "typecheck"
        }
        #expect(matchedTypecheck?.subtitle == "tsc --noEmit")

        // 1b. npm / bun / yarn script generators
        for command in ["npm run typ", "bun run typ", "bun typ", "yarn run typ", "yarn typ"] {
            let items = await engine.suggest(for: command, workingDirectory: root)
            #expect(
                items.contains { $0.kind == .script && $0.insertText == "typecheck" },
                "Expected package script suggestion for '\(command)'"
            )
        }

        // 2. Git branches from a nested subdirectory (walks up to find `.git`)
        let branches = await engine.suggest(for: "git switch ", workingDirectory: nestedDir)
        let branchNames = Set(branches.filter { $0.kind == .branch }.map(\.insertText))
        #expect(branchNames.contains("main"))
        #expect(branchNames.contains("feature/autocomplete"))
        #expect(branchNames.contains("release/1.0"))

        // 3. `cd ` suggests directories ONLY and hides dotfiles by default
        let cdItems = await engine.suggest(for: "cd ", workingDirectory: root)
        let packagesDir = cdItems.first { $0.kind == .directory && $0.insertText == "packages/" }
        #expect(packagesDir != nil)
        #expect(packagesDir?.appendSpaceOnAccept == false)
        let cdHasFiles = cdItems.contains { $0.kind == .file }
        let cdHasDotfiles = cdItems.contains { $0.insertText.hasPrefix(".") }
        #expect(!cdHasFiles)
        #expect(!cdHasDotfiles)

        // 4. Typing `.` reveals dotfiles/dotdirs
        let cdDotItems = await engine.suggest(for: "cd .h", workingDirectory: root)
        let hasHiddenDir = cdDotItems.contains {
            $0.kind == .directory && $0.insertText == ".hidden-dir/"
        }
        #expect(hasHiddenDir)

        // 5. `cat ` suggests files too
        let catItems = await engine.suggest(for: "cat RE", workingDirectory: root)
        let readmeItem = catItems.first { $0.kind == .file && $0.insertText == "README.md" }
        #expect(readmeItem != nil)
        #expect(readmeItem?.appendSpaceOnAccept == true)
    }

    @Test func prioritizesTokenZeroAndArgPathsAndTamesHistoryNoise() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-path-ac-\(UUID().uuidString)", isDirectory: true)
        let scriptsDir = root.appendingPathComponent("scripts", isDirectory: true)
        let nestedDir = scriptsDir.appendingPathComponent("helpers", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try Data("#!/bin/sh\necho ok\n".utf8).write(
            to: scriptsDir.appendingPathComponent("verify.sh")
        )
        try Data("notes\n".utf8).write(to: scriptsDir.appendingPathComponent("notes.txt"))
        try Data("junk\n".utf8).write(to: scriptsDir.appendingPathComponent(".DS_Store"))

        let historyURL = root.appendingPathComponent(".zsh_history")
        let historyText = """
            : 1710000001:0;python3 - <<'EOF' \\
            print("./scripts/verify.sh") \\
            EOF
            : 1710000002:0;echo ./scripts/verify.sh
            : 1710000003:0;git status --short
            : 1710000004:0;cd scripts/helpers
            : 1710000005:0;cd other-place
            : 1710000006:0;cd third-place
            : 1710000007:0;pnpm test --watch
            : 1710000008:0;pnpm build
            : 1710000009:0;pnpm lint
            """
        try Data(historyText.utf8).write(to: historyURL)

        let engine = CompletionEngine(
            historyFileURL: historyURL,
            homeDirectoryURL: root,
            bundle: .main
        )

        // 1. Token 0 path shape `./scripts/` lists directory & executable script first, hides .DS_Store,
        //    excludes multi-line heredocs and unrelated non-prefix history (`echo ./scripts/verify.sh`).
        let scriptResults = await engine.suggest(for: "./scripts/", workingDirectory: root)
        #expect(scriptResults.first?.insertText == "./scripts/helpers/")
        #expect(scriptResults.first?.kind == .directory)
        #expect(scriptResults.contains { $0.insertText == "./scripts/verify.sh" })
        #expect(!scriptResults.contains { $0.title == ".DS_Store" })
        #expect(!scriptResults.contains { $0.insertText.contains("EOF") })
        #expect(!scriptResults.contains { $0.insertText == "echo ./scripts/verify.sh" })

        // Verify executable/script `.sh` ranks ahead of plain `.txt` at tokenIndex == 0.
        let verifyIdx = scriptResults.firstIndex { $0.insertText == "./scripts/verify.sh" }
        let notesIdx = scriptResults.firstIndex { $0.insertText == "./scripts/notes.txt" }
        #expect(verifyIdx != nil && notesIdx != nil && verifyIdx! < notesIdx!)

        // 2. Broadened path commands (`sh `, `zed `) suggest live pwd entries after trailing space.
        let shResults = await engine.suggest(for: "sh ", workingDirectory: root)
        #expect(shResults.first?.kind == .directory)
        #expect(shResults.first?.insertText == "scripts/")

        // 3. `cd ` ranks live directories strictly above history and caps history at <= 2.
        let cdResults = await engine.suggest(for: "cd ", workingDirectory: root)
        let firstDirIdx = cdResults.firstIndex { $0.kind == .directory }
        let firstHistIdx = cdResults.firstIndex { $0.kind == .history }
        #expect(firstDirIdx != nil)
        if let firstDirIdx, let firstHistIdx {
            #expect(firstDirIdx < firstHistIdx)
        }
        let cdHistoryCount = cdResults.filter { $0.kind == .history }.count
        #expect(cdHistoryCount <= 2)
        #expect(!cdResults.contains { $0.kind == .history && !$0.insertText.hasPrefix("cd ") })

        // 4. History matcher rejects fuzzy subsequence noise (`gsts` must NOT match `git status --short`).
        #expect(CompletionTextMatcher.historyScore(query: "gsts", candidate: "git status --short") == nil)
        #expect(CompletionTextMatcher.historyScore(query: "git st", candidate: "git status --short") != nil)
        #expect(
            CompletionTextMatcher.historyScore(query: "python3", candidate: "python3 - <<'EOF'\nhi\nEOF")
                == nil
        )
    }

    // MARK: - AutocompletePopoverState

    @Test func popoverStateNavigationEnterSemanticsAndDraftDismissal() {
        var popover = AutocompletePopoverState()
        #expect(!popover.isVisible)
        #expect(popover.selectedItem == nil)
        #expect(!popover.shouldAcceptOnEnter)

        let items = [
            CompletionItem(title: "status", kind: .subcommand, insertText: "status", score: 900),
            CompletionItem(title: "switch", kind: .subcommand, insertText: "switch", score: 850),
            CompletionItem(title: "stash", kind: .subcommand, insertText: "stash", score: 800),
        ]

        popover.update(items: items, forDraft: "git s")
        #expect(popover.isVisible)
        #expect(popover.selectedIndex == 0)
        #expect(popover.selectedItem?.insertText == "status")
        // Before user presses Up/Down, Enter must NOT hijack command execution.
        #expect(!popover.hasUserNavigatedSelection)
        #expect(!popover.shouldAcceptOnEnter)

        // Navigating down enables Enter-to-accept and advances selection.
        popover.moveDown()
        #expect(popover.selectedIndex == 1)
        #expect(popover.selectedItem?.insertText == "switch")
        #expect(popover.hasUserNavigatedSelection)
        #expect(popover.shouldAcceptOnEnter)

        // Wrap around at top/bottom.
        popover.moveDown()
        #expect(popover.selectedIndex == 2)
        popover.moveDown()
        #expect(popover.selectedIndex == 0)
        popover.moveUp()
        #expect(popover.selectedIndex == 2)

        // Esc dismissal stays dismissed for the same draft.
        popover.dismiss(forDraft: "git s")
        #expect(!popover.isVisible)
        #expect(popover.dismissedForDraft == "git s")
        popover.update(items: items, forDraft: "git s")
        #expect(!popover.isVisible)

        // Editing the draft (or clearing dismissal) re-enables popover display.
        popover.update(items: items, forDraft: "git st")
        #expect(popover.isVisible)
        #expect(!popover.hasUserNavigatedSelection)

        popover.reset()
        #expect(!popover.isVisible)
        #expect(popover.dismissedForDraft == nil)
    }
}
