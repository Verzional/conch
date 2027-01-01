import AppKit
import CoreGraphics
import Foundation
import GhosttyTerminal
import Observation

nonisolated enum ScrollbackCaptureResult: Equatable, Sendable {
    case captured(String?)
    case skipped
}

/// Temp-file paths Ghostty wrote for a scrollback/screen dump (consumed and deleted off-main).
nonisolated struct ScrollbackFilePaths: Equatable, Sendable {
    let scrollbackPath: String?
    let screenPath: String?
}

nonisolated enum ScrollbackFileCaptureResult: Equatable, Sendable {
    case files(ScrollbackFilePaths)
    case skipped
}

nonisolated enum SplitAxis: String, Codable, Equatable, Sendable {
    case horizontal
    case vertical
}

nonisolated enum SplitDirection: Equatable, Sendable {
    case left
    case right
    case up
    case down
}

nonisolated enum PaneDropZone: Equatable, Hashable, Sendable {
    case left
    case right
    case top
    case bottom
    case center
}

/// Parent split metadata captured before closing a pane so `⌘⇧T` can restore it on the same side
/// and ratio without disturbing surviving sibling PTYs.
nonisolated struct ParentSplitInfo: Equatable, Sendable {
    let siblingPaneID: UUID
    let axis: SplitAxis
    let ratio: CGFloat
    let isFirstChild: Bool
}

nonisolated indirect enum PersistedSplitNode: Codable, Equatable, Sendable {
    case leaf(paneID: UUID, lastWorkingDirectory: String?)
    case split(
        id: UUID,
        axis: SplitAxis,
        ratio: Double,
        first: PersistedSplitNode,
        second: PersistedSplitNode
    )

    var allPaneIDs: [UUID] {
        switch self {
        case .leaf(let paneID, _):
            [paneID]
        case .split(_, _, _, let first, let second):
            first.allPaneIDs + second.allPaneIDs
        }
    }
}

/// Leaf terminal session owning one Ghostty `TerminalViewState`, live working directory, and boot/scrollback flags.
@Observable
@MainActor
final class TerminalPane: Identifiable {
    static let maxCommandHistoryCount = 200

    let id: UUID
    var kind: TerminalTab.Kind
    var initialCommand: String?
    var lastWorkingDirectory: URL?
    var restoredScrollback: String?
    var hasError: Bool = false
    var isCommandRunning: Bool = false
    var wantsDockedInputBar: Bool

    @ObservationIgnored
    var commandHistory: [String] = [] {
        didSet {
            if commandHistory.count > Self.maxCommandHistoryCount {
                commandHistory = Array(commandHistory.suffix(Self.maxCommandHistoryCount))
            }
        }
    }

    @ObservationIgnored
    var cachedScrollback: String? = nil

    @ObservationIgnored
    let terminalState = TerminalViewState()

    /// Strongly retained Ghostty platform view owned by this pane so cross-tab and cross-window
    /// transfers reparent the exact live `NSView` + PTY without triggering `AppTerminalView.deinit`
    /// (`TerminalSurfaceCoordinator.tearDownSurface`).
    @ObservationIgnored
    var retainedPlatformView: TerminalView?

    /// Mount token of the currently active `TerminalLeafView` owning pane callbacks so outgoing
    /// `onDisappear` during a cross-tab or cross-window move never clobbers the destination mount.
    @ObservationIgnored
    var activeMountToken: UUID?

    /// Identity of the `ActiveTerminalInputBridge` currently bound to this pane.
    @ObservationIgnored
    var activeInputBridgeID: ObjectIdentifier?

    /// Last display-visibility value pushed to `retainedPlatformView` to avoid redundant C calls.
    @ObservationIgnored
    var lastDeclaredSurfaceVisible: Bool?

    @ObservationIgnored
    var pendingProgrammaticFocus: Bool = false

    @ObservationIgnored
    var inputDraft: String = ""

    var platformView: TerminalView? {
        retainedPlatformView ?? terminalState.attachedPlatformView
    }

    /// Resolves the pane's live working directory URL from Ghostty OSC 7 (falling back to
    /// `lastWorkingDirectory`) without leaking `GhosttyTerminal` imports outside `Core/TerminalPane.swift`.
    var liveWorkingDirectoryURL: URL? {
        if let livePath = terminalState.workingDirectory?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !livePath.isEmpty
        {
            if livePath.lowercased().hasPrefix("file://"),
                let parsed = URL(string: livePath),
                parsed.isFileURL
            {
                return parsed.standardizedFileURL
            }
            return URL(fileURLWithPath: livePath, isDirectory: true).standardizedFileURL
        }
        return lastWorkingDirectory?.standardizedFileURL
    }

