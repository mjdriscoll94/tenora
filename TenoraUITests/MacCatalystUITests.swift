import XCTest

final class MacCatalystUITests: XCTestCase {
    func testMacSidebarNavigationAndDesktopCommands() throws {
#if targetEnvironment(macCatalyst)
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()

        XCTAssertTrue(app.descendants(matching: .any)["tenora.sidebar"].waitForExistence(timeout: 10))
        for title in ["Today", "Inbox", "Saved", "Calendar", "Habits"] {
            XCTAssertTrue(app.staticTexts[title].exists, "Missing \(title) from the Mac sidebar")
        }

        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(app.navigationBars["Inbox"].waitForExistence(timeout: 5))

        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(app.textFields["capture-title"].waitForExistence(timeout: 5))
#else
        throw XCTSkip("This test exercises the Mac Catalyst build.")
#endif
    }

    func testMacSettingsCommandOpensSettings() throws {
#if targetEnvironment(macCatalyst)
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()

        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 10))
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Done"].exists)
#else
        throw XCTSkip("This test exercises the Mac Catalyst build.")
#endif
    }
}
