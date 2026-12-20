import AppKit
import SwiftUI

/// Pure selection index arithmetic for the workspace quick switcher.
nonisolated enum WorkspaceQuickSwitcherSelection {
    static func clampedIndex(_ index: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(index, 0), count - 1)
    }

    static func movedIndex(from currentIndex: Int, by delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let clamped = clampedIndex(currentIndex, count: count)
        return ((clamped + delta) % count + count) % count
    }
}

/// Pure fuzzy matching for the workspace quick switcher.
nonisolated enum WorkspaceMatcher {
    struct Candidate: Equatable, Sendable {
        let id: UUID
        let name: String
        let path: String
    }

    static func filter(_ candidates: [Candidate], query: String) -> [UUID] {
        filterItems(candidates, name: \.name, path: \.path, query: query).map(\.id)
    }

    static func filterURLs(_ urls: [URL], query: String) -> [URL] {
        filterItems(urls, name: { $0.lastPathComponent }, path: { $0.path }, query: query)
    }

    static func filter(
        open: [Candidate],
        recent: [URL],
        query: String
    ) -> (open: [UUID], recent: [URL]) {
        (
            open: filter(open, query: query),
            recent: filterURLs(recent, query: query)
        )
    }

    private static func filterItems<Item>(
        _ items: [Item],
        name: (Item) -> String,
        path: (Item) -> String,
        query: String
    ) -> [Item] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return items }

        var scored: [(score: Int, index: Int, item: Item)] = []
        for (index, item) in items.enumerated() {
            if let score = score(name: name(item), path: path(item), needle: needle) {
                scored.append((score, index, item))
            }
        }
        scored.sort { lhs, rhs in
            lhs.score != rhs.score ? lhs.score < rhs.score : lhs.index < rhs.index
        }
        return scored.map(\.item)
    }

    private static func score(name rawName: String, path rawPath: String, needle: String) -> Int? {
        let name = rawName.lowercased()
        let path = rawPath.lowercased()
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

private enum SwitcherEntry: Identifiable {
    case open(Workspace)
    case recent(URL)

    var id: String {
        switch self {
        case .open(let workspace):
            return "open:\(workspace.id.uuidString)"
        case .recent(let url):
            return "recent:\(url.standardizedFileURL.path)"
        }
    }
}

@MainActor
struct WorkspaceQuickSwitcher: View {
    let appState: AppState

    @State private var query = ""
    @State private var selectedIndex = 0
    @State private var focusRequestID = UUID()
    @Environment(\.conchPalette) private var palette

    private var filteredEntries: (open: [Workspace], recent: [URL], flat: [SwitcherEntry]) {
        let candidates = appState.workspaces.map {
            WorkspaceMatcher.Candidate(id: $0.id, name: $0.name, path: $0.rootURL.path)
        }
        let matched = WorkspaceMatcher.filter(
            open: candidates,
            recent: appState.availableRecentWorkspaceURLs,
            query: query
        )
        let byID = Dictionary(uniqueKeysWithValues: appState.workspaces.map { ($0.id, $0) })
        let openWorkspaces = matched.open.compactMap { byID[$0] }
        let recentURLs = matched.recent
        let flat = openWorkspaces.map(SwitcherEntry.open) + recentURLs.map(SwitcherEntry.recent)
        return (open: openWorkspaces, recent: recentURLs, flat: flat)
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
        .onChange(of: query) { _, _ in selectedIndex = 0 }
        .onChange(of: filteredEntries.flat.count) { _, newCount in
            selectedIndex = WorkspaceQuickSwitcherSelection.clampedIndex(
                selectedIndex,
                count: newCount
            )
        }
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

            QuickSwitcherTextField(
                text: $query,
                placeholder: "Switch workspace...",
                textColor: NSColor(palette.textPrimary),
                placeholderColor: NSColor(palette.textMuted),
                focusRequestID: focusRequestID,
                onMoveUp: { moveSelection(by: -1) },
                onMoveDown: { moveSelection(by: 1) },
                onSubmit: selectCurrent,
                onDismiss: dismiss
            )
            .frame(maxWidth: .infinity)
            .frame(height: 18)
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
    }

    private var results: some View {
        let matched = filteredEntries
        let entries = matched.flat
        let recentStartIndex = matched.open.count
        return ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 2) {
                    if entries.isEmpty {
                        Text("No matching workspaces")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(palette.textMuted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 18)
                    } else {
                        ForEach(Array(matched.open.enumerated()), id: \.element.id) { index, workspace in
                            let entry = SwitcherEntry.open(workspace)
                            SwitcherRow(
                                name: workspace.name,
                                path: workspace.rootURL.path,
                                iconColor: workspace.hasError ? palette.errorRose : palette.textSecondary,
                                trailingText: workspace.gitBranch,
                                isSelected: index == selectedIndex
                            ) {
                                select(entry)
                            }
                            .id(entry.id)
                        }

                        if !matched.recent.isEmpty {
                            Text("RECENT")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .tracking(0.8)
                                .foregroundStyle(palette.textMuted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.top, matched.open.isEmpty ? 4 : 8)
                                .padding(.bottom, 2)

                            ForEach(Array(matched.recent.enumerated()), id: \.element) { offset, url in
                                let entry = SwitcherEntry.recent(url)
                                let index = recentStartIndex + offset
                                SwitcherRow(
                                    name: url.lastPathComponent,
                                    path: url.path,
                                    iconColor: palette.textMuted,
                                    trailingText: "Recent",
                                    isSelected: index == selectedIndex
                                ) {
                                    select(entry)
                                }
                                .id(entry.id)
                            }
                        }
                    }
                }
                .padding(6)
            }
            .scrollIndicators(.never)
            .frame(maxHeight: 280)
            .onChange(of: selectedIndex) { _, index in
                guard entries.indices.contains(index) else { return }
                reader.scrollTo(entries[index].id)
            }
        }
    }

    private func moveSelection(by delta: Int) {
        selectedIndex = WorkspaceQuickSwitcherSelection.movedIndex(
            from: selectedIndex,
            by: delta,
            count: filteredEntries.flat.count
        )
    }

    private func selectCurrent() {
        let entries = filteredEntries.flat
        guard entries.indices.contains(selectedIndex) else { return }
        select(entries[selectedIndex])
    }

    private func select(_ entry: SwitcherEntry) {
        switch entry {
        case .open(let workspace):
            appState.activeWorkspaceID = workspace.id
        case .recent(let url):
            _ = appState.addOrFocusWorkspace(at: url)
        }
        dismiss()
    }

    private func dismiss() {
        appState.isQuickSwitcherOpen = false
    }
}