    @ObservationIgnored
    var hasConfiguredSurface: Bool = false

    @ObservationIgnored
    var hasCompletedInitialBoot: Bool = false

    @ObservationIgnored
    var hasUserCommandActivity: Bool = false

    /// Bumped whenever the pane's visible output may have changed; compared against
    /// `lastCapturedScrollbackGeneration` so clean panes are never re-captured at quit time.
    @ObservationIgnored
    private(set) var scrollbackGeneration: Int

    @ObservationIgnored
    private(set) var lastCapturedScrollbackGeneration: Int = 0

    @ObservationIgnored
    var captureScrollbackForPersistence: (() -> ScrollbackCaptureResult)?

    @ObservationIgnored
    var captureScrollbackFilesForUndo: (() -> ScrollbackFileCaptureResult)?

    @ObservationIgnored
    var needsConfirmClose: (() -> Bool)?

    var hasActiveProcess: Bool {
        isCommandRunning || (needsConfirmClose?() ?? false)
    }

    var hasPendingScrollbackCapture: Bool {
        scrollbackGeneration != lastCapturedScrollbackGeneration
    }

    var needsScrollbackPersistence: Bool {
        hasPendingScrollbackCapture
    }

    func markScrollbackDirty() {
        scrollbackGeneration &+= 1
    }

    func markScrollbackPersisted(generation: Int) {
        if scrollbackGeneration == generation {
            lastCapturedScrollbackGeneration = generation
        }
    }

    /// Requests keyboard focus on the pane's live Ghostty surface view, replaying once attached to
    /// a window if invoked mid-transfer.
    func requestTerminalFocus() {
        if let view = retainedPlatformView {
            pendingProgrammaticFocus = true
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, self.pendingProgrammaticFocus, let view else { return }
                if view.acquireProgrammaticFocus() {
                    self.pendingProgrammaticFocus = false
                }
            }
        } else {
            terminalState.requestFocus()
        }
    }

    func replayPendingTerminalFocusIfNeeded() {
        guard pendingProgrammaticFocus, let view = retainedPlatformView else { return }
        if view.acquireProgrammaticFocus() {
            pendingProgrammaticFocus = false
        }
    }

    /// Releases the retained Ghostty surface view when the pane is genuinely closed (never called
    /// during pane drag-and-drop transfers).
    func releasePlatformView() {
        pendingProgrammaticFocus = false
        lastDeclaredSurfaceVisible = nil
        activeMountToken = nil
        activeInputBridgeID = nil
        if let view = retainedPlatformView {
            view.removeFromSuperview()
            retainedPlatformView = nil
        }
    }

    init(
        id: UUID = UUID(),
        kind: TerminalTab.Kind = .shell,
        initialCommand: String? = nil,
        lastWorkingDirectory: URL? = nil,
        restoredScrollback: String? = nil,
        commandHistory: [String] = [],
        wantsDockedInputBar: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.initialCommand = initialCommand
        self.lastWorkingDirectory = lastWorkingDirectory
        self.restoredScrollback = restoredScrollback
        self.cachedScrollback = restoredScrollback
        self.commandHistory =
            commandHistory.count > Self.maxCommandHistoryCount
            ? Array(commandHistory.suffix(Self.maxCommandHistoryCount))
            : commandHistory
        self.wantsDockedInputBar = wantsDockedInputBar
        let hasInitialCommand =
            !(initialCommand?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        self.scrollbackGeneration = hasInitialCommand ? 1 : 0
    }
}

