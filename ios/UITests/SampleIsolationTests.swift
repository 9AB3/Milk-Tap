import XCTest

final class SampleIsolationTests: XCTestCase {
    @MainActor
    func testSampleHandoverLeavesRunningPersonalTimerUntouched() throws {
        #if targetEnvironment(simulator)
        let app = XCUIApplication()
        app.launchEnvironment["MILK_TAP_UI_TEST"] = UUID().uuidString
        app.launchEnvironment["MILK_TAP_SAMPLE_UI_TEST"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["feed.left"].waitForExistence(timeout: 12))
        app.buttons["feed.left"].tap()
        XCTAssertTrue(app.buttons["feed.switch"].waitForExistence(timeout: 5))
        app.buttons["home.settings"].tap()
        let link = app.descendants(matching: .any)["sharing.openSamples"].firstMatch
        if !link.waitForExistence(timeout: 4) || !link.isHittable { app.swipeUp() }
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()
        XCTAssertTrue(app.buttons["sample.left"].waitForExistence(timeout: 5))
        app.buttons["sample.left"].tap()
        app.buttons["sample.switch"].tap()
        app.buttons["sample.stop"].tap()
        XCTAssertTrue(app.staticTexts["sample.elapsed"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["feed.switch"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.staticTexts["sample.elapsed"].exists)
        app.buttons["feed.stop"].tap()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.edit.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 1)
        #else
        throw XCTSkip("Disposable simulator-only history required.")
        #endif
    }
}
