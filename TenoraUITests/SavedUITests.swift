import XCTest

final class SavedUITests: XCTestCase {
    @MainActor
    func testSavedCaptureAndDraftPersistAcrossRelaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launchEnvironment["SAVED_TEST_NAMESPACE"] = UUID().uuidString
        app.launch()
        app.tabBars.buttons["Saved"].tap()
        app.buttons["saved.capture"].tap()
        let field = app.descendants(matching: .any)["saved.draft"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap(); field.typeText("The bookshop with the blue door #places")
        app.buttons["saved.save"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5)); app.buttons["Done"].tap()
        app.buttons["saved.capture"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); field.typeText("An unfinished idea")
        app.buttons["Close"].tap()
        app.terminate(); app.launch()
        app.tabBars.buttons["Saved"].tap()
        XCTAssertTrue(app.staticTexts["The bookshop with the blue door #places"].firstMatch.waitForExistence(timeout: 5))
        let search = app.searchFields.firstMatch
        search.tap(); search.typeText("bookshop")
        XCTAssertTrue(app.staticTexts["The bookshop with the blue door #places"].firstMatch.exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot()); screenshot.name = "Saved collection and search"; screenshot.lifetime = .keepAlways; add(screenshot)
        search.buttons["Clear text"].tap()
        if app.buttons["Cancel"].firstMatch.exists { app.buttons["Cancel"].firstMatch.tap() }
        else if app.buttons["Close"].firstMatch.exists { app.buttons["Close"].firstMatch.tap() }
        app.buttons["saved.capture"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5)); XCTAssertEqual(field.value as? String, "An unfinished idea")
    }

    @MainActor
    func testSavedDarkAppearanceRetainsNativeTheme() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-saved-dark-mode"]
        app.launch()
        app.tabBars.buttons["Saved"].tap()
        app.buttons["saved.capture"].tap()
        let field = app.descendants(matching: .any)["saved.draft"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); field.typeText("Keep a little space for a new idea #ideas")
        app.buttons["saved.save"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5)); app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Keep a little space for a new idea #ideas"].firstMatch.waitForExistence(timeout: 5))
        let screenshot = XCTAttachment(screenshot: app.screenshot()); screenshot.name = "Saved dark appearance"; screenshot.lifetime = .keepAlways; add(screenshot)
    }

    @MainActor
    func testSavedAtAccessibilityTextSizeKeepsCaptureAndContentAvailable() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        app.tabBars.buttons["Saved"].tap()
        app.buttons["saved.capture"].tap()
        let field = app.descendants(matching: .any)["saved.draft"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); field.typeText("An idea worth keeping")
        app.buttons["saved.save"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5)); app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["An idea worth keeping"].firstMatch.waitForExistence(timeout: 5))
        let screenshot = XCTAttachment(screenshot: app.screenshot()); screenshot.name = "Saved with accessibility text"; screenshot.lifetime = .keepAlways; add(screenshot)
    }

    @MainActor
    func testCaptureSearchAndMakeTaskKeepsOriginal() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()
        app.tabBars.buttons["Saved"].tap()
        XCTAssertTrue(app.staticTexts["Set it down here"].waitForExistence(timeout: 5))
        app.buttons["saved.capture"].tap()
        let field = app.descendants(matching: .any)["saved.draft"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap(); field.typeText("Garden plans for spring #home")
        app.buttons["saved.save"].tap()
        XCTAssertTrue(app.staticTexts["Tenora is holding onto it."].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        let capture = app.staticTexts["Garden plans for spring #home"].firstMatch
        XCTAssertTrue(capture.waitForExistence(timeout: 5))
        capture.tap()
        app.buttons["Make a task"].tap()
        XCTAssertTrue(app.textFields["Task"].waitForExistence(timeout: 5))
        app.buttons["Create"].tap()
        XCTAssertTrue(app.staticTexts["Linked tasks"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Garden plans for spring #home"].firstMatch.exists)
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = "Saved original with linked task"; attachment.lifetime = .keepAlways; add(attachment)
    }

    @MainActor
    func testClosingComposerKeepsDraftAndDoesNotChangeInbox() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()
        app.buttons["Capture a thought"].firstMatch.tap()
        let draft = app.descendants(matching: .any)["saved.draft"].firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        draft.tap(); draft.typeText("A thought I have not finished")
        app.buttons["Close"].tap()
        app.tabBars.buttons["Inbox"].tap()
        XCTAssertTrue(app.staticTexts["Nothing waiting"].waitForExistence(timeout: 5))
        app.buttons["Capture a thought"].firstMatch.tap()
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        XCTAssertEqual(draft.value as? String, "A thought I have not finished")
    }
}
