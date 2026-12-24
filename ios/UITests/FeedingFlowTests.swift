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

extension FeedingFlowTests {
    @MainActor
    func testPauseRelaunchResumeAndStopWhilePaused() throws {
        #if targetEnvironment(simulator)
        let app = XCUIApplication()
        app.launchEnvironment["MILK_TAP_UI_TEST"] = UUID().uuidString
        app.launch()
        // On launch the accessibility tree can precede the bottom bar's
        // layout. Check the hit target before every tap, including relaunch.
        @MainActor func ready(_ name: String) throws -> XCUIElement {
            let button = app.buttons["feed." + name]
            guard button.waitForExistence(timeout: 10),
                  button.wait(for: \.isHittable, toEqual: true, timeout: 12) else {
                throw NSError(domain: "MilkTapUITests", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Feed control did not become tappable: " + name
                ])
            }
            return button
        }
        try ready("right").tap()
        try ready("pause").tap()
        _ = try ready("resume")
        XCTAssertFalse(app.buttons["feed.switch"].exists)
        app.terminate()
        app.launch()
        try ready("resume").tap()
        try ready("pause").tap()
        _ = try ready("resume")
        try ready("stop").tap()
        _ = try ready("right")
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.edit.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 1)
        #else
        throw XCTSkip("Use a disposable test history.")
        #endif
    }
}
