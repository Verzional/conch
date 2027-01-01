import AppKit
import Foundation
import GhosttyTerminal

// MARK: - Docked Vertical-Grow Re-Anchor Policy

/// Pure policy computing how many rows to shift sparse docked terminal output downward
/// when the viewport grows vertically while idle at the prompt.
nonisolated enum DockedBottomAnchorPolicy {
    static func scrollDownRows(
        viewportLines: [String],
        previousRows: Int,
        currentRows: Int
    ) -> Int {
        guard previousRows > 0, currentRows > previousRows, !viewportLines.isEmpty else {
            return 0
        }
        let inspectedCount = min(currentRows, viewportLines.count)
        guard
            let lastNonEmptyRow = (0..<inspectedCount).last(where: { index in
                viewportLines[index].contains(where: { !$0.isWhitespace })
            })
        else {
            return 0
        }
        let trailingBlankRows = (currentRows - 1) - lastNonEmptyRow
        let excessBlankRows = max(0, trailingBlankRows - 1)
        return min(currentRows - previousRows, excessBlankRows)
    }
}

// MARK: - Terminal Interaction Controller

/// Bridges Ghostty's synchronous `onOpenURL`/`onHoverLink` hooks, `Cmd+Click` file-path fallback,
/// calm `Cmd`-hold hover previews, per-block hover tracking, and `⌘⇧C` command block copying.
@MainActor
final class TerminalInteractionController {
    weak var state: TerminalViewState?
    var fallbackWorkingDirectory: URL
    var externalEditor: String
    var keybindings: KeybindingMap = .default
    var isDockedInputActive = false
    private(set) var isBlockHoverSuppressed = false
    var onHoveredPreviewChange: ((String?) -> Void)?
    var onHoveredBlockChange: ((_ target: HoveredBlockTarget?, _ immediate: Bool) -> Void)?
    var onTerminalMouseDown: (() -> Void)?
    var onEnsureInputBarFocused: (() -> Void)?
    var onPlainClickFocusInputBar: (() -> Void)?
    var onRedirectTypingToInputBar: ((NSEvent) -> Void)?
    var onRestoreFocusAfterCommandClick: (() -> Void)?
    var onSurfaceNonZeroLayout: (() -> Void)?
    var onRawPTYInput: (() -> Void)?
    var onSearchEvent: ((TerminalSearchEvent) -> Void)?
    var isSplitProvider: (() -> Bool)?
    var canMovePaneToNewTabProvider: (() -> Bool)?
    var onContextMenuAction: ((TerminalContextMenuAction) -> Void)?

    private var pendingTextCapture: ((String) -> Void)?
    private var pendingFilePathCapture: ((String) -> Void)?
    private var didHandleNativeLinkOnMouseUp = false
    private var nativeHoverURL: String?
    private var cachedViewportLines: [String]?
    private var lastHoveredCell: TerminalViewportCell?
    private var lastHoveredResult: TerminalCommandHoverResult = .none
    private var currentPreview: String?

    private var cachedBlocks: [IndexedCommandBlock]?
    private var cachedViewportRowCount: Int = 0
    private var isBlockCacheDirty = true
    private var lastInvalidatedAt: TimeInterval = 0
    private var pendingHoverCaptureTask: Task<Void, Never>?
    private var currentHoveredBlock: HoveredBlockTarget?

    private static let cacheDebounceInterval: TimeInterval = 0.12

    init(
        fallbackWorkingDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        externalEditor: String = ConchConfig.default.externalEditor
    ) {
        self.fallbackWorkingDirectory = fallbackWorkingDirectory
        self.externalEditor = externalEditor
    }

    // MARK: - Hook Attachment & Lifecycle

    func attach(to state: TerminalViewState, platformView: TerminalView? = nil) {
        self.state = state

        state.onOpenURL = { [weak self] url, kind in
            self?.handleOpenURL(url, kind: kind) ?? true
        }

        state.onHoverLink = { [weak self] url in
            self?.handleNativeHoverLink(url)
        }

        state.onSearch = { [weak self] event in
            self?.onSearchEvent?(event)
        }

        attachPlatformViewHooks(on: state, platformView: platformView)
    }

