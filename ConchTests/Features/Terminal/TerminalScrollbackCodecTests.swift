import Foundation
import Testing

@testable import Conch

struct TerminalScrollbackCodecTests {
    @Test func preservesSGRStylingAndStripsOSCCursorAndPrivateModes() {
        let raw =
            "\u{1B}]7;file://host/hm/dev/repo\u{07}"
            + "\u{1B}]133;A\u{07}"
            + "\u{1B}[2J\u{1B}[999;1H\u{1B}[?25l"
            + "\u{1B}[2m❯\u{1B}[0m \u{1B}[1mgit status\u{1B}[0m\r\n"
            + "\u{1B}[38;2;74;222;128m M README.md\n"
            + "\u{1B}]133;D;0\u{1B}\\"
            + "\n   \n"

        let sanitized = TerminalScrollbackCodec.sanitizeForPersistence(raw)
        #expect(
            sanitized
                == "\u{1B}[2m❯\u{1B}[0m \u{1B}[1mgit status\u{1B}[0m\n\u{1B}[38;2;74;222;128m M README.md\u{1B}[0m"
        )
    }

    @Test func convertsCursorForwardAndRepeatSequencesForColumnSpacing() {
        let raw = "AGENTS.md\u{1B}[3CConch\u{1B}[CREADME.md\n-\u{1B}[4b"
        let sanitized = TerminalScrollbackCodec.sanitizeForPersistence(raw)
        #expect(sanitized == "AGENTS.md   Conch README.md\n-----\u{1B}[0m")
    }

    @Test func returnsNilForEmptyOrFormattingOnlyTranscripts() {
        #expect(TerminalScrollbackCodec.sanitizeForPersistence("") == nil)
        #expect(TerminalScrollbackCodec.sanitizeForPersistence("   \n\t\n  ") == nil)
        #expect(TerminalScrollbackCodec.sanitizeForPersistence("\u{1B}[0m   \u{1B}[2m\n") == nil)
        #expect(TerminalScrollbackCodec.sanitizeForPersistence("\u{1B}[2J\u{1B}[999;1H") == nil)
    }

    @Test func capsToMaxLinesAndMaxBytesOnLineBoundaries() {
        let lines = (1...10).map { "line-\($0)" }.joined(separator: "\n")
        let cappedLines = TerminalScrollbackCodec.sanitizeForPersistence(lines, maxLines: 3)
        #expect(cappedLines == "line-8\nline-9\nline-10\u{1B}[0m")

        // Budget fits only the last two lines + reset suffix (`\x1b[0m` = 4 bytes)
        let cappedBytes = TerminalScrollbackCodec.sanitizeForPersistence(
            lines,
            maxLines: 10,
            maxBytes: "line-9\nline-10".utf8.count + 4
        )
        #expect(cappedBytes == "line-9\nline-10\u{1B}[0m")
    }

    @Test func stagesScrollbackAndInjectsRestoreEnvironmentVariable() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-scrollback-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let tabID = UUID()
        let content = "\u{1B}[2m❯\u{1B}[0m \u{1B}[1mpwd\u{1B}[0m\n/repo/conch\u{1B}[0m"
        let staged = try #require(
            ConchShellIntegration.stageRestoredScrollback(
                content,
                for: tabID,
                stagingDirectory: root
            )
        )
        #expect(try String(contentsOf: staged, encoding: .utf8) == content)
        let dirMode =
            (try FileManager.default.attributesOfItem(atPath: root.path)[.posixPermissions] as? NSNumber)?.intValue
        let fileMode =
            (try FileManager.default.attributesOfItem(atPath: staged.path)[.posixPermissions] as? NSNumber)?
            .intValue
        #expect(dirMode == 0o700)
        #expect(fileMode == 0o600)

        let defaultRestoreDir = ConchShellIntegration.defaultScrollbackRestoreDirectory()
        #expect(defaultRestoreDir.path.hasSuffix("Library/Caches/com.Verzional.Conch/scrollback-restore"))

        let env = ConchShellIntegration.environmentVariables(
            tabKind: .shell,
            initialCommand: nil,
            defaultShell: "/bin/zsh",
            restoredScrollbackFilePath: staged.path,
            userEnvironment: ["SHELL": "/bin/zsh"],
            stagedDirectoryURL: root
        )
        #expect(env["CONCH_RESTORE_SCROLLBACK_FILE"] == staged.path)
        #expect(env["CONCH_INITIAL_COMMAND"] == "")

        let emptyEnv = ConchShellIntegration.environmentVariables(
            tabKind: .shell,
            initialCommand: nil,
            defaultShell: "/bin/zsh",
            restoredScrollbackFilePath: nil,
            userEnvironment: ["SHELL": "/bin/zsh"],
            stagedDirectoryURL: root
        )
        #expect(emptyEnv["CONCH_RESTORE_SCROLLBACK_FILE"] == "")
        #expect(emptyEnv["CONCH_INITIAL_COMMAND"] == "")
    }

    @Test func cleanupStagedScrollbacksRemovesOnlyAnsiRestoreFiles() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-cleanup-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let ansiFile = try #require(
            ConchShellIntegration.stageRestoredScrollback(
                "hello\u{1B}[0m",
                for: UUID(),
                stagingDirectory: root
            )
        )
        let unrelatedFile = root.appendingPathComponent("keep.txt")
        try "keep".write(to: unrelatedFile, atomically: true, encoding: .utf8)

        #expect(FileManager.default.fileExists(atPath: ansiFile.path))
        ConchShellIntegration.cleanupStagedScrollbacks(stagingDirectory: root)

        #expect(!FileManager.default.fileExists(atPath: ansiFile.path))
        #expect(FileManager.default.fileExists(atPath: unrelatedFile.path))
    }

    @Test func sanitizesLargeSGRHeavyTranscriptInLinearTime() throws {
        var raw = ""
        for line in 0..<12_000 {
            raw += "\u{1B}[38;2;74;222;128mok\u{1B}[0m \u{1B}[1mline-\(line)\u{1B}[0m "
            raw += "\u{1B}[38;2;200;100;50mpayload-payload-payload\u{1B}[0m\n"
        }
        #expect(raw.utf8.count > 500_000)

        let start = ContinuousClock.now
        let sanitized = try #require(TerminalScrollbackCodec.sanitizeForPersistence(raw))
        let elapsed = ContinuousClock.now - start

        #expect(elapsed < .seconds(1))
        #expect(sanitized.utf8.count <= TerminalScrollbackCodec.defaultMaxBytes)
        let lines = sanitized.components(separatedBy: "\n")
        #expect(lines.count <= TerminalScrollbackCodec.defaultMaxLines)
        #expect(lines.last?.contains("line-11999") == true)
        #expect(sanitized.hasSuffix("\u{1B}[0m"))
    }

    @Test func repeatsMultiByteScalarsAndTreatsNBSPAsBlank() {
        let repeated = TerminalScrollbackCodec.sanitizeForPersistence("─\u{1B}[3b")
        #expect(repeated == "────\u{1B}[0m")

        #expect(TerminalScrollbackCodec.sanitizeForPersistence("\u{00A0}\u{00A0}\n \t") == nil)
        #expect(
            TerminalScrollbackCodec.sanitizeForPersistence("\u{00A0}\nkeep\n\u{00A0}")
                == "keep\u{1B}[0m"
        )
    }

    @Test func readsTailOfOversizedFilesOnLineBoundary() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-tail-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let small = root.appendingPathComponent("small.txt")
        try "❯ pwd\n/repo".write(to: small, atomically: true, encoding: .utf8)
        #expect(
            TerminalScrollbackCodec.readTailForPersistence(atPath: small.path) == "❯ pwd\n/repo")

        let big = root.appendingPathComponent("big.txt")
        let body = (0..<400).map { "❯ line-\($0)" }.joined(separator: "\n")
        try body.write(to: big, atomically: true, encoding: .utf8)
        let tail = try #require(
            TerminalScrollbackCodec.readTailForPersistence(atPath: big.path, maxRawBytes: 256))
        #expect(tail.utf8.count <= 256)
        #expect(tail.hasPrefix("❯ line-"))
        #expect(tail.hasSuffix("line-399"))
        #expect(!tail.contains("\u{FFFD}"))

        let giant = root.appendingPathComponent("giant.txt")
        try String(repeating: "─", count: 500).write(to: giant, atomically: true, encoding: .utf8)
        let giantTail = try #require(
            TerminalScrollbackCodec.readTailForPersistence(atPath: giant.path, maxRawBytes: 101))
        #expect(!giantTail.contains("\u{FFFD}"))
        #expect(giantTail.allSatisfy { $0 == "─" })

        #expect(
            TerminalScrollbackCodec.readTailForPersistence(
                atPath: root.appendingPathComponent("missing").path) == nil)
    }

    @Test func readAndSanitizeScrollbackFilesJoinsSanitizesAndDeletesTempFiles() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-capture-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let scrollback = root.appendingPathComponent("scrollback.txt")
        let screen = root.appendingPathComponent("screen.txt")
        try "\u{1B}[1mold\u{1B}[0m\u{1B}[2J".write(to: scrollback, atomically: true, encoding: .utf8)
        try "new".write(to: screen, atomically: true, encoding: .utf8)

        let result = TerminalInteractionController.readAndSanitizeScrollbackFiles(
            ScrollbackFilePaths(scrollbackPath: scrollback.path, screenPath: screen.path)
        )
        #expect(result == .captured("\u{1B}[1mold\u{1B}[0m\nnew\u{1B}[0m"))
        #expect(!FileManager.default.fileExists(atPath: scrollback.path))
        #expect(!FileManager.default.fileExists(atPath: screen.path))

        let skipped = TerminalInteractionController.readAndSanitizeScrollbackFiles(
            ScrollbackFilePaths(scrollbackPath: nil, screenPath: nil)
        )
        #expect(skipped == .skipped)
    }

    @Test func joinTranscriptCombinesScrollbackAndScreenForClippedBlocks() throws {
        let scrollback = "❯ long-cmd\nline-1\nline-2"
        let screen = "line-3\nline-4"

        let joined = try #require(
            TerminalInteractionController.joinTranscript(scrollback: scrollback, screen: screen)
        )
        let fullBlocks = TerminalBlockExtractor.extractBlocks(from: joined)
        let viewportBlocks = TerminalBlockExtractor.extractBlocks(from: screen)
        #expect(viewportBlocks.isEmpty)

        // Simulate a top-truncated viewport block (e.g., another prompt appeared below)
        let viewportWithNext = "line-3\nline-4\n\n❯ pwd\n/tmp"
        let combinedWithNext = try #require(
            TerminalInteractionController.joinTranscript(
                scrollback: scrollback, screen: viewportWithNext)
        )
        let allBlocks = TerminalBlockExtractor.extractBlocks(from: combinedWithNext)
        let clippedViewportBlocks = TerminalBlockExtractor.extractBlocks(from: viewportWithNext)
        let truncatedTarget = try #require(clippedViewportBlocks.first)
        #expect(truncatedTarget.isTruncatedAtTop)

        let matched = try #require(
            TerminalBlockExtractor.matchFullBlock(for: truncatedTarget, in: allBlocks)
        )
        #expect(matched.command == "long-cmd")
        #expect(matched.output == "line-1\nline-2\nline-3\nline-4")
        #expect(fullBlocks.first?.output == "line-1\nline-2\nline-3\nline-4")
    }
}
