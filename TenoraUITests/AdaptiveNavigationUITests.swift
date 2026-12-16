import UIKit
import XCTest

final class AdaptiveNavigationUITests: XCTestCase {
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
}