    func setDockedInputActive(
        _ active: Bool,
        on state: TerminalViewState,
        platformView: TerminalView? = nil
    ) {
        isDockedInputActive = active
        if let view = (platformView ?? state.attachedPlatformView) as? ConchTerminalView {
            view.isDockedInputActive = active
        }
    }

    func setBlockHoverSuppressed(_ suppressed: Bool) {
        guard isBlockHoverSuppressed != suppressed else { return }
        isBlockHoverSuppressed = suppressed
        if suppressed {
            pendingHoverCaptureTask?.cancel()
            pendingHoverCaptureTask = nil
            publishHoveredBlock(nil, immediate: true)
        }
    }

    func attachPlatformViewHooks(
        on state: TerminalViewState,
        platformView: TerminalView? = nil,
        isActive: Bool? = nil
    ) {
        guard let view = (platformView ?? state.attachedPlatformView) as? ConchTerminalView else {
            return
        }

        if let isActive {
            view.isInteractionEnabled = isActive
        }
        view.isDockedInputActive = isDockedInputActive
        view.keybindings = keybindings

        view.surfaceMetricsProvider = { [weak state] in
            state?.surfaceSize
        }

        view.isMouseCapturedProvider = { [weak state] in
            guard let state else { return false }
            return state.isMouseCaptured || state.surface?.isMouseCaptured == true
        }

        view.contextMenuStateProvider = { [weak self, weak view] in
            let isSplit = self?.isSplitProvider?() ?? false
            return TerminalContextMenuState(
                hasSelection: view?.selectionRegion != nil,
                hasPasteboardText: ConchTerminalView.hasPasteboardText(),
                isSplit: isSplit,
                canMovePaneToNewTab: isSplit && (self?.canMovePaneToNewTabProvider?() ?? true)
            )
        }

        view.onContextMenuAction = { [weak self] action in
            self?.onContextMenuAction?(action)
        }

        view.onWillHandleMouseUp = { [weak self] in
            self?.didHandleNativeLinkOnMouseUp = false
        }

        view.onCommandClickResolve = { [weak self] surfacePoint, scale in
            self?.handleCommandClickResolve(surfacePoint: surfacePoint, scale: scale) ?? false
        }

        view.onCommandHover = { [weak self] surfacePoint, scale in
            self?.handleCommandHover(surfacePoint: surfacePoint, scale: scale) ?? .none
        }

        view.onCommandHoverExit = { [weak self] in
            self?.clearHoverState()
        }

        view.onPassiveHoverRow = { [weak self] row, viewHeight, scale in
            self?.handlePassiveHoverRow(row, viewHeight: viewHeight, scale: scale)
        }

        view.onPassiveHoverExit = { [weak self] in
            self?.handlePassiveHoverExit()
        }

        view.onContentInvalidated = { [weak self] in
            self?.invalidateBlockCache(clearHover: true)
        }

        view.onMouseDownFocus = { [weak self] in
            self?.onTerminalMouseDown?()
        }

        view.onEnsureInputBarFocused = { [weak self] in
            self?.onEnsureInputBarFocused?()
        }

        view.onPlainClickFocusInputBar = { [weak self] in
            self?.onPlainClickFocusInputBar?()
        }

        view.onRedirectTypingToInputBar = { [weak self] event in
            self?.onRedirectTypingToInputBar?(event)
        }

        view.onRestoreFocusAfterCommandClick = { [weak self] in
            self?.onRestoreFocusAfterCommandClick?()
        }

        view.onNonZeroLayout = { [weak self] in
            self?.onSurfaceNonZeroLayout?()
        }

        view.onRawPTYInput = { [weak self] in
            self?.onRawPTYInput?()
        }

        if view.bounds.width > 0 && view.bounds.height > 0 {
            onSurfaceNonZeroLayout?()
        }
    }

    // MARK: - Search, Block Copy & Scrollback Capture

    func needsConfirmClose(paneIsCommandRunning: Bool) -> Bool {
        if paneIsCommandRunning {
            return true
        }
        guard let state else { return false }
        if state.isMouseCaptured || state.surface?.isMouseCaptured == true {
            return true
        }
        return false
    }

