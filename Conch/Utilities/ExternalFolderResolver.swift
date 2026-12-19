import AppKit
import Foundation
import UniformTypeIdentifiers

/// Pure folder validation and pasteboard URL extraction shared across Dock drops,
/// Finder "Open With", Finder Services, and sidebar/canvas drag-and-drop.
nonisolated enum ExternalFolderResolver {
    static func filterDirectories(_ urls: [URL], fileManager: FileManager = .default) -> [URL] {
        var validDirectories: [URL] = []
        var seenPaths: Set<String> = []

        for rawURL in urls where rawURL.isFileURL {
            let standardized = rawURL.standardizedFileURL
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: standardized.path, isDirectory: &isDirectory),
                isDirectory.boolValue
            else {
                continue
            }

            let resolved = standardized.resolvingSymlinksInPath()
            let resourceValues = try? resolved.resourceValues(forKeys: [.isPackageKey])
            if resourceValues?.isPackage == true {
                continue
            }

            if seenPaths.insert(standardized.path).inserted {
                validDirectories.append(standardized)
            }
        }

        return validDirectories
    }

    static func directoryURLs(
        from pasteboard: NSPasteboard,
        fileManager: FileManager = .default
    ) -> [URL] {
        if let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty {
            return filterDirectories(urls, fileManager: fileManager)
        }

        let legacyFilenamesType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        if let paths = pasteboard.propertyList(forType: legacyFilenamesType) as? [String],
            !paths.isEmpty
        {
            let urls = paths.map { URL(fileURLWithPath: $0, isDirectory: true) }
            return filterDirectories(urls, fileManager: fileManager)
        }

        return []
    }
}

/// Shared SwiftUI drop-target handler for `.fileURL` folder drags into `WorkspaceSidebar`
/// and the empty-state `TerminalHostView` canvas.
@MainActor
enum FolderDropHandler {
    @discardableResult
    static func handleDrop(
        providers: [NSItemProvider],
        onFolders: @escaping ([URL]) -> Void
    ) -> Bool {
        let matching = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        guard !matching.isEmpty else { return false }

        Task { @MainActor in
            var candidateURLs: [URL] = []
            candidateURLs.reserveCapacity(matching.count)
            for provider in matching {
                if let url = await loadFileURL(from: provider) {
                    candidateURLs.append(url)
                }
            }

            let folders = ExternalFolderResolver.filterDirectories(candidateURLs)
            if !folders.isEmpty {
                onFolders(folders)
            }
        }

        return true
    }

    private static func loadFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                continuation.resume(returning: extractURL(from: item))
            }
        }
    }

    private nonisolated static func extractURL(from item: NSSecureCoding?) -> URL? {
        if let url = item as? URL {
            return url
        }
        if let nsURL = item as? NSURL {
            return nsURL as URL
        }
        if let data = item as? Data {
            return URL(dataRepresentation: data, relativeTo: nil)
        }
        if let text = item as? String {
            if let url = URL(string: text), url.isFileURL {
                return url
            }
            return URL(fileURLWithPath: text)
        }
        return nil
    }
}
