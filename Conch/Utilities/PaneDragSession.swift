import AppKit
import Foundation
import UniformTypeIdentifiers

/// Identifies the live split pane currently being dragged within or across regular Conch windows.
nonisolated struct PaneDragSource: Equatable, Hashable, Sendable, Codable {
    let paneID: UUID
    let sourceWindowID: UUID
    let sourceWorkspaceID: UUID
    let sourceTabID: UUID
}

/// Custom internal pasteboard & UTType constants strictly isolated from external `.fileURL` drops.
nonisolated enum PaneDragPasteboard {
    static let typeIdentifier = "com.Verzional.Conch.pane-drag"
    static let pasteboardType = NSPasteboard.PasteboardType(typeIdentifier)
    static let utType = UTType(exportedAs: typeIdentifier)

    static func encode(_ source: PaneDragSource) -> Data? {
        try? JSONEncoder().encode(source)
    }

    static func decode(from data: Data) -> PaneDragSource? {
        try? JSONDecoder().decode(PaneDragSource.self, from: data)
    }

    static func readSource(from pasteboard: NSPasteboard) -> PaneDragSource? {
        guard let data = pasteboard.data(forType: pasteboardType) else { return nil }
        return decode(from: data)
    }

    static func makePasteboardItem(for source: PaneDragSource) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        if let data = encode(source) {
            item.setData(data, forType: pasteboardType)
        }
        return item
    }
}