@MainActor
private struct SwitcherRow: View {
    let name: String
    let path: String
    let iconColor: Color
    let trailingText: String?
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
                    .foregroundStyle(iconColor)
                    .frame(width: 14)

                Text(name)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)

                Text(
                    PathDisplayFormatter.abbreviatedPath(path, homePath: homePath)
                )
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(palette.textMuted)
                .lineLimit(1)
                .truncationMode(.head)

                Spacer(minLength: 4)

                if let trailingText {
                    Text(trailingText)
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

/// Borderless single-line `NSTextField` using the window's shared field editor (no extra
/// persistent `NSTextView`, LP-002 safe) with `↑`/`↓`, `Return`, and `Esc` handling and
/// smart quotes/autocorrect disabled.
@MainActor
private struct QuickSwitcherTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let textColor: NSColor
    let placeholderColor: NSColor
    let focusRequestID: UUID
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onSubmit: () -> Void
    let onDismiss: () -> Void

    private static let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(frame: .zero)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.lineBreakMode = .byTruncatingHead
        field.usesSingleLineMode = true
        field.maximumNumberOfLines = 1
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.font = Self.font
        field.delegate = context.coordinator
        applyAppearance(to: field, coordinator: context.coordinator)
        field.stringValue = text
        context.coordinator.lastFocusRequestID = focusRequestID
        scheduleFocus(field)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        applyAppearance(to: field, coordinator: context.coordinator)

        if field.stringValue != text {
            field.stringValue = text
        }

        if context.coordinator.lastFocusRequestID != focusRequestID {
            context.coordinator.lastFocusRequestID = focusRequestID
            scheduleFocus(field)
        }
    }

    private func applyAppearance(to field: NSTextField, coordinator: Coordinator) {
        if coordinator.lastTextColor != textColor {
            coordinator.lastTextColor = textColor
            field.textColor = textColor
            if let editor = field.currentEditor() as? NSTextView {
                editor.insertionPointColor = textColor
            }
        }
        if coordinator.lastPlaceholderColor != placeholderColor
            || coordinator.lastPlaceholder != placeholder
        {
            coordinator.lastPlaceholderColor = placeholderColor
            coordinator.lastPlaceholder = placeholder
            let attributes: [NSAttributedString.Key: Any] = [
                .foregroundColor: placeholderColor,
                .font: Self.font,
            ]
            field.placeholderAttributedString = NSAttributedString(
                string: placeholder,
                attributes: attributes
            )
        }
    }

    private func scheduleFocus(_ field: NSTextField) {
        DispatchQueue.main.async { [weak field] in
            guard let field,
                let window = field.window,
                window.isVisible,
                window.isKeyWindow,
                window.attachedSheet == nil,
                NSApp.modalWindow == nil
            else {
                return
            }
            window.makeFirstResponder(field)
            if let editor = field.currentEditor() as? NSTextView {
                Self.configureFieldEditor(editor, insertionColor: field.textColor)
            }
        }
    }

    fileprivate static func configureFieldEditor(_ editor: NSTextView, insertionColor: NSColor?) {
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isGrammarCheckingEnabled = false
        if let insertionColor {
            editor.insertionPointColor = insertionColor
        }
        if #available(macOS 14.0, *) {
            for subview in editor.subviews {
                if let indicator = subview as? NSTextInsertionIndicator,
                    !indicator.automaticModeOptions.isEmpty
                {
                    indicator.automaticModeOptions = []
                }
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: QuickSwitcherTextField
        var lastFocusRequestID: UUID?
        var lastTextColor: NSColor?
        var lastPlaceholderColor: NSColor?
        var lastPlaceholder: String?

        init(parent: QuickSwitcherTextField) {
            self.parent = parent
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            if let field = obj.object as? NSTextField,
                let editor = field.currentEditor() as? NSTextView
            {
                QuickSwitcherTextField.configureFieldEditor(
                    editor,
                    insertionColor: field.textColor
                )
            }
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            let value = field.stringValue
            if parent.text != value {
                parent.text = value
            }
        }

        func control(
            _ control: NSControl,
            textView: NSTextView,
            doCommandBy commandSelector: Selector
        ) -> Bool {
            switch commandSelector {
            case #selector(NSResponder.moveUp(_:)):
                parent.onMoveUp()
                return true
            case #selector(NSResponder.moveDown(_:)):
                parent.onMoveDown()
                return true
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onDismiss()
                return true
            default:
                return false
            }
        }
    }
}
