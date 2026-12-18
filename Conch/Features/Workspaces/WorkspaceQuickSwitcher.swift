import SwiftUI

/// Pure fuzzy matching for the workspace quick switcher.
nonisolated enum WorkspaceMatcher {
    struct Candidate: Equatable, Sendable {
        let id: UUID
        let name: String
        let path: String
    }

    static func filter(_ candidates: [Candidate], query: String) -> [UUID] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return candidates.map(\.id) }

        var scored: [(score: Int, index: Int, id: UUID)] = []
        for (index, candidate) in candidates.enumerated() {
            if let score = score(candidate, needle: needle) {
                scored.append((score, index, candidate.id))
            }
        }
        scored.sort { lhs, rhs in
            lhs.score != rhs.score ? lhs.score < rhs.score : lhs.index < rhs.index
        }
        return scored.map(\.id)
    }

    static func abbreviatedPath(_ path: String, homePath: String) -> String {
        var home = homePath
        while home.count > 1, home.hasSuffix("/") { home.removeLast() }
        guard !home.isEmpty, home != "/" else { return path }
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    private static func score(_ candidate: Candidate, needle: String) -> Int? {
        let name = candidate.name.lowercased()
        let path = candidate.path.lowercased()
        if name == needle { return 0 }
        if name.hasPrefix(needle) { return 1 }
        if name.contains(needle) { return 2 }
        if path.contains(needle) { return 3 }
        if isSubsequence(needle, of: name) { return 4 }
        return nil
    }

    private static func isSubsequence(_ needle: String, of haystack: String) -> Bool {
        var remaining = needle[...]
        for character in haystack {
            guard let first = remaining.first else { return true }
            if character == first { remaining = remaining.dropFirst() }
        }
        return remaining.isEmpty
    }
}

@MainActor
struct WorkspaceQuickSwitcher: View {
    let appState: AppState

    @State private var query = ""
    @State private var selectedIndex = 0
    @FocusState private var isSearchFocused: Bool
    @Environment(\.conchPalette) private var palette

    private var filteredWorkspaces: [Workspace] {
        let candidates = appState.workspaces.map {
            WorkspaceMatcher.Candidate(id: $0.id, name: $0.name, path: $0.rootURL.path)
        }
        let ids = WorkspaceMatcher.filter(candidates, query: query)
        let byID = Dictionary(uniqueKeysWithValues: appState.workspaces.map { ($0.id, $0) })
        return ids.compactMap { byID[$0] }
    }

    var body: some View {
        ZStack(alignment: .center) {
            Color.black.opacity(palette.dragShadowOpacity)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: dismiss)

            card
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { isSearchFocused = true }
        .onChange(of: query) { _, _ in selectedIndex = 0 }
        .onExitCommand(perform: dismiss)
    }

    private var card: some View {
        VStack(spacing: 0) {
            searchField
            palette.hairline.frame(height: 1)
            results
        }
        .frame(width: 440)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.sidebar)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(palette.hairlineElevated, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: .black.opacity(palette.popoverShadowOpacity), radius: 24, y: 8)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12.5))
                .foregroundStyle(palette.textMuted)

            TextField("Switch workspace...", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(palette.textPrimary)
                .focused($isSearchFocused)
                .onSubmit(selectCurrent)
                .onKeyPress(.downArrow) { moveSelection(by: 1) }
                .onKeyPress(.upArrow) { moveSelection(by: -1) }
                .onKeyPress(.escape) {
                    dismiss()
                    return .handled
                }
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
    }

    private var results: some View {
        let workspaces = filteredWorkspaces
        return ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 2) {
                    if workspaces.isEmpty {
                        Text("No matching workspaces")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(palette.textMuted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 18)
                    }
                    ForEach(Array(workspaces.enumerated()), id: \.element.id) { index, workspace in
                        SwitcherRow(workspace: workspace, isSelected: index == selectedIndex) {
                            select(workspace)
                        }
                        .id(workspace.id)
                    }
                }
                .padding(6)
            }
            .scrollIndicators(.never)
            .frame(maxHeight: 280)
            .onChange(of: selectedIndex) { _, index in
                guard workspaces.indices.contains(index) else { return }
                reader.scrollTo(workspaces[index].id)
            }
        }
    }

    private func moveSelection(by delta: Int) -> KeyPress.Result {
        let count = filteredWorkspaces.count
        guard count > 0 else { return .handled }
        selectedIndex = (selectedIndex + delta + count) % count
        return .handled
    }

    private func selectCurrent() {
        let workspaces = filteredWorkspaces
        guard workspaces.indices.contains(selectedIndex) else { return }
        select(workspaces[selectedIndex])
    }

    private func select(_ workspace: Workspace) {
        appState.activeWorkspaceID = workspace.id
        dismiss()
    }

    private func dismiss() {
        appState.isQuickSwitcherOpen = false
    }
}

@MainActor
private struct SwitcherRow: View {
    let workspace: Workspace
    let isSelected: Bool
    let onSelect: () -> Void

    @State private var isHovered = false
    @Environment(\.conchPalette) private var palette

    private var homePath: String {
        FileManager.default.homeDirectoryForCurrentUser.path
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .font(.system(size: 12.5))
                    .foregroundStyle(
                        workspace.hasError ? palette.errorRose : palette.textSecondary
                    )
                    .frame(width: 14)

                Text(workspace.name)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)

                Text(
                    WorkspaceMatcher.abbreviatedPath(
                        workspace.rootURL.path, homePath: homePath)
                )
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(palette.textMuted)
                .lineLimit(1)
                .truncationMode(.head)

                Spacer(minLength: 4)

                if let branch = workspace.gitBranch {
                    Text(branch)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(palette.textMuted)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        isSelected
                            ? palette.activeRow : (isHovered ? palette.hoverRow : .clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
