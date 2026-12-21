import XCTest

final class FeedingFlowTests: XCTestCase {
    @MainActor
    func testOfflineFeedSurvivesRelaunchAndCanBeUndone() throws {
        #if targetEnvironment(simulator)
        let app = XCUIApplication()
        app.launchEnvironment["MILK_TAP_UI_TEST"] = UUID().uuidString
        app.launch()
        let left = app.buttons["feed.left"]
        XCTAssertTrue(left.waitForExistence(timeout: 10))
        left.tap()
        XCTAssertTrue(app.buttons["feed.switch"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        let change = app.buttons["feed.switch"]
        XCTAssertTrue(change.waitForExistence(timeout: 10))
        change.tap()
        app.buttons["feed.stop"].tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.edit.'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        app.buttons["feed.undo"].tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        XCTAssertTrue(left.exists)
        #else
        throw XCTSkip("This test uses a disposable simulator-only history.")
        #endif
    }
}
