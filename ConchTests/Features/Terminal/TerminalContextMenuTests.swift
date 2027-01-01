import AppKit
import Foundation
import Testing

@testable import Conch

@MainActor
struct TerminalContextMenuTests {
    @Test func itemsFollowExactMinimalOrderAndEnabledStates() {
        let items = TerminalContextMenuBuilder.items(
            for: TerminalContextMenuState(
                hasSelection: false,
                hasPasteboardText: false,
                isSplit: false
            )
        )

        #expect(
            items == [
                .action(title: "Copy", action: .copy, isEnabled: false),
                .action(title: "Paste", action: .paste, isEnabled: false),
                .separator,
                .action(
                    title: "Clear Screen & Scrollback",
                    action: .clearScreenAndScrollback,
                    isEnabled: true
                ),
                .action(title: "Find…", action: .find, isEnabled: true),
                .separator,
                .action(title: "Split Right", action: .splitRight, isEnabled: true),
                .action(title: "Split Down", action: .splitDown, isEnabled: true),
                .action(title: "Close Tab", action: .close, isEnabled: true),
            ]
        )
    }

    @Test func copyAndPasteEnablementTrackSelectionAndPasteboard() {
        let withSelectionOnly = TerminalContextMenuBuilder.items(
            for: TerminalContextMenuState(
                hasSelection: true,
                hasPasteboardText: false,
                isSplit: false
            )
        )
        #expect(withSelectionOnly[0] == .action(title: "Copy", action: .copy, isEnabled: true))
        #expect(withSelectionOnly[1] == .action(title: "Paste", action: .paste, isEnabled: false))

        let withPasteboardOnly = TerminalContextMenuBuilder.items(
            for: TerminalContextMenuState(
                hasSelection: false,
                hasPasteboardText: true,
                isSplit: false
            )
        )
        #expect(withPasteboardOnly[0] == .action(title: "Copy", action: .copy, isEnabled: false))
        #expect(withPasteboardOnly[1] == .action(title: "Paste", action: .paste, isEnabled: true))
    }

    @Test func closeItemLabelSwitchesBetweenCloseSplitAndCloseTab() {
        let splitItems = TerminalContextMenuBuilder.items(
            for: TerminalContextMenuState(
                hasSelection: true,
                hasPasteboardText: true,
                isSplit: true
            )
        )
        #expect(
            splitItems[splitItems.count - 2]
                == .action(title: "Move Pane to New Tab", action: .movePaneToNewTab, isEnabled: true)
        )
        #expect(splitItems.last == .action(title: "Close Split", action: .close, isEnabled: true))

        let quickTerminalSplitItems = TerminalContextMenuBuilder.items(
            for: TerminalContextMenuState(
                hasSelection: true,
                hasPasteboardText: true,
                isSplit: true,
                canMovePaneToNewTab: false
            )
        )
        #expect(
            !quickTerminalSplitItems.contains(
                .action(title: "Move Pane to New Tab", action: .movePaneToNewTab, isEnabled: true)
            )
        )
        #expect(
            quickTerminalSplitItems.last
                == .action(title: "Close Split", action: .close, isEnabled: true)
        )

        let singlePaneItems = TerminalContextMenuBuilder.items(
            for: TerminalContextMenuState(
                hasSelection: true,
                hasPasteboardText: true,
                isSplit: false
            )
        )
        #expect(
            !singlePaneItems.contains(
                .action(title: "Move Pane to New Tab", action: .movePaneToNewTab, isEnabled: true)
            )
        )
        #expect(singlePaneItems.last == .action(title: "Close Tab", action: .close, isEnabled: true))
    }

    @Test func mouseCaptureRespectsShiftBypass() {
        #expect(
            TerminalContextMenuBuilder.shouldPresentContextMenu(
                isMouseCaptured: false,
                isShiftHeld: false
            )
        )
        #expect(
            !TerminalContextMenuBuilder.shouldPresentContextMenu(
                isMouseCaptured: true,
                isShiftHeld: false
            )
        )
        #expect(
            TerminalContextMenuBuilder.shouldPresentContextMenu(
                isMouseCaptured: true,
                isShiftHeld: true
            )
        )
    }

    @Test func conchTerminalViewMenuFocusesPaneRespectsMouseCaptureAndDispatchesActions() throws {
        let view = ConchTerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        var mouseCaptured = false
        var focusCount = 0
        var receivedActions: [TerminalContextMenuAction] = []

        view.isMouseCapturedProvider = { mouseCaptured }
        view.onMouseDownFocus = { focusCount += 1 }
        view.contextMenuStateProvider = {
            TerminalContextMenuState(
                hasSelection: false,
                hasPasteboardText: true,
                isSplit: true
            )
        }
        view.onContextMenuAction = { action in
            receivedActions.append(action)
        }

        let rightClick = try #require(
            NSEvent.mouseEvent(
                with: .rightMouseDown,
                location: NSPoint(x: 20, y: 20),
                modifierFlags: [],
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            )
        )

        let menu = try #require(view.menu(for: rightClick))
        #expect(focusCount == 1)
        #expect(!menu.autoenablesItems)
        #expect(menu.items.count == 10)
        #expect(menu.items[0].title == "Copy")
        #expect(!menu.items[0].isEnabled)
        #expect(menu.items[1].title == "Paste")
        #expect(menu.items[1].isEnabled)
        #expect(menu.items[2].isSeparatorItem)
        #expect(menu.items[3].title == "Clear Screen & Scrollback")
        #expect(menu.items[4].title == "Find…")
        #expect(menu.items[5].isSeparatorItem)
        #expect(menu.items[6].title == "Split Right")
        #expect(menu.items[7].title == "Split Down")
        #expect(menu.items[8].title == "Move Pane to New Tab")
        #expect(menu.items[9].title == "Close Split")

        // Triggering a menu item dispatches its mapped action.
        menu.performActionForItem(at: 6)
        menu.performActionForItem(at: 8)
        menu.performActionForItem(at: 9)
        #expect(receivedActions == [.splitRight, .movePaneToNewTab, .close])

        // When TUI mouse capture is active without Shift, menu(for:) returns nil and does not focus.
        mouseCaptured = true
        #expect(view.menu(for: rightClick) == nil)
        #expect(focusCount == 1)

        // Holding Shift bypasses TUI mouse capture and presents the menu.
        let shiftRightClick = try #require(
            NSEvent.mouseEvent(
                with: .rightMouseDown,
                location: NSPoint(x: 20, y: 20),
                modifierFlags: [.shift],
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            )
        )
        #expect(view.menu(for: shiftRightClick) != nil)
        #expect(focusCount == 2)
    }
}
