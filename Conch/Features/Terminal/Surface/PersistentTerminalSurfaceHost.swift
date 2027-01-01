import AppKit
import GhosttyTerminal
import SwiftUI

/// Hosts and reparents a `TerminalPane`'s single strongly retained `TerminalView` (`ConchTerminalView`)
/// across SwiftUI tabs and `NSWindow`s without tearing down its Ghostty surface or live PTY.
///
/// Each SwiftUI mount site receives its own lightweight `SurfaceContainerNSView` so SwiftUI
/// teardown on an outgoing tab/window never removes the `TerminalView` if the destination mount
/// has already adopted it into a new superview/window.
@MainActor
struct PersistentTerminalSurfaceHost: View {
    let pane: TerminalPane
    @ObservedObject var state: TerminalViewState
    var onPlatformViewAttached: ((TerminalView) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        PersistentTerminalSurfaceRepresentable(
            pane: pane,
            state: state,
            controller: state.controller,
            configuration: state.configuration,
            isSurfaceVisible: state.isSurfaceVisible,
            onPlatformViewAttached: onPlatformViewAttached
        )
        .background(.clear)
        .onAppear {
            state.adopt(colorScheme: colorScheme)
        }
        .onChange(of: colorScheme) { _, newScheme in
            state.adopt(colorScheme: newScheme)
        }
    }
}

@MainActor
private struct PersistentTerminalSurfaceRepresentable: NSViewRepresentable {
    let pane: TerminalPane
    let state: TerminalViewState
    let controller: TerminalController
    let configuration: TerminalSurfaceOptions
    let isSurfaceVisible: Bool
    let onPlatformViewAttached: ((TerminalView) -> Void)?

    func makeNSView(context: Context) -> SurfaceContainerNSView {
        let container = SurfaceContainerNSView(frame: .zero)
        attachAndConfigure(in: container)
        return container
    }

    func updateNSView(_ container: SurfaceContainerNSView, context: Context) {
        attachAndConfigure(in: container)
    }

    static func dismantleNSView(_ container: SurfaceContainerNSView, coordinator: ()) {
        container.detachHostedViewIfOwned()
    }

    private func attachAndConfigure(in container: SurfaceContainerNSView) {
        let terminalView: TerminalView
        if let existing = pane.retainedPlatformView {
            terminalView = existing
        } else {
            let created = state.makePlatformView?() ?? TerminalView(frame: .zero)
            pane.retainedPlatformView = created
            terminalView = created
        }

        if terminalView.delegate !== state {
            terminalView.delegate = state
        }
        if terminalView.controller !== controller {
            terminalView.controller = controller
        }
        terminalView.configuration = configuration

        if pane.lastDeclaredSurfaceVisible != isSurfaceVisible {
            pane.lastDeclaredSurfaceVisible = isSurfaceVisible
            terminalView.setSurfaceVisible(isSurfaceVisible)
        }

        let didReparent = terminalView.superview !== container
        container.adopt(terminalView)

        if let conchView = terminalView as? ConchTerminalView {
            let targetPane = pane
            let attachedCallback = onPlatformViewAttached
            conchView.onDidMoveToWindow = { [weak targetPane, weak conchView] in
                guard let targetPane, let conchView else { return }
                targetPane.replayPendingTerminalFocusIfNeeded()
                if conchView.window != nil {
                    attachedCallback?(conchView)
                    if targetPane.terminalState.isSurfaceVisible {
                        conchView.syncSurfaceGeometry()
                    }
                }
            }
        }

        if didReparent {
            onPlatformViewAttached?(terminalView)
            if terminalView.window != nil, isSurfaceVisible,
                let conchView = terminalView as? ConchTerminalView
            {
                conchView.syncSurfaceGeometry()
            }
        }
    }

    @MainActor
    final class SurfaceContainerNSView: NSView {
        weak var hostedView: TerminalView?

        override var isOpaque: Bool { false }

        func adopt(_ view: TerminalView) {
            hostedView = view
            if view.superview !== self {
                view.translatesAutoresizingMaskIntoConstraints = true
                view.autoresizingMask = [.width, .height]
                view.frame = bounds
                addSubview(view)
            } else if view.frame != bounds {
                view.frame = bounds
            }
        }

        override func layout() {
            super.layout()
            if let hostedView, hostedView.superview === self, hostedView.frame != bounds {
                hostedView.frame = bounds
            }
        }

        func detachHostedViewIfOwned() {
            if let hostedView, hostedView.superview === self {
                hostedView.removeFromSuperview()
            }
            hostedView = nil
        }
    }
}
