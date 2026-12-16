import UIKit
import XCTest

final class AdaptiveNavigationUITests: XCTestCase {
    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    func testIPadUsesSidebarAndKeepsEveryPrimarySectionAvailable() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("The adaptive sidebar is exercised by the iPad simulator run.")
        }

        XCUIDevice.shared.orientation = .landscapeLeft

        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()

        XCTAssertTrue(app.descendants(matching: .any)["tenora.sidebar"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.tabBars.firstMatch.exists)

        for (title, identifier) in [
            ("Inbox", "tenora.section.inbox"),
            ("Saved", "tenora.section.saved"),
            ("Calendar", "tenora.section.calendar"),
            ("Habits", "tenora.section.habits"),
            ("Today", "tenora.section.today")
        ] {
            let destination = app.staticTexts[identifier]
            XCTAssertTrue(destination.waitForExistence(timeout: 3), "Missing \(title) in the iPad sidebar")
            destination.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5), "Didn't open \(title)")
        }
    }

    func testIPadSidebarRemainsUsableWithDarkModeAndAccessibilityText() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("The adaptive sidebar is exercised by the iPad simulator run.")
        }

        XCUIDevice.shared.orientation = .landscapeLeft

        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing",
            "-saved-dark-mode",
            "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityXXXL"
        ]
        app.launch()

        XCTAssertTrue(app.descendants(matching: .any)["tenora.sidebar"].waitForExistence(timeout: 8))
        for identifier in [
            "tenora.section.today",
            "tenora.section.inbox",
            "tenora.section.saved",
            "tenora.section.calendar",
            "tenora.section.habits"
        ] {
            let destination = app.staticTexts[identifier]
            XCTAssertTrue(destination.exists, "Missing \(identifier) at accessibility text size")
            XCTAssertTrue(destination.isHittable, "\(identifier) isn't reachable at accessibility text size")
        }

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "iPad sidebar in dark mode with accessibility text"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testIPadPortraitKeepsSidebarAndSettingsReachable() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("The portrait tablet layout is exercised by the iPad simulator run.")
        }

        XCUIDevice.shared.orientation = .portrait

        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()

        XCTAssertTrue(app.descendants(matching: .any)["tenora.sidebar"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5))

        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Account"].exists)
        XCTAssertTrue(app.staticTexts["Weekly schedule"].exists)
    }

    func testIPadCompactWindowUsesPhoneNavigationWithoutLosingSections() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("The compact tablet layout is exercised by the iPad simulator run.")
        }

        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-ui-testing-compact-navigation"]
        app.launch()

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 8))
        XCTAssertFalse(app.descendants(matching: .any)["tenora.sidebar"].exists)
        for title in ["Today", "Inbox", "Saved", "Calendar", "Habits"] {
            XCTAssertTrue(tabBar.buttons[title].exists, "Missing \(title) from the compact iPad tab bar")
        }
    }

    func testIPadCommandNOpensTaskCapture() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("External keyboard shortcuts are exercised by the iPad simulator run.")
        }

        XCUIDevice.shared.orientation = .landscapeLeft

        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()

        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 8))
        app.typeKey("n", modifierFlags: .command)
        let titleField = app.textFields["capture-title"]
        if !titleField.waitForExistence(timeout: 2) {
            // CoreSimulator can occasionally drop the first synthesized hardware-key
            // event immediately after an orientation change.
            app.typeKey("n", modifierFlags: .command)
        }
        XCTAssertTrue(titleField.waitForExistence(timeout: 5))
    }
}
