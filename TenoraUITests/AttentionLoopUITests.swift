import XCTest

final class AttentionLoopUITests: XCTestCase {
    @MainActor
    func testHabitDateControlsAtLargestTextSizeInDarkMode() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-habit-tracker-test", "-saved-dark-mode", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let day = app.staticTexts["habit-selected-day-label"]
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        app.buttons["habit-next-day"].tap()
        XCTAssertEqual(day.label, "Tomorrow")
        app.buttons["habit-return-today"].tap()
        XCTAssertEqual(day.label, "Today")
        app.buttons["habit-previous-day"].tap()
        XCTAssertEqual(day.label, "Yesterday")
        app.buttons["habit-return-today"].tap()
        XCTAssertEqual(day.label, "Today")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Habit date controls with accessibility text in dark mode"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    func testFirstUseEmptyStateStartsDefaultCaptureAtLargeText() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing",
            "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityExtraExtraExtraLarge"
        ]
        app.launch()

        XCTAssertFalse(app.buttons["Create Tenora account"].exists)
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.waitForExistence(timeout: 1))

        let firstTask = app.buttons["first-task-cta"]
        XCTAssertTrue(firstTask.waitForExistence(timeout: 5))
        XCTAssertTrue(firstTask.isHittable)
        firstTask.tap()

        let title = app.textFields["What do you need to remember?"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        title.typeText("Plan the beta check-in")
        app.buttons["Add"].tap()

        app.tabBars.buttons["Today"].tap()
        XCTAssertFalse(app.buttons["first-task-cta"].exists)
        app.tabBars.buttons["Inbox"].tap()
        XCTAssertTrue(app.staticTexts["Plan the beta check-in"].waitForExistence(timeout: 5))

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Tenora first task at accessibility text size"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    func testHabitDatesMoveForwardAndReturnToToday() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-habit-tracker-test"]
        app.launch()
        let day = app.staticTexts["habit-selected-day-label"]
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        XCTAssertEqual(day.label, "Today")
        let previous = app.buttons["habit-previous-day"]
        let next = app.buttons["habit-next-day"]
        let today = app.buttons["habit-return-today"]
        previous.tap()
        XCTAssertEqual(day.label, "Yesterday")
        next.tap()
        XCTAssertEqual(day.label, "Today")
        next.tap()
        XCTAssertEqual(day.label, "Tomorrow")
        let futureCheckIn = app.buttons["habit-toggle-Read 20 Minutes"]
        XCTAssertTrue(futureCheckIn.exists)
        XCTAssertFalse(futureCheckIn.isEnabled)
        today.tap()
        XCTAssertEqual(day.label, "Today")
        previous.tap()
        previous.tap()
        today.tap()
        XCTAssertEqual(day.label, "Today")
        XCTAssertTrue(app.buttons["habit-toggle-Read 20 Minutes"].isEnabled)
        for _ in 0..<8 { next.tap() }
        today.tap()
        XCTAssertEqual(day.label, "Today")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Habit date controls and list"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    func testHabitSwipeDeleteRequiresConfirmationAndKeepsOtherHabits() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-habit-tracker-test"]
        app.launch()
        let habit = app.buttons["habit-detail-Read 20 Minutes"]
        XCTAssertTrue(habit.waitForExistence(timeout: 5))
        if !habit.isHittable { app.swipeUp() }
        habit.swipeLeft()
        let swipe = XCTAttachment(screenshot: app.screenshot())
        swipe.name = "Habit swipe to delete"
        swipe.lifetime = .keepAlways
        add(swipe)
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["Delete Read 20 Minutes?"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["This permanently deletes the habit and all its check-in history. This can’t be undone."].exists)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(habit.exists)
        habit.swipeLeft()
        app.buttons["Delete"].tap()
        let confirmation = XCTAttachment(screenshot: app.screenshot())
        confirmation.name = "Habit deletion confirmation"
        confirmation.lifetime = .keepAlways
        add(confirmation)
        app.buttons["Delete Habit"].tap()
        XCTAssertTrue(habit.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["habit-detail-Drink Water"].exists)

        app.buttons["habit-detail-Drink Water"].tap()
        app.buttons["Habit options"].tap()
        app.buttons["trash"].tap()
        app.alerts.buttons["Delete Habit"].tap()
        XCTAssertTrue(app.staticTexts["A clearer way to keep track"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testReturningUserWithOnlyFinishedWorkGetsGenericCapturePrompt() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-completed-task-fixture"]
        app.launch()

        let capture = app.buttons["first-task-cta"]
        XCTAssertTrue(capture.waitForExistence(timeout: 5))
        XCTAssertEqual(capture.label, "Add a task")
        XCTAssertFalse(app.buttons["Add your first task"].exists)
    }

    @MainActor
    func testDefaultCapturePersistsAcrossDiskBackedRelaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-ui-testing-persistent-store"]
        app.launchEnvironment["TENORA_PERSISTENCE_TEST_NAMESPACE"] = UUID().uuidString
        app.launch()

        XCTAssertTrue(app.buttons["Add task"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Create Tenora account"].exists)
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.waitForExistence(timeout: 1))

        app.buttons["Add task"].tap()
        let title = app.textFields["What do you need to remember?"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        title.typeText("First-use persistence smoke")
        app.buttons["Add"].tap()

        app.tabBars.buttons["Inbox"].tap()
        XCTAssertTrue(app.staticTexts["First-use persistence smoke"].waitForExistence(timeout: 5))

        app.terminate()
        app.launch()
        app.tabBars.buttons["Inbox"].tap()
        XCTAssertTrue(app.staticTexts["First-use persistence smoke"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testCaptureCanBringTaskBackNextWeekWithoutChangingDefaultCapture() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()

        app.buttons["Add task"].tap()
        let title = app.textFields["What do you need to remember?"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.typeText("Renew library card")

        let disclosure = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Bring back")
        ).firstMatch
        XCTAssertTrue(disclosure.waitForExistence(timeout: 5))
        disclosure.tap()
        let nextWeek = app.buttons["bring-back-next-week"]
        XCTAssertTrue(nextWeek.waitForExistence(timeout: 5))
        nextWeek.tap()

        let confirmation = app.descendants(matching: .any)["bring-back-confirmation"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        XCTAssertTrue(confirmation.label.contains("Returns in Today"))
        XCTAssertTrue(confirmation.label.contains("9:00"))
        XCTAssertTrue(confirmation.label.contains("not a due date"))

        app.buttons["Add"].tap()
        app.tabBars.buttons["Inbox"].tap()
        XCTAssertTrue(app.staticTexts["Renew library card"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testQuickCaptureCanPinSomethingToday() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()
        app.buttons["Add task"].tap()
        let title = app.textFields["What do you need to remember?"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.typeText("Keep the quote in sight")

        let visibility = app.buttons["capture-visibility"]
        XCTAssertTrue(visibility.waitForExistence(timeout: 5))
        visibility.tap()
        app.buttons["Keep in front today"].tap()
        app.buttons["Add"].tap()

        app.tabBars.buttons["Inbox"].tap()
        let task = app.staticTexts["Keep the quote in sight"]
        XCTAssertTrue(task.waitForExistence(timeout: 5))
        task.tap()
        let pin = app.switches["Keep in front today"]
        XCTAssertTrue(pin.waitForExistence(timeout: 5))
        XCTAssertEqual(pin.value as? String, "1")
    }

    @MainActor
    func testHabitTrackerShowsPracticalProgressWithoutGameLanguage() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-habit-tracker-test"]
        app.launch()

        XCTAssertTrue(app.descendants(matching: .any)["habit-today-summary"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["habit-week-summary"].exists)
        XCTAssertTrue(app.buttons["Today"].exists)
        XCTAssertTrue(app.buttons["All habits"].exists)
        XCTAssertTrue(app.staticTexts["Read 20 Minutes"].exists)
        XCTAssertTrue(app.staticTexts["Drink Water"].exists)
        XCTAssertFalse(app.staticTexts["XP"].exists)
        XCTAssertFalse(app.staticTexts["Level"].exists)
        XCTAssertFalse(app.staticTexts["Quest"].exists)

        let previousDay = app.buttons["habit-previous-day"]
        XCTAssertTrue(previousDay.exists)
        previousDay.tap()
        let selectedDay = app.staticTexts["habit-selected-day-label"]
        XCTAssertTrue(selectedDay.waitForExistence(timeout: 2))
        XCTAssertEqual(selectedDay.label, "Yesterday")

        let previousCheckIn = app.buttons["habit-toggle-Read 20 Minutes"]
        XCTAssertTrue(previousCheckIn.waitForExistence(timeout: 2))
        previousCheckIn.tap()
        let becameCompleted = expectation(
            for: NSPredicate(format: "label BEGINSWITH %@", "Undo completion"),
            evaluatedWith: previousCheckIn
        )
        wait(for: [becameCompleted], timeout: 2)

        XCTAssertTrue(app.buttons["habit-return-today"].exists)

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Tenora Functional Habit Tracker"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    func testSettingsMenuStaysConciseAndRoutesToDetails() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()
        app.buttons["Settings"].tap()

        for label in ["Account", "Household", "Weekly schedule", "Calendar", "Reminders", "Recovery", "Data & Privacy", "About Tenora"] {
            XCTAssertTrue(app.staticTexts[label].waitForExistence(timeout: 5), label)
        }
        app.staticTexts["Calendar"].tap()
        XCTAssertTrue(app.navigationBars["Calendar"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["calendar-connection-heading"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testConfiguredAccountPageClearlyKeepsSignInOptional() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()
        app.buttons["Settings"].tap()
        app.staticTexts["Account"].tap()

        XCTAssertTrue(app.navigationBars["Account"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Not signed in"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Sign in is optional. You can continue using Tenora without an account."].exists)
        XCTAssertTrue(app.buttons["Continue with Apple"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Signing in identifies you as an adult")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Personal Sync covers tasks, habits, and check-in history")).firstMatch.exists)
    }

    @MainActor
    func testInboxSwipeRightCompletesTask() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-swipe-fixture"]
        app.launch()
        app.tabBars.buttons["Inbox"].tap()

        let task = app.staticTexts["Swipe action task"]
        XCTAssertTrue(task.waitForExistence(timeout: 5))
        task.swipeRight()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Nothing waiting"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testLostTrackRecoveryRestoresTheLastIntentionalThread() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-continuity-fixture", "-reset-working-schedule"]
        app.launch()

        XCTAssertTrue(app.buttons["What was I doing?"].waitForExistence(timeout: 5))
        app.buttons["What was I doing?"].tap()
        XCTAssertTrue(app.staticTexts["YOU WERE DOING"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Finish lesson notes"].exists)
        XCTAssertTrue(app.staticTexts["Write the opening paragraph"].exists)
        XCTAssertTrue(app.staticTexts["You paused because: Lunch"].exists)
        app.buttons["Resume"].tap()
        XCTAssertTrue(app.buttons["I'm stuck"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testStuckHelpTurnsTheNextStepIntoAShortStart() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-continuity-fixture", "-reset-working-schedule"]
        app.launch()
        app.buttons["What was I doing?"].tap()
        app.buttons["Resume"].tap()
        XCTAssertTrue(app.buttons["I'm stuck"].waitForExistence(timeout: 5))
        app.buttons["I'm stuck"].tap()
        XCTAssertTrue(app.staticTexts["What's stopping you?"].waitForExistence(timeout: 5))
        app.buttons["I don't know where to start"].tap()
        let step = app.textFields["stuck-next-step"]
        XCTAssertTrue(step.waitForExistence(timeout: 5))
        XCTAssertEqual(step.value as? String, "Write the opening paragraph")
        app.buttons["Start with 3 minutes"].tap()
        XCTAssertTrue(app.staticTexts["just-start-countdown"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testJustStartUsesTheSmallestStepAndCanStopWithoutCompleting() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-continuity-fixture", "-reset-working-schedule"]
        app.launch()
        app.buttons["What was I doing?"].tap()
        app.buttons["Resume"].tap()
        XCTAssertTrue(app.buttons["Just Start"].waitForExistence(timeout: 5))
        app.buttons["Just Start"].tap()
        XCTAssertTrue(app.textFields["just-start-next-step"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["just-start-next-step"].value as? String, "Write the opening paragraph")
        app.buttons["Start 3 minutes"].tap()
        XCTAssertTrue(app.staticTexts["just-start-countdown"].waitForExistence(timeout: 5))
        app.buttons["I'm done for now"].tap()
        XCTAssertTrue(app.buttons["What was I doing?"].waitForExistence(timeout: 5))
        app.buttons["What was I doing?"].tap()
        XCTAssertTrue(app.staticTexts["Write the opening paragraph"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testUserCanSetAnIndividualWeekdayAsOff() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-reset-working-schedule"]
        app.launch()
        app.buttons["Settings"].tap()
        app.buttons["Weekly schedule"].tap()
        XCTAssertTrue(app.buttons["workday-2"].waitForExistence(timeout: 5))
        app.buttons["workday-2"].tap()
        let dayOff = app.segmentedControls["workday-status"].buttons["Day off"]
        XCTAssertTrue(dayOff.waitForExistence(timeout: 5))
        dayOff.tap()
        XCTAssertTrue(dayOff.isSelected)
        app.terminate()
        app.launchArguments = ["-ui-testing"]
        app.launch()
        app.buttons["Settings"].tap()
        app.buttons["Weekly schedule"].tap()
        app.buttons["workday-2"].tap()
        XCTAssertTrue(app.segmentedControls["workday-status"].buttons["Day off"].isSelected)
    }

    @MainActor
    func testResumeCaptureAndHoldPreserveTheThread() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-continuity-fixture", "-reset-working-schedule"]
        app.launch()
        app.buttons["What was I doing?"].tap()
        XCTAssertTrue(app.staticTexts["Write the opening paragraph"].waitForExistence(timeout: 5))
        app.buttons["Resume"].tap()
        app.buttons["Add task"].tap()
        let title = app.textFields["What do you need to remember?"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.typeText("Order camp shirts")
        app.buttons["Add"].tap()
        XCTAssertTrue(app.staticTexts["Back to: Finish lesson notes"].waitForExistence(timeout: 5))
        app.buttons["Resume"].tap()
        app.tabBars.buttons["Inbox"].tap()
        app.staticTexts["Finish lesson notes"].tap()
        app.swipeUp()
        app.buttons["Hold my place"].tap()
        let reason = app.textFields["Why are you stopping?"]
        XCTAssertTrue(reason.waitForExistence(timeout: 5))
        reason.tap()
        reason.typeText("Meeting")
        app.buttons["Hold"].tap()
        app.buttons["Save"].tap()
        app.tabBars.buttons["Today"].tap()
        app.buttons["What was I doing?"].tap()
        XCTAssertTrue(app.staticTexts["You paused because: Meeting"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Write the opening paragraph"].exists)
    }
    @MainActor
    func testCaptureScheduleCompleteAndOpenReview() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()
        app.buttons["Add task"].tap()
        let title = app.textFields["What do you need to remember?"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.typeText("UI test task")
        app.buttons["Add"].tap()
        app.tabBars.buttons["Inbox"].tap()
        XCTAssertTrue(app.staticTexts["UI test task"].waitForExistence(timeout: 5))
        app.staticTexts["UI test task"].tap()
        XCTAssertTrue(app.switches["Schedule"].waitForExistence(timeout: 5))
        app.switches["Schedule"].tap()
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Complete UI test task"].waitForExistence(timeout: 5))
        app.buttons["Complete UI test task"].tap()
        XCTAssertTrue(app.staticTexts["Nothing waiting"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Today"].tap()
        app.swipeUp()
        app.buttons["Morning review"].tap()
        app.buttons["Begin"].tap()
        XCTAssertTrue(app.staticTexts["Your place is held."].waitForExistence(timeout: 5))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["Finish"].tap()
    }
}