@MainActor
indirect enum TerminalSplitNode: Identifiable {
    static let minRatio: CGFloat = 0.15
    static let maxRatio: CGFloat = 0.85

    case leaf(TerminalPane)
    case split(
        id: UUID,
        axis: SplitAxis,
        ratio: CGFloat,
        first: TerminalSplitNode,
        second: TerminalSplitNode
    )

    static func clampedRatio(_ ratio: CGFloat) -> CGFloat {
        guard ratio.isFinite else { return 0.5 }
        return min(max(ratio, minRatio), maxRatio)
    }

    var id: UUID {
        switch self {
        case .leaf(let pane):
            pane.id
        case .split(let id, _, _, _, _):
            id
        }
    }

    var allPanes: [TerminalPane] {
        switch self {
        case .leaf(let pane):
            [pane]
        case .split(_, _, _, let first, let second):
            first.allPanes + second.allPanes
        }
    }

    func pane(id: UUID) -> TerminalPane? {
        switch self {
        case .leaf(let pane):
            pane.id == id ? pane : nil
        case .split(_, _, _, let first, let second):
            first.pane(id: id) ?? second.pane(id: id)
        }
    }

    func splitting(
        paneID: UUID,
        axis: SplitAxis,
        newPane: TerminalPane,
        ratio: CGFloat = 0.5,
        placeNewFirst: Bool = false
    ) -> TerminalSplitNode {
        switch self {
        case .leaf(let pane):
            guard pane.id == paneID else { return self }
            let clamped = Self.clampedRatio(ratio)
            return .split(
                id: UUID(),
                axis: axis,
                ratio: clamped,
                first: placeNewFirst ? .leaf(newPane) : .leaf(pane),
                second: placeNewFirst ? .leaf(pane) : .leaf(newPane)
            )
        case .split(let id, let splitAxis, let splitRatio, let first, let second):
            return .split(
                id: id,
                axis: splitAxis,
                ratio: splitRatio,
                first: first.splitting(
                    paneID: paneID,
                    axis: axis,
                    newPane: newPane,
                    ratio: ratio,
                    placeNewFirst: placeNewFirst
                ),
                second: second.splitting(
                    paneID: paneID,
                    axis: axis,
                    newPane: newPane,
                    ratio: ratio,
                    placeNewFirst: placeNewFirst
                )
            )
        }
    }

    func parentSplitInfo(for paneID: UUID) -> ParentSplitInfo? {
        switch self {
        case .leaf:
            return nil
        case .split(_, let axis, let ratio, let first, let second):
            if case .leaf(let pane) = first, pane.id == paneID,
                let sibling = second.allPanes.first
            {
                return ParentSplitInfo(
                    siblingPaneID: sibling.id,
                    axis: axis,
                    ratio: Self.clampedRatio(ratio),
                    isFirstChild: true
                )
            }
            if case .leaf(let pane) = second, pane.id == paneID,
                let sibling = first.allPanes.last
            {
                return ParentSplitInfo(
                    siblingPaneID: sibling.id,
                    axis: axis,
                    ratio: Self.clampedRatio(ratio),
                    isFirstChild: false
                )
            }
            return first.parentSplitInfo(for: paneID) ?? second.parentSplitInfo(for: paneID)
        }
    }

    func removing(paneID: UUID) -> TerminalSplitNode? {
        switch self {
        case .leaf(let pane):
            return pane.id == paneID ? nil : self
        case .split(let id, let axis, let ratio, let first, let second):
            let updatedFirst = first.removing(paneID: paneID)
            let updatedSecond = second.removing(paneID: paneID)
            switch (updatedFirst, updatedSecond) {
            case (nil, nil):
                return nil
            case (nil, let surviving?):
                return surviving
            case (let surviving?, nil):
                return surviving
            case (let f?, let s?):
                return .split(id: id, axis: axis, ratio: ratio, first: f, second: s)
            }
        }
    }

    func updatingRatio(splitID: UUID, ratio: CGFloat) -> TerminalSplitNode {
        switch self {
        case .leaf:
            return self
        case .split(let id, let axis, let currentRatio, let first, let second):
            if id == splitID {
                return .split(
                    id: id,
                    axis: axis,
                    ratio: Self.clampedRatio(ratio),
                    first: first,
                    second: second
                )
            }
            return .split(
                id: id,
                axis: axis,
                ratio: currentRatio,
                first: first.updatingRatio(splitID: splitID, ratio: ratio),
                second: second.updatingRatio(splitID: splitID, ratio: ratio)
            )
        }
    }

    func equalizingRatios() -> TerminalSplitNode {
        switch self {
        case .leaf:
            return self
        case .split(let id, let axis, _, let first, let second):
            return .split(
                id: id,
                axis: axis,
                ratio: 0.5,
                first: first.equalizingRatios(),
                second: second.equalizingRatios()
            )
        }
    }

    /// Swaps two `TerminalPane` leaves in place while preserving all split IDs, axes, and ratios.
    func swapping(paneID firstID: UUID, with secondID: UUID) -> TerminalSplitNode {
        guard firstID != secondID,
            let firstPane = pane(id: firstID),
            let secondPane = pane(id: secondID)
        else {
            return self
        }
        return replacingLeaves(
            firstID: firstID,
            firstReplacement: secondPane,
            secondID: secondID,
            secondReplacement: firstPane
        )
    }

    /// Replaces a single leaf matching `paneID` with `replacement` while preserving split structure.
    func replacing(paneID: UUID, with replacement: TerminalPane) -> TerminalSplitNode {
        switch self {
        case .leaf(let pane):
            return pane.id == paneID ? .leaf(replacement) : self
        case .split(let id, let axis, let ratio, let first, let second):
            return .split(
                id: id,
                axis: axis,
                ratio: ratio,
                first: first.replacing(paneID: paneID, with: replacement),
                second: second.replacing(paneID: paneID, with: replacement)
            )
        }
    }

    /// Moves `sourceID` onto `targetPaneID` in the chosen `zone` within this split tree.
    func moving(paneID sourceID: UUID, onto targetPaneID: UUID, zone: PaneDropZone)
        -> TerminalSplitNode
    {
        guard sourceID != targetPaneID,
            let sourcePane = pane(id: sourceID),
            pane(id: targetPaneID) != nil
        else {
            return self
        }
        if zone == .center {
            return swapping(paneID: sourceID, with: targetPaneID)
        }
        guard let withoutSource = removing(paneID: sourceID) else {
            return self
        }
        return withoutSource.inserting(pane: sourcePane, onto: targetPaneID, zone: zone)
    }

    /// Inserts an external `pane` next to `targetPaneID` for cross-tab / cross-window drops.
    func inserting(pane: TerminalPane, onto targetPaneID: UUID, zone: PaneDropZone)
        -> TerminalSplitNode
    {
        guard self.pane(id: targetPaneID) != nil else { return self }
        switch zone {
        case .left:
            return splitting(
                paneID: targetPaneID,
                axis: .horizontal,
                newPane: pane,
                ratio: 0.5,
                placeNewFirst: true
            )
        case .right, .center:
            return splitting(
                paneID: targetPaneID,
                axis: .horizontal,
                newPane: pane,
                ratio: 0.5,
                placeNewFirst: false
            )
        case .top:
            return splitting(
                paneID: targetPaneID,
                axis: .vertical,
                newPane: pane,
                ratio: 0.5,
                placeNewFirst: true
            )
        case .bottom:
            return splitting(
                paneID: targetPaneID,
                axis: .vertical,
                newPane: pane,
                ratio: 0.5,
                placeNewFirst: false
            )
        }
    }

    private func replacingLeaves(
        firstID: UUID,
        firstReplacement: TerminalPane,
        secondID: UUID,
        secondReplacement: TerminalPane
    ) -> TerminalSplitNode {
        switch self {
        case .leaf(let pane):
            if pane.id == firstID {
                return .leaf(firstReplacement)
            }
            if pane.id == secondID {
                return .leaf(secondReplacement)
            }
            return self
        case .split(let id, let axis, let ratio, let first, let second):
            return .split(
                id: id,
                axis: axis,
                ratio: ratio,
                first: first.replacingLeaves(
                    firstID: firstID,
                    firstReplacement: firstReplacement,
                    secondID: secondID,
                    secondReplacement: secondReplacement
                ),
                second: second.replacingLeaves(
                    firstID: firstID,
                    firstReplacement: firstReplacement,
                    secondID: secondID,
                    secondReplacement: secondReplacement
                )
            )
        }
    }

    func adjacentPaneID(from paneID: UUID, offset: Int) -> UUID? {
        let panes = allPanes
        guard !panes.isEmpty,
            let index = panes.firstIndex(where: { $0.id == paneID })
        else {
            return nil
        }
        let nextIndex = ((index + offset) % panes.count + panes.count) % panes.count
        return panes[nextIndex].id
    }

    func neighborPaneID(from paneID: UUID, direction: SplitDirection) -> UUID? {
        var layoutRects: [(id: UUID, rect: CGRect)] = []
        collectLayoutRects(in: CGRect(x: 0, y: 0, width: 1, height: 1), into: &layoutRects)

        guard let sourceRect = layoutRects.first(where: { $0.id == paneID })?.rect else {
            return nil
        }

        let epsilon: CGFloat = 1e-6
        var best: (id: UUID, primaryDistance: CGFloat, perpendicularDistance: CGFloat)?

        for candidate in layoutRects where candidate.id != paneID {
            let rect = candidate.rect
            let primaryDistance: CGFloat
            let perpendicularDistance: CGFloat

            switch direction {
            case .left:
                guard rect.maxX <= sourceRect.minX + epsilon else { continue }
                let overlap = min(sourceRect.maxY, rect.maxY) - max(sourceRect.minY, rect.minY)
                guard overlap > epsilon else { continue }
                primaryDistance = max(0, sourceRect.minX - rect.maxX)
                perpendicularDistance = abs(rect.midY - sourceRect.midY)
            case .right:
                guard rect.minX >= sourceRect.maxX - epsilon else { continue }
                let overlap = min(sourceRect.maxY, rect.maxY) - max(sourceRect.minY, rect.minY)
                guard overlap > epsilon else { continue }
                primaryDistance = max(0, rect.minX - sourceRect.maxX)
                perpendicularDistance = abs(rect.midY - sourceRect.midY)
            case .up:
                guard rect.maxY <= sourceRect.minY + epsilon else { continue }
                let overlap = min(sourceRect.maxX, rect.maxX) - max(sourceRect.minX, rect.minX)
                guard overlap > epsilon else { continue }
                primaryDistance = max(0, sourceRect.minY - rect.maxY)
                perpendicularDistance = abs(rect.midX - sourceRect.midX)
            case .down:
                guard rect.minY >= sourceRect.maxY - epsilon else { continue }
                let overlap = min(sourceRect.maxX, rect.maxX) - max(sourceRect.minX, rect.minX)
                guard overlap > epsilon else { continue }
                primaryDistance = max(0, rect.minY - sourceRect.maxY)
                perpendicularDistance = abs(rect.midX - sourceRect.midX)
            }

            if let currentBest = best {
                if primaryDistance < currentBest.primaryDistance - epsilon
                    || (abs(primaryDistance - currentBest.primaryDistance) <= epsilon
                        && perpendicularDistance < currentBest.perpendicularDistance - epsilon)
                {
                    best = (candidate.id, primaryDistance, perpendicularDistance)
                }
            } else {
                best = (candidate.id, primaryDistance, perpendicularDistance)
            }
        }

        return best?.id
    }

    func toPersisted() -> PersistedSplitNode {
        switch self {
        case .leaf(let pane):
            .leaf(paneID: pane.id, lastWorkingDirectory: pane.lastWorkingDirectory?.path)
        case .split(let id, let axis, let ratio, let first, let second):
            .split(
                id: id,
                axis: axis,
                ratio: Double(Self.clampedRatio(ratio)),
                first: first.toPersisted(),
                second: second.toPersisted()
            )
        }
    }

    static func fromPersisted(
        _ persisted: PersistedSplitNode,
        kind: TerminalTab.Kind,
        paneScrollbacks: [UUID: String]
    ) -> TerminalSplitNode {
        switch persisted {
        case .leaf(let paneID, let lastWorkingDirectory):
            let cwdURL = lastWorkingDirectory.map {
                URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL
            }
            return .leaf(
                TerminalPane(
                    id: paneID,
                    kind: kind,
                    initialCommand: nil,
                    lastWorkingDirectory: cwdURL,
                    restoredScrollback: paneScrollbacks[paneID]
                )
            )
        case .split(let id, let axis, let ratio, let first, let second):
            return .split(
                id: id,
                axis: axis,
                ratio: clampedRatio(CGFloat(ratio)),
                first: fromPersisted(first, kind: kind, paneScrollbacks: paneScrollbacks),
                second: fromPersisted(second, kind: kind, paneScrollbacks: paneScrollbacks)
            )
        }
    }

    private func collectLayoutRects(
        in rect: CGRect,
        into results: inout [(id: UUID, rect: CGRect)]
    ) {
        switch self {
        case .leaf(let pane):
            results.append((pane.id, rect))
        case .split(_, let axis, let ratio, let first, let second):
            let clamped = Self.clampedRatio(ratio)
            switch axis {
            case .horizontal:
                let firstWidth = rect.width * clamped
                let firstRect = CGRect(
                    x: rect.minX,
                    y: rect.minY,
                    width: firstWidth,
                    height: rect.height
                )
                let secondRect = CGRect(
                    x: rect.minX + firstWidth,
                    y: rect.minY,
                    width: rect.width - firstWidth,
                    height: rect.height
                )
                first.collectLayoutRects(in: firstRect, into: &results)
                second.collectLayoutRects(in: secondRect, into: &results)
            case .vertical:
                let firstHeight = rect.height * clamped
                let firstRect = CGRect(
                    x: rect.minX,
                    y: rect.minY,
                    width: rect.width,
                    height: firstHeight
                )
                let secondRect = CGRect(
                    x: rect.minX,
                    y: rect.minY + firstHeight,
                    width: rect.width,
                    height: rect.height - firstHeight
                )
                first.collectLayoutRects(in: firstRect, into: &results)
                second.collectLayoutRects(in: secondRect, into: &results)
            }
        }
    }
}
