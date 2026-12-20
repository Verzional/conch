import Foundation
import Testing

@testable import Conch

struct TerminalBlockExtractorTests {
    @Test func extractsLatestBlockFromSingleLinePrompt() {
        let transcript = """
            ~/Home/Xcode/Conch [main] $ echo first
            first
            ~/Home/Xcode/Conch [main] $ ls -1
            AGENTS.md
            Conch
            README.md
            ~/Home/Xcode/Conch [main] $
            """

        let block = TerminalBlockExtractor.extractLatestBlock(from: transcript)
        #expect(block == CommandBlock(command: "ls -1", output: "AGENTS.md\nConch\nREADME.md"))
    }

    @Test func extractsMultipleBlocksWithExactRowIndices() {
        let transcript = [
            "~/repo [main] $ echo one",
            "one",
            "~/repo [main] $ ls",
            "README.md",
            "Conch",
            "~/repo [main] $",
        ].joined(separator: "\n")

        let blocks = TerminalBlockExtractor.extractBlocks(from: transcript)
        #expect(
            blocks == [
                IndexedCommandBlock(
                    command: "echo one",
                    output: "one",
                    promptStartRow: 0,
                    commandRow: 0,
                    endRow: 1,
                    isTruncatedAtTop: false
                ),
                IndexedCommandBlock(
                    command: "ls",
                    output: "README.md\nConch",
                    promptStartRow: 2,
                    commandRow: 2,
                    endRow: 4,
                    isTruncatedAtTop: false
                ),
            ]
        )