    func performSearch(query: String) {
        guard let state, state.surface != nil else { return }
        if query.isEmpty {
            _ = state.performBindingAction("end_search")
        } else {
            _ = state.performBindingAction("search:\(query)")
        }
    }

    func navigateSearch(_ direction: TerminalSearchDirection) {
        guard let state, state.surface != nil else { return }
        _ = state.performBindingAction(direction.ghosttyBindingAction)
    }

    func endSearch() {
        guard let state, state.surface != nil else { return }
        _ = state.performBindingAction("end_search")
    }

    @discardableResult
    func clearScreenAndScrollback() -> Bool {
        guard let state, state.surface != nil else { return false }
        return state.performBindingAction("clear_screen")
    }

    func cancelPendingHoverCapture() {
        pendingHoverCaptureTask?.cancel()
        pendingHoverCaptureTask = nil
    }

    func invalidateBlockCache(clearHover: Bool = true) {
        isBlockCacheDirty = true
        cachedBlocks = nil
        cachedViewportRowCount = 0
        lastInvalidatedAt = ProcessInfo.processInfo.systemUptime
        pendingHoverCaptureTask?.cancel()
        pendingHoverCaptureTask = nil

        if clearHover {
            publishHoveredBlock(nil, immediate: true)
        }
    }

    func copyLatestBlock(mode: BlockCopyMode) -> String? {
        guard
            let transcript = captureCombinedPlainTranscript(),
            let block = TerminalBlockExtractor.extractLatestBlock(from: transcript)
        else {
            return nil
        }

        return writeToPasteboard(block.formattedText(for: mode))
    }

    func copyBlock(_ target: IndexedCommandBlock, mode: BlockCopyMode) -> String? {
        let mayBeClipped =
            target.isTruncatedAtTop
            || (cachedViewportRowCount > 0 && target.endRow >= cachedViewportRowCount - 2)

        let resolved: IndexedCommandBlock
        if mayBeClipped,
            let transcript = captureCombinedPlainTranscript()
        {
            let fullBlocks = TerminalBlockExtractor.extractBlocks(from: transcript)
            resolved = TerminalBlockExtractor.matchFullBlock(for: target, in: fullBlocks) ?? target
        } else {
            resolved = target
        }

        return writeToPasteboard(resolved.formattedText(for: mode))
    }

    /// Asks Ghostty to dump the tab's ANSI scrollback + visible screen (falling back to plain
    /// text if VT export is unavailable) and returns only the temp-file paths. The files are
    /// read, sanitized, and deleted off `@MainActor` via `readAndSanitizeScrollbackFiles`.
    func captureScrollbackFilesForPersistence() -> ScrollbackFileCaptureResult {
        guard let state,
            let surface = state.surface,
            !surface.isMouseCaptured
        else {
            return .skipped
        }

        let scrollbackPath =
            captureFilePath(action: "write_scrollback_file:open,vt")
            ?? captureFilePath(action: "write_scrollback_file:open")
        let screenPath =
            captureFilePath(action: "write_screen_file:open,vt")
            ?? captureFilePath(action: "write_screen_file:open")

        return .files(ScrollbackFilePaths(scrollbackPath: scrollbackPath, screenPath: screenPath))
    }

    /// Reads a bounded tail of each dump, joins, sanitizes, and deletes the temp files.
    nonisolated static func readAndSanitizeScrollbackFiles(
        _ files: ScrollbackFilePaths
    ) -> ScrollbackCaptureResult {
        defer {
            for path in [files.scrollbackPath, files.screenPath].compactMap({ $0 }) {
                try? FileManager.default.removeItem(atPath: path)
            }
        }

        let scrollback = files.scrollbackPath.flatMap {
            TerminalScrollbackCodec.readTailForPersistence(atPath: $0)
        }
        let screen = files.screenPath.flatMap {
            TerminalScrollbackCodec.readTailForPersistence(atPath: $0)
        }

        guard let combined = joinTranscript(scrollback: scrollback, screen: screen) else {
            return .skipped
        }
        return .captured(TerminalScrollbackCodec.sanitizeForPersistence(combined))
    }

