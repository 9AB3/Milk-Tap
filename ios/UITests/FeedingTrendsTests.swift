import XCTest

final class FeedingTrendsTests: XCTestCase {
    @MainActor private func launch(history: Bool = false) throws -> XCUIApplication {
        #if targetEnvironment(simulator)
        let app = XCUIApplication()
        app.launchEnvironment["MILK_TAP_UI_TEST"] = UUID().uuidString
        if history {
            app.launchEnvironment["MILK_TAP_SCREENSHOTS"] = "1"
            app.launchEnvironment["MILK_TAP_TRENDS_UI_TEST"] = "1"
        }
        app.launch()
        return app
        #else
        throw XCTSkip("Use a temporary Simulator history.")
        #endif
    }

    @MainActor
    func testEmptyHistoryAndBothSummaryButtons() throws {
        let app = try launch()
        let today = app.buttons["home.today"]
        let rolling = app.buttons["home.rolling"]
        XCTAssertTrue(today.waitForExistence(timeout: 15))
        XCTAssertTrue(today.wait(for: \.isHittable, toEqual: true, timeout: 10))
        XCTAssertTrue(rolling.wait(for: \.isHittable, toEqual: true, timeout: 10))
        XCTAssertEqual(rolling.value as? String, "0 feeds")
        today.tap()
        XCTAssertTrue(app.staticTexts["trends.empty"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["trends.next"].isEnabled)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["feed.left"].waitForExistence(timeout: 8))
        app.buttons["feed.left"].tap()
        XCTAssertTrue(app.buttons["feed.stop"].waitForExistence(timeout: 8))
        XCTAssertEqual(today.value as? String, "1 feed")
        XCTAssertEqual(rolling.value as? String, "1 feed")
        app.buttons["feed.switch"].tap()
        XCTAssertEqual(rolling.value as? String, "1 feed")
        app.buttons["feed.stop"].tap()
        XCTAssertTrue(app.buttons["feed.left"].waitForExistence(timeout: 8))
        XCTAssertEqual(rolling.value as? String, "1 feed")
        rolling.tap()
        XCTAssertTrue(app.staticTexts["trends.month"].waitForExistence(timeout: 8))
    }

    @MainActor
    func testBrowseMonthsSelectDayAndEditHistoricalFeed() throws {
        let app = try launch(history: true)
        let entry = app.buttons["home.trends"]
        XCTAssertTrue(entry.waitForExistence(timeout: 20))
        entry.tap()
        let month = app.staticTexts["trends.month"]
        XCTAssertTrue(month.waitForExistence(timeout: 8))
        let current = month.label
        let previous = app.buttons["trends.previous"]
        let next = app.buttons["trends.next"]
        previous.tap()
        XCTAssertTrue(app.buttons["trends.current"].waitForExistence(timeout: 6))
        XCTAssertNotEqual(month.label, current)
        next.tap()
        XCTAssertTrue(app.buttons["trends.current"].waitForNonExistence(timeout: 6))
        XCTAssertEqual(month.label, current)
        previous.tap()
        XCTAssertTrue(app.buttons["trends.current"].waitForExistence(timeout: 6))
        let back = app.buttons["trends.previousDay"]
        if !back.isHittable { app.swipeUp() }
        let day = app.staticTexts["trends.day"]
        XCTAssertTrue(day.waitForExistence(timeout: 8))
        let old = day.label
        back.tap()
        XCTAssertNotEqual(day.label, old)
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'trends.edit.'")).firstMatch
        if !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        let editedRow = app.buttons[row.identifier]
        let originalLabel = editedRow.label
        row.tap()
        let save = app.buttons["editor.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        let right = app.segmentedControls.buttons["Right"]
        let side = right.isSelected ? app.segmentedControls.buttons["Left"] : right
        side.tap()
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 8))
        XCTAssertTrue(editedRow.waitForExistence(timeout: 8))
        XCTAssertNotEqual(editedRow.label, originalLabel)
        app.buttons["trends.current"].tap()
        XCTAssertTrue(app.buttons["trends.current"].waitForNonExistence(timeout: 6))
        XCTAssertEqual(month.label, current)
    }

    @MainActor
    func testFeedingDayTimePickerPersistsAfterRelaunch() throws {
        let app = try launch()
        let settings = app.buttons["home.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        let start = app.buttons["settings.feedingDay"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        let before = start.value as? String
        start.tap()
        let minutes = app.pickerWheels.element(boundBy: 1)
        XCTAssertTrue(minutes.waitForExistence(timeout: 8))
        minutes.adjust(toPickerWheelValue: "30")
        app.buttons["settings.daySave"].tap()
        XCTAssertTrue(minutes.waitForNonExistence(timeout: 8))
        let after = try XCTUnwrap(start.value as? String)
        XCTAssertNotEqual(before, after)
        app.terminate()
        app.launch()
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        XCTAssertEqual(start.value as? String, after)
    }
}
