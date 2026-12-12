import Foundation
import Observation

@Observable
@MainActor
final class Workspace: Identifiable {
    let id: UUID
    let rootURL: URL
    var tabs: [TerminalTab]
    var activeTabID: UUID?
    var gitBranch: String?
    var linesAdded: Int = 0
    var linesRemoved: Int = 0
    var unstagedFileCount: Int = 0

    var name: String {
        rootURL.lastPathComponent
    }

    var activeTab: TerminalTab? {
        tabs.first { $0.id == activeTabID } ?? tabs.first
    }

    var hasError: Bool {
        tabs.contains { $0.hasError }
    }

    var hasLineDiff: Bool {
        linesAdded > 0 || linesRemoved > 0
    }

    init(
        id: UUID = UUID(),
        rootURL: URL,
        tabs: [TerminalTab]? = nil,
        activeTabID: UUID? = nil
    ) {
        self.id = id
        self.rootURL = rootURL
        let initialTabs = tabs ?? [TerminalTab(name: "Shell", kind: .shell)]
        self.tabs = initialTabs
        if let activeTabID, initialTabs.contains(where: { $0.id == activeTabID }) {
            self.activeTabID = activeTabID
        } else {
            self.activeTabID = initialTabs.first?.id
        }
    }

    @discardableResult
    func addTab(name: String? = nil, kind: TerminalTab.Kind = .shell, command: String? = nil)
        -> TerminalTab
    {
        let resolvedName: String
        if let name {
            resolvedName = name
        } else {
            let shellCount = tabs.filter { $0.kind == .shell }.count
            resolvedName = shellCount == 0 ? "Shell" : "Shell \(shellCount + 1)"
        }

        let tab = TerminalTab(name: resolvedName, kind: kind, initialCommand: command)
        tabs.append(tab)
        activeTabID = tab.id
        return tab
    }

    func closeTab(id: UUID) {
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0.id == id }) else {
            return
        }
        tabs.remove(at: index)
        if activeTabID == id {
            let nextIndex = min(index, tabs.count - 1)
            activeTabID = tabs[nextIndex].id
        }
    }

    func selectTab(at oneBasedIndex: Int) {
        let index = oneBasedIndex - 1
        guard tabs.indices.contains(index) else { return }
        activeTabID = tabs[index].id
    }

    @discardableResult
    func moveTab(fromID sourceID: UUID, toID destinationID: UUID) -> Bool {
        guard sourceID != destinationID,
            let sourceIndex = tabs.firstIndex(where: { $0.id == sourceID }),
            let destinationIndex = tabs.firstIndex(where: { $0.id == destinationID })
        else {
            return false
        }
        let tab = tabs.remove(at: sourceIndex)
        tabs.insert(tab, at: destinationIndex)
        return true
    }

    @discardableResult
    func moveActiveTab(offset: Int) -> Bool {
        guard offset != 0,
            let activeID = activeTab?.id,
            let currentIndex = tabs.firstIndex(where: { $0.id == activeID })
        else {
            return false
        }
        let targetIndex = currentIndex + offset
        guard tabs.indices.contains(targetIndex) else { return false }
        let tab = tabs.remove(at: currentIndex)
        tabs.insert(tab, at: targetIndex)
        return true
    }
}
