import Foundation
import Testing

@testable import Conch

struct EnvironmentDetectorTests {
    @Test func externalEditorFollowsPriorityOrder() {
        var remaining: Set<String> = ["cursor", "zed", "code", "windsurf", "subl", "nvim"]
        for expected in ["cursor", "zed", "code", "windsurf", "subl"] {
            #expect(EnvironmentDetector.detectExternalEditor(isExecutable: { remaining.contains($0) }) == expected)
            remaining.remove(expected)
        }
    }

    @Test func externalEditorFallsBackToEmptyString() {
        #expect(EnvironmentDetector.detectExternalEditor(isExecutable: { _ in false }) == "")
        // Agent CLIs are never mistaken for editors.
        #expect(EnvironmentDetector.detectExternalEditor(isExecutable: { $0 == "claude" }) == "")
        // Headless terminal editors are never auto-selected.
        #expect(EnvironmentDetector.detectExternalEditor(isExecutable: { $0 == "nvim" }) == "")
    }

    @Test func agentCLIFollowsPriorityOrder() {
        var remaining: Set<String> = ["claude", "codex", "gemini", "agy"]
        for expected in ["claude", "codex", "gemini", "agy"] {
            #expect(EnvironmentDetector.detectAgentCLI(isExecutable: { remaining.contains($0) }) == expected)
            remaining.remove(expected)
        }
    }

    @Test func agentCLIFallsBackToNil() {
        #expect(EnvironmentDetector.detectAgentCLI(isExecutable: { _ in false }) == nil)
        #expect(EnvironmentDetector.detectAgentCLI(isExecutable: { $0 == "cursor" }) == nil)
    }

    @Test func firstRunDefaultsCombinesProbes() {
        let installed: Set<String> = ["zed", "codex"]
        let detected = FirstRunDefaults.detect(isExecutable: { installed.contains($0) })
        #expect(detected == FirstRunDefaults(externalEditor: "zed", detectedAgentCLI: "codex"))
        #expect(FirstRunDefaults.detect(isExecutable: { _ in false }) == .none)
    }

    @Test func resolveExecutableSearchesInjectedPATH() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("conch-env-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let tool = dir.appendingPathComponent("conch-fake-tool")
        try Data("#!/bin/sh\n".utf8).write(to: tool)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)

        let resolved = EnvironmentDetector.resolveExecutable(
            named: "conch-fake-tool", environment: ["PATH": dir.path])
        #expect(resolved?.path == tool.path)
        #expect(EnvironmentDetector.resolveExecutable(named: "conch-missing-tool", environment: [:]) == nil)
        #expect(EnvironmentDetector.resolveExecutable(named: tool.path, environment: [:])?.path == tool.path)

        // Relative and empty PATH entries must be ignored.
        let originalCWD = fm.currentDirectoryPath
        fm.changeCurrentDirectoryPath(dir.deletingLastPathComponent().path)
        defer { fm.changeCurrentDirectoryPath(originalCWD) }
        let relativeDirName = dir.lastPathComponent
        #expect(
            EnvironmentDetector.resolveExecutable(
                named: "conch-fake-tool",
                environment: ["PATH": ":\(relativeDirName):.:./\(relativeDirName)"]
            ) == nil
        )
    }
}
