import AppKit
import Foundation
import Testing

@testable import Conch

@MainActor
struct ExternalFolderResolverTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-folder-resolver-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func filterDirectoriesKeepsValidFoldersRejectsFilesMissingAndPackagesAndDeduplicates()
        throws
    {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let dirAlpha = root.appendingPathComponent("alpha", isDirectory: true)
        let dirBeta = root.appendingPathComponent("beta", isDirectory: true)
        let regularFile = root.appendingPathComponent("notes.txt", isDirectory: false)
        let missingDir = root.appendingPathComponent("does-not-exist", isDirectory: true)
        let appPackage = root.appendingPathComponent("FakeApp.app", isDirectory: true)
        let appContents = appPackage.appendingPathComponent("Contents", isDirectory: true)
        let remoteURL = try #require(URL(string: "https://example.com/repo"))

        try FileManager.default.createDirectory(at: dirAlpha, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirBeta, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: appContents, withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: regularFile)

        // Unstandardized path resolving to `dirAlpha` (e.g. `.../beta/../alpha`)
        let unstandardizedAlpha = dirBeta.appendingPathComponent("../alpha", isDirectory: true)

        let filtered = ExternalFolderResolver.filterDirectories([
            remoteURL,
            regularFile,
            missingDir,
            appPackage,
            unstandardizedAlpha,
            dirBeta,
            dirAlpha,
        ])

        #expect(filtered == [dirAlpha.standardizedFileURL, dirBeta.standardizedFileURL])
    }

    @Test func directoryURLsReadsPasteboardFileURLsAndLegacyFilenames() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let folder = root.appendingPathComponent("project", isDirectory: true)
        let regularFile = root.appendingPathComponent("file.swift", isDirectory: false)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("let x = 1".utf8).write(to: regularFile)

        let pboard = NSPasteboard.withUniqueName()
        defer { pboard.releaseGlobally() }

        // 1. Standard NSURL pasteboard items
        pboard.clearContents()
        pboard.writeObjects([folder as NSURL, regularFile as NSURL])
        #expect(ExternalFolderResolver.directoryURLs(from: pboard) == [folder.standardizedFileURL])

        // 2. Legacy NSFilenamesPboardType fallback
        pboard.clearContents()
        let legacyType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        pboard.declareTypes([legacyType], owner: nil)
        pboard.setPropertyList([regularFile.path, folder.path], forType: legacyType)
        #expect(ExternalFolderResolver.directoryURLs(from: pboard) == [folder.standardizedFileURL])
    }

    @Test func appDelegateBuffersColdLaunchFoldersAndDrainsOnBind() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let folderOne = root.appendingPathComponent("one", isDirectory: true)
        let folderTwo = root.appendingPathComponent("two", isDirectory: true)
        let fileIgnored = root.appendingPathComponent("readme.md", isDirectory: false)
        try FileManager.default.createDirectory(at: folderOne, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderTwo, withIntermediateDirectories: true)
        try Data("hi".utf8).write(to: fileIgnored)

        let delegate = ConchAppDelegate()
        delegate.application(NSApplication.shared, open: [folderOne, fileIgnored, folderOne])

        // Simulate Services invocation before UI binds.
        let pboard = NSPasteboard.withUniqueName()
        defer { pboard.releaseGlobally() }
        pboard.clearContents()
        pboard.writeObjects([folderTwo as NSURL])
        var serviceError: NSString?
        delegate.openInConch(pboard, userData: nil, error: &serviceError)

        var receivedBatches: [[URL]] = []
        delegate.bindExternalFolderHandler { urls in
            receivedBatches.append(urls)
        }

        #expect(receivedBatches.count == 1)
        #expect(
            receivedBatches[0] == [
                folderOne.standardizedFileURL,
                folderTwo.standardizedFileURL,
            ]
        )

        // Subsequent open calls forward directly without replaying buffered URLs.
        delegate.application(NSApplication.shared, open: [folderOne])
        #expect(receivedBatches.count == 2)
        #expect(receivedBatches[1] == [folderOne.standardizedFileURL])
    }
}