        #expect(TerminalBlockExtractor.block(atViewportRow: 0, in: blocks) == blocks[0])
        #expect(TerminalBlockExtractor.block(atViewportRow: 1, in: blocks) == blocks[0])
        #expect(TerminalBlockExtractor.block(atViewportRow: 2, in: blocks) == blocks[1])
        #expect(TerminalBlockExtractor.block(atViewportRow: 4, in: blocks) == blocks[1])
        #expect(TerminalBlockExtractor.block(atViewportRow: 5, in: blocks) == nil)
    }

    @Test func extractsMultilineStarshipBlocksIncludingHeaderRows() {
        let transcript = [
            "~/Home/Xcode/Conch on main via swift",
            "❯ echo hello",
            "hello",
            "~/Home/Xcode/Conch on main via swift",
            "❯ git status --short",
            " M README.md",
            " M docs/TASKS.md",
            "~/Home/Xcode/Conch on main via swift",
            "❯",
        ].joined(separator: "\n")

        let blocks = TerminalBlockExtractor.extractBlocks(from: transcript)
        #expect(blocks.count == 2)
        #expect(
            blocks[0]
                == IndexedCommandBlock(
                    command: "echo hello",
                    output: "hello",
                    promptStartRow: 0,
                    commandRow: 1,
                    endRow: 2,
                    isTruncatedAtTop: false
                )
        )
        #expect(
            blocks[1]
                == IndexedCommandBlock(
                    command: "git status --short",
                    output: " M README.md\n M docs/TASKS.md",
                    promptStartRow: 3,
                    commandRow: 4,
                    endRow: 6,
                    isTruncatedAtTop: false
                )
        )
        #expect(TerminalBlockExtractor.block(atViewportRow: 3, in: blocks) == blocks[1])
        #expect(TerminalBlockExtractor.block(atViewportRow: 7, in: blocks) == nil)
    }

    @Test func usesActivePromptSigilToIgnoreFalsePromptsInOutput() {
        let transcript = [
            "~/repo on main",
            "❯ cat script.sh",
            "# comment line",
            "$ echo not a prompt",
            "done",
            "~/repo on main",
            "❯",
        ].joined(separator: "\n")

        let blocks = TerminalBlockExtractor.extractBlocks(from: transcript)
        #expect(blocks.count == 1)
        #expect(blocks[0].command == "cat script.sh")
        #expect(blocks[0].output == "# comment line\n$ echo not a prompt\ndone")
    }

    @Test func handlesTopTruncatedBlockAndMatchesFullScrollbackBlock() {
        let viewport = [
            "line 98",
            "line 99",
            "line 100",
            "~/repo $ echo next",
            "next",
            "~/repo $",
        ].joined(separator: "\n")

        let viewportBlocks = TerminalBlockExtractor.extractBlocks(from: viewport)
        #expect(viewportBlocks.count == 2)
        #expect(
            viewportBlocks[0]
                == IndexedCommandBlock(
                    command: "",
                    output: "line 98\nline 99\nline 100",
                    promptStartRow: 0,
                    commandRow: 0,
                    endRow: 2,
                    isTruncatedAtTop: true
                )
        )

        let fullScrollback = [
            "~/repo $ seq 1 100",
            "line 1",
            "line 98",
            "line 99",
            "line 100",
            "~/repo $ echo next",
            "next",
            "~/repo $",
        ].joined(separator: "\n")

        let fullBlocks = TerminalBlockExtractor.extractBlocks(from: fullScrollback)
        let matched = TerminalBlockExtractor.matchFullBlock(
            for: viewportBlocks[0],
            in: fullBlocks
        )
        #expect(matched?.command == "seq 1 100")
        #expect(matched?.output == "line 1\nline 98\nline 99\nline 100")
    }

    @Test func matchesBottomClippedBlockByCommandAndOutputPrefix() {
        let clipped = IndexedCommandBlock(
            command: "cat big.log",
            output: "row 1\nrow 2",
            promptStartRow: 20,
            commandRow: 20,
            endRow: 22,
            isTruncatedAtTop: false
        )
        let fullBlocks = [
            IndexedCommandBlock(
                command: "cat big.log",
                output: "row 1\nrow 2\nrow 3\nrow 4",
                promptStartRow: 5,
                commandRow: 5,
                endRow: 9,
                isTruncatedAtTop: false
            )
        ]

        let matched = TerminalBlockExtractor.matchFullBlock(for: clipped, in: fullBlocks)
        #expect(matched == fullBlocks[0])
    }

    @Test func handlesRunningCommandWithoutTrailingPrompt() {
        let transcript = """
            dev@mac conch % pnpm test
            PASS src/index.test.ts
            Tests: 12 passed
            """

        let block = TerminalBlockExtractor.extractLatestBlock(from: transcript)
        #expect(
            block
                == CommandBlock(
                    command: "pnpm test",
                    output: "PASS src/index.test.ts\nTests: 12 passed"
                )
        )
    }

    @Test func handlesEmptyOutputAndTrailingSpaces() {
        let transcript = """
            ~/repo $ touch foo.txt
            ~/repo $
            """

        let block = TerminalBlockExtractor.extractLatestBlock(from: transcript)
        #expect(block == CommandBlock(command: "touch foo.txt", output: ""))
    }

    @Test func returnsEmptyForTUIAndPromptOnlyTranscripts() {
        #expect(TerminalBlockExtractor.extractBlocks(from: "").isEmpty)
        #expect(TerminalBlockExtractor.extractBlocks(from: "   \n\n").isEmpty)
        #expect(TerminalBlockExtractor.extractBlocks(from: "~/repo $ ").isEmpty)
        #expect(
            TerminalBlockExtractor.extractBlocks(from: "VIM - Vi IMproved\n~ \n~ \n-- INSERT --")
                .isEmpty)
        #expect(TerminalBlockExtractor.extractLatestBlock(from: "~/repo $ ") == nil)
    }

    @Test func formatsAllCommandAndOutputModesCleanly() {
        let multiLine = CommandBlock(command: "ls -1", output: "AGENTS.md\nREADME.md")
        #expect(multiLine.formattedText(for: .command) == "ls -1")
        #expect(multiLine.formattedText(for: .output) == "AGENTS.md\nREADME.md")
        #expect(multiLine.formattedText(for: .all) == "$ ls -1\nAGENTS.md\nREADME.md")

        let singleLine = CommandBlock(command: "pwd", output: "/repo/conch")
        #expect(singleLine.formattedText(for: .all) == "$ pwd\n/repo/conch")

        let emptyOutput = CommandBlock(command: "touch foo.txt", output: "")
        #expect(emptyOutput.formattedText(for: .all) == "$ touch foo.txt")
        #expect(!emptyOutput.formattedText(for: .all).hasSuffix("\n"))

        let truncatedNoCommand = IndexedCommandBlock(
            command: "",
            output: "tail line 1\ntail line 2",
            promptStartRow: 0,
            commandRow: 0,
            endRow: 1,
            isTruncatedAtTop: true
        )
        #expect(truncatedNoCommand.formattedText(for: .all) == "tail line 1\ntail line 2")
    }

    @Test func extractsConchHeadersWithoutBottomPromptAndPreservesPathOutputs() {
        let transcript = [
            "❯ pwd",
            "/hm/dev/Conch",
            "❯ cat script.sh",
            "# comment line",
            "$ echo not a prompt",
            "done",
            "❯ git status --short",
            " M README.md",
        ].joined(separator: "\n")

        let blocks = TerminalBlockExtractor.extractBlocks(from: transcript)
        #expect(
            blocks == [
                IndexedCommandBlock(
                    command: "pwd",
                    output: "/hm/dev/Conch",
                    promptStartRow: 0,
                    commandRow: 0,
                    endRow: 1,
                    isTruncatedAtTop: false
                ),
                IndexedCommandBlock(
                    command: "cat script.sh",
                    output: "# comment line\n$ echo not a prompt\ndone",
                    promptStartRow: 2,
                    commandRow: 2,
                    endRow: 5,
                    isTruncatedAtTop: false
                ),
                IndexedCommandBlock(
                    command: "git status --short",
                    output: " M README.md",
                    promptStartRow: 6,
                    commandRow: 6,
                    endRow: 7,
                    isTruncatedAtTop: false
                ),
            ]
        )

        #expect(
            TerminalBlockExtractor.extractLatestBlock(from: transcript)
                == CommandBlock(command: "git status --short", output: " M README.md")
        )
    }

    @Test func blankSeparatorLineBetweenConchBlocksDoesNotLeakIntoOutputOrEndRow() {
        let lines = [
            "❯ pwd",
            "/repo/conch",
            "",
            "❯ ls -1",
            "AGENTS.md",
            "README.md",
            "",
            "❯ touch empty.txt",
        ]

        let blocks = TerminalBlockExtractor.extractBlocks(fromViewportLines: lines)
        #expect(
            blocks == [
                IndexedCommandBlock(
                    command: "pwd",
                    output: "/repo/conch",
                    promptStartRow: 0,
                    commandRow: 0,
                    endRow: 1,
                    isTruncatedAtTop: false
                ),
                IndexedCommandBlock(
                    command: "ls -1",
                    output: "AGENTS.md\nREADME.md",
                    promptStartRow: 3,
                    commandRow: 3,
                    endRow: 5,
                    isTruncatedAtTop: false
                ),
                IndexedCommandBlock(
                    command: "touch empty.txt",
                    output: "",
                    promptStartRow: 7,
                    commandRow: 7,
                    endRow: 7,
                    isTruncatedAtTop: false
                ),
            ]
        )
        #expect(!blocks[0].output.hasSuffix("\n"))
        #expect(!blocks[1].output.hasSuffix("\n"))
        #expect(TerminalBlockExtractor.block(atViewportRow: 2, in: blocks) == nil)
        #expect(TerminalBlockExtractor.block(atViewportRow: 6, in: blocks) == nil)
    }

    @Test func extractsBottomAnchoredBlocksWithManyLeadingBlankRowsAndExactViewportIndices() {
        let leadingBlanks = Array(repeating: "", count: 22)
        let lines =
            leadingBlanks + [
                "❯ ls",
                "AGENTS.md",
                "Conch",
                "README.md",
                "❯ pwd",
                "/hm/dev/Conch",
                "",
            ]
        let transcript = lines.joined(separator: "\n")

        let blocks = TerminalBlockExtractor.extractBlocks(from: transcript)
        #expect(
            blocks == [
                IndexedCommandBlock(
                    command: "ls",
                    output: "AGENTS.md\nConch\nREADME.md",
                    promptStartRow: 22,
                    commandRow: 22,
                    endRow: 25,
                    isTruncatedAtTop: false
                ),
                IndexedCommandBlock(
                    command: "pwd",
                    output: "/hm/dev/Conch",
                    promptStartRow: 26,
                    commandRow: 26,
                    endRow: 27,
                    isTruncatedAtTop: false
                ),
            ]
        )

        #expect(TerminalBlockExtractor.block(atViewportRow: 0, in: blocks) == nil)
        #expect(TerminalBlockExtractor.block(atViewportRow: 21, in: blocks) == nil)
        #expect(TerminalBlockExtractor.block(atViewportRow: 22, in: blocks) == blocks[0])
        #expect(TerminalBlockExtractor.block(atViewportRow: 25, in: blocks) == blocks[0])
        #expect(TerminalBlockExtractor.block(atViewportRow: 26, in: blocks) == blocks[1])
        #expect(TerminalBlockExtractor.block(atViewportRow: 27, in: blocks) == blocks[1])
        #expect(TerminalBlockExtractor.block(atViewportRow: 28, in: blocks) == nil)
    }

    @Test func normalizesFullHeightAndTrimmedBottomAnchoredViewportLinesForLinksAndBlocks() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-viewport-align-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let readme = tempRoot.appendingPathComponent("README.md")
        try Data("# Conch\n".utf8).write(to: readme)

        // Case 1: Full-height blank-padded viewport dump (30 rows + trailing newline)
        let fullPadded =
            (Array(repeating: "", count: 27) + ["❯ ls", "README.md", ""]).joined(separator: "\n")
            + "\n"
        let fullLines = TerminalBlockExtractor.normalizeViewportLines(
            fullPadded,
            expectedRowCount: 30,
            alignToBottomIfTrimmed: true
        )
        #expect(fullLines.count == 30)
        #expect(fullLines[27] == "❯ ls")
        #expect(fullLines[28] == "README.md")

        let fullBlocks = TerminalBlockExtractor.extractBlocks(fromViewportLines: fullLines)
        #expect(fullBlocks.count == 1)
        #expect(fullBlocks[0].promptStartRow == 27)
        #expect(fullBlocks[0].endRow == 28)
        #expect(TerminalBlockExtractor.block(atViewportRow: 27, in: fullBlocks) == fullBlocks[0])
        #expect(TerminalBlockExtractor.block(atViewportRow: 28, in: fullBlocks) == fullBlocks[0])
        #expect(TerminalBlockExtractor.block(atViewportRow: 26, in: fullBlocks) == nil)

        let fullLink = LinkResolver.resolveToken(
            in: fullLines[28],
            at: 2,
            workingDirectory: tempRoot
        )
        #expect(
            fullLink?.link
                == .fileLocation(
                    FileLocation(url: readme.standardizedFileURL, line: nil, column: nil)
                )
        )

        // Case 2: Trimmed `write_screen_file` output (leading blank rows stripped) mapped to 30 rows
        let trimmedDump = "❯ ls\nREADME.md\n"
        let alignedLines = TerminalBlockExtractor.normalizeViewportLines(
            trimmedDump,
            expectedRowCount: 30,
            alignToBottomIfTrimmed: true
        )
        #expect(alignedLines.count == 30)
        #expect(alignedLines[27] == "❯ ls")
        #expect(alignedLines[28] == "README.md")

        let alignedBlocks = TerminalBlockExtractor.extractBlocks(fromViewportLines: alignedLines)
        #expect(alignedBlocks.count == 1)
        #expect(alignedBlocks[0].promptStartRow == 27)
        #expect(alignedBlocks[0].endRow == 28)
        #expect(
            TerminalBlockExtractor.block(atViewportRow: 28, in: alignedBlocks) == alignedBlocks[0]
        )

        let alignedLink = LinkResolver.resolveToken(
            in: alignedLines[28],
            at: 3,
            workingDirectory: tempRoot
        )
        #expect(
            alignedLink?.link
                == .fileLocation(
                    FileLocation(url: readme.standardizedFileURL, line: nil, column: nil)
                )
        )
    }
}