    /// Synchronous capture used at quit time; the dump is small because only dirty tabs reach it
    /// and reads are bounded to the tail of each file.
    func captureScrollbackForPersistence() -> ScrollbackCaptureResult {
        switch captureScrollbackFilesForPersistence() {
        case .skipped:
            return .skipped
        case .files(let files):
            return Self.readAndSanitizeScrollbackFiles(files)
        }
    }

    private func captureCombinedPlainTranscript() -> String? {
        let scrollback = captureText(action: "write_scrollback_file:open")
        let screen = captureText(action: "write_screen_file:open")
        guard let combined = Self.joinTranscript(scrollback: scrollback, screen: screen),
            !combined.isEmpty
        else {
            return nil
        }
        return combined
    }

    nonisolated static func joinTranscript(scrollback: String?, screen: String?) -> String? {
        guard scrollback != nil || screen != nil else { return nil }
        switch (scrollback, screen) {
        case (let sb?, let sc?) where !sb.isEmpty && !sc.isEmpty:
            return sb.hasSuffix("\n") ? (sb + sc) : (sb + "\n" + sc)
        case (let sb?, _) where !sb.isEmpty:
            return sb
        case (_, let sc?) where !sc.isEmpty:
            return sc
        default:
            return ""
        }
    }

    // MARK: - Passive Per-Block Hover

