import CoreGraphics
import Foundation
import GhosttyTerminal
import Observation

nonisolated enum ScrollbackCaptureResult: Equatable, Sendable {
    case captured(String?)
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
    let id: UUID
    var kind: TerminalTab.Kind
    var initialCommand: String?
    var lastWorkingDirectory: URL?
    var restoredScrollback: String?
    var hasError: Bool = false
    var isCommandRunning: Bool = false
    var wantsDockedInputBar: Bool

    @ObservationIgnored
    let terminalState = TerminalViewState()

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

    init(
        id: UUID = UUID(),
        kind: TerminalTab.Kind = .shell,
        initialCommand: String? = nil,
        lastWorkingDirectory: URL? = nil,
        restoredScrollback: String? = nil,
        wantsDockedInputBar: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.initialCommand = initialCommand
        self.lastWorkingDirectory = lastWorkingDirectory
        self.restoredScrollback = restoredScrollback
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
        ratio: CGFloat = 0.5
    ) -> TerminalSplitNode {
        switch self {
        case .leaf(let pane):
            guard pane.id == paneID else { return self }
            return .split(
                id: UUID(),
                axis: axis,
                ratio: Self.clampedRatio(ratio),
                first: .leaf(pane),
                second: .leaf(newPane)
            )
        case .split(let id, let splitAxis, let splitRatio, let first, let second):
            return .split(
                id: id,
                axis: splitAxis,
                ratio: splitRatio,
                first: first.splitting(paneID: paneID, axis: axis, newPane: newPane, ratio: ratio),
                second: second.splitting(paneID: paneID, axis: axis, newPane: newPane, ratio: ratio)
            )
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
