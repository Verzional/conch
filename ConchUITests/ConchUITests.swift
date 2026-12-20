import XCTest

final class ConchUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testAppLaunchesWithMainWindow() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        defer { app.terminate() }

        let mainWindow = app.windows.firstMatch
        XCTAssertTrue(
            mainWindow.waitForExistence(timeout: 10),
            "Conch should present a main window on launch (state=\(app.state.rawValue))"
        )
        XCTAssertEqual(app.state, .runningForeground)

        // Open the keyboard shortcut card (`⌘/`) and dismiss it via bare `Esc`.
        mainWindow.typeKey("/", modifierFlags: .command)
        let shortcutHeader = app.staticTexts["KEYBOARD SHORTCUTS"]
        XCTAssertTrue(
            shortcutHeader.waitForExistence(timeout: 5),
            "Command+/ should present the keyboard shortcut card"
        )
        mainWindow.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(
            shortcutHeader.waitForNonExistence(timeout: 5),
            "Escape should dismiss the keyboard shortcut card"
        )
    }
}