    private func handlePassiveHoverRow(_ row: Int, viewHeight: CGFloat, scale: CGFloat) {
        guard let state,
            let surface = state.surface,
            TerminalInputBarPolicy.shouldAllowPassiveBlockHover(
                isCommandHidden: isBlockHoverSuppressed,
                isMouseCaptured: surface.isMouseCaptured
            )
        else {
            publishHoveredBlock(nil, immediate: true)
            return
        }

        pendingHoverCaptureTask?.cancel()
        pendingHoverCaptureTask = nil

        if !isBlockCacheDirty, let blocks = cachedBlocks {
            resolveAndPublishHoveredBlock(
                row: row,
                blocks: blocks,
                viewHeight: viewHeight,
                scale: scale
            )
            return
        }

        let elapsed = ProcessInfo.processInfo.systemUptime - lastInvalidatedAt
        if elapsed < Self.cacheDebounceInterval {
            let remainingMs = Int(ceil((Self.cacheDebounceInterval - elapsed) * 1000))
            pendingHoverCaptureTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(max(1, remainingMs)))
                guard !Task.isCancelled, let self else { return }
                self.refreshBlockCacheAndPublish(row: row, viewHeight: viewHeight, scale: scale)
            }
        } else {
            refreshBlockCacheAndPublish(row: row, viewHeight: viewHeight, scale: scale)
        }
    }

    private func handlePassiveHoverExit() {
        pendingHoverCaptureTask?.cancel()
        pendingHoverCaptureTask = nil
        publishHoveredBlock(nil, immediate: false)
    }

    private func refreshBlockCacheAndPublish(row: Int, viewHeight: CGFloat, scale: CGFloat) {
        guard let state,
            let surface = state.surface,
            TerminalInputBarPolicy.shouldAllowPassiveBlockHover(
                isCommandHidden: isBlockHoverSuppressed,
                isMouseCaptured: surface.isMouseCaptured
            ),
            let lines = captureViewportLines(from: surface, metrics: state.surfaceSize)
        else {
            publishHoveredBlock(nil, immediate: true)
            return
        }

        let blocks = TerminalBlockExtractor.extractBlocks(fromViewportLines: lines)
        cachedBlocks = blocks
        cachedViewportRowCount = lines.count
        isBlockCacheDirty = false

        resolveAndPublishHoveredBlock(
            row: row,
            blocks: blocks,
            viewHeight: viewHeight,
            scale: scale
        )
    }

    private func resolveAndPublishHoveredBlock(
        row: Int,
        blocks: [IndexedCommandBlock],
        viewHeight: CGFloat,
        scale: CGFloat
    ) {
        guard let block = TerminalBlockExtractor.block(atViewportRow: row, in: blocks),
            let metrics = state?.surfaceSize,
            let anchorY = TerminalLinkUnderlineLayout.blockAnchorY(
                for: block,
                metrics: metrics,
                viewHeight: viewHeight,
                scale: scale
            )
        else {
            publishHoveredBlock(nil, immediate: false)
            return
        }

        publishHoveredBlock(HoveredBlockTarget(block: block, anchorY: anchorY), immediate: false)
    }

    private func publishHoveredBlock(_ target: HoveredBlockTarget?, immediate: Bool) {
        if target == currentHoveredBlock && (target == nil || !immediate) {
            return
        }
        currentHoveredBlock = target
        onHoveredBlockChange?(target, immediate)
    }

    // MARK: - Link & Command-Hover Handlers

    private func handleOpenURL(_ url: String, kind: TerminalOpenURLKind) -> Bool {
        if kind == .text, let capturePath = pendingFilePathCapture {
            pendingFilePathCapture = nil
            capturePath(url)
            return true
        }
        if kind == .text, let capture = pendingTextCapture {
            pendingTextCapture = nil
            let contents = (try? String(contentsOfFile: url, encoding: .utf8)) ?? ""
            try? FileManager.default.removeItem(atPath: url)
            capture(contents)
            return true
        }

        didHandleNativeLinkOnMouseUp = true
        guard
            let resolved = LinkResolver.resolve(
                raw: url,
                workingDirectory: effectiveWorkingDirectory()
            )
        else {
            return true
        }
        return openResolvedLink(resolved)
    }

    private func handleNativeHoverLink(_ url: String?) {
        if let url, !url.isEmpty,
            let resolved = LinkResolver.resolve(
                raw: url,
                workingDirectory: effectiveWorkingDirectory()
            )
        {
            nativeHoverURL = resolved.previewText
            publishPreview(resolved.previewText)
        } else {
            nativeHoverURL = nil
            if !lastHoveredResult.hasLink {
                publishPreview(nil)
            }
        }
    }

    private func handleCommandClickResolve(surfacePoint: CGPoint, scale: CGFloat) -> Bool {
        if didHandleNativeLinkOnMouseUp {
            return true
        }

        guard let state,
            let surface = state.surface,
            !surface.isMouseCaptured
        else {
            return false
        }

        let metrics = state.surfaceSize
        guard let cell = surface.viewportCell(at: surfacePoint, scale: scale),
            let lines = captureViewportLines(from: surface, metrics: metrics),
            lines.indices.contains(cell.row),
            let result = LinkResolver.resolveToken(
                in: lines[cell.row],
                at: cell.column,
                workingDirectory: effectiveWorkingDirectory()
            )
        else {
            return false
        }

        return openResolvedLink(result.link)
    }

    private func handleCommandHover(
        surfacePoint: CGPoint,
        scale: CGFloat
    ) -> TerminalCommandHoverResult {
        if let nativeHoverURL, !nativeHoverURL.isEmpty {
            lastHoveredResult = .nativeLink
            publishPreview(nativeHoverURL)
            return .nativeLink
        }

        guard let state,
            let surface = state.surface,
            !surface.isMouseCaptured
        else {
            lastHoveredResult = .none
            publishPreview(nil)
            return .none
        }

        guard let cell = surface.viewportCell(at: surfacePoint, scale: scale) else {
            lastHoveredCell = nil
            lastHoveredResult = .none
            publishPreview(nil)
            return .none
        }

        if cell == lastHoveredCell {
            return lastHoveredResult
        }
        lastHoveredCell = cell

        let lines: [String]
        if let cachedViewportLines {
            lines = cachedViewportLines
        } else if let captured = captureViewportLines(
            from: surface,
            metrics: state.surfaceSize
        ) {
            cachedViewportLines = captured
            lines = captured
        } else {
            lastHoveredResult = .none
            publishPreview(nil)
            return .none
        }

        guard lines.indices.contains(cell.row),
            let result = LinkResolver.resolveToken(
                in: lines[cell.row],
                at: cell.column,
                workingDirectory: effectiveWorkingDirectory()
            )
        else {
            lastHoveredResult = .none
            publishPreview(nil)
            return .none
        }

        let span = TerminalLinkSpan(row: cell.row, columnRange: result.match.columnRange)
        lastHoveredResult = .localFile(span)
        publishPreview(result.link.previewText)
        return lastHoveredResult
    }

    private func clearHoverState() {
        cachedViewportLines = nil
        lastHoveredCell = nil
        lastHoveredResult = .none
        nativeHoverURL = nil
        publishPreview(nil)
    }

    private func openResolvedLink(_ link: ResolvedLink) -> Bool {
        switch link {
        case .webURL(let url):
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            configuration.addsToRecentItems = false
            DispatchQueue.main.async {
                NSWorkspace.shared.open(url, configuration: configuration) { app, _ in
                    guard let app else { return }
                    Task { @MainActor in
                        NSApp.yieldActivation(to: app)
                        app.activate()
                    }
                }
            }
            return true
        case .fileLocation(let location):
            ExternalEditorLauncher.open(location, editor: externalEditor)
            return true
        }
    }

    private func writeToPasteboard(_ text: String) -> String? {
        guard !text.isEmpty else { return nil }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        return text
    }

    /// Reads the live top-down viewport rows directly from Ghostty's grid (`readCells`, zero temp files).
    func readViewportLines() -> [String]? {
        guard let state, let surface = state.surface else { return nil }
        return captureViewportLines(from: surface, metrics: state.surfaceSize)
    }

    /// Reads exact top-down viewport rows `0..<metrics.rows` directly from Ghostty's live grid
    /// via `readCells(..., viewport: true)` (zero temp files, exact row alignment even on
    /// bottom-anchored screens), falling back to normalized `write_screen_file:open` if needed.
    // MARK: - Surface Capture & Working Directory Helpers

    private func captureViewportLines(
        from surface: TerminalSurface,
        metrics: TerminalGridMetrics?
    ) -> [String]? {
        if let metrics {
            let rows = Int(metrics.rows)
            let columns = Int(metrics.columns)
            if rows > 0, columns > 0 {
                var lines: [String] = []
                lines.reserveCapacity(rows)
                var succeeded = true
                for row in 0..<rows {
                    let start = row * columns
                    let end = start + columns - 1
                    guard
                        let read = surface.readCells(
                            start...end,
                            columns: columns,
                            viewport: true
                        )
                    else {
                        succeeded = false
                        break
                    }
                    lines.append(read.text)
                }
                if succeeded {
                    return lines
                }
            }
        }

        guard let rawText = captureText(action: "write_screen_file:open") else {
            return nil
        }
        let expectedRows = Int(metrics?.rows ?? 0)
        return TerminalBlockExtractor.normalizeViewportLines(
            rawText,
            expectedRowCount: expectedRows,
            alignToBottomIfTrimmed: true
        )
    }

    private func captureFilePath(action: String) -> String? {
        guard let state, state.surface != nil else { return nil }
        var captured: String?
        pendingFilePathCapture = { path in
            captured = path
        }
        let performed = state.performBindingAction(action)
        pendingFilePathCapture = nil
        return performed ? captured : nil
    }

    private func captureText(action: String) -> String? {
        guard let state, state.surface != nil else { return nil }
        var captured: String?
        pendingTextCapture = { text in
            captured = text
        }
        let performed = state.performBindingAction(action)
        pendingTextCapture = nil
        return performed ? captured : nil
    }

    private func effectiveWorkingDirectory() -> URL {
        if let raw = state?.workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines),
            !raw.isEmpty
        {
            if raw.lowercased().hasPrefix("file://"), let url = URL(string: raw), url.isFileURL {
                return url.standardizedFileURL
            }
            return URL(fileURLWithPath: raw, isDirectory: true).standardizedFileURL
        }
        return fallbackWorkingDirectory.standardizedFileURL
    }

    private func publishPreview(_ preview: String?) {
        guard preview != currentPreview else { return }
        currentPreview = preview
        onHoveredPreviewChange?(preview)
    }
}
