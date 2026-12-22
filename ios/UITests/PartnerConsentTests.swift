import XCTest

final class PartnerConsentTests: XCTestCase {
    @MainActor
    func testDecliningCloudConsentLeavesLocalFeedAndSyncOff() throws {
        #if targetEnvironment(simulator)
        let app = XCUIApplication()
        app.launchEnvironment["MILK_TAP_UI_TEST"] = UUID().uuidString
        app.launchEnvironment["MILK_TAP_PARTNER_UI_TEST"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["feed.left"].waitForExistence(timeout: 12))
        app.buttons["feed.left"].tap()
        XCTAssertTrue(app.buttons["feed.switch"].waitForExistence(timeout: 6))
        app.buttons["home.settings"].tap()
        let invite = app.buttons["Invite Partner"].firstMatch
        if !invite.waitForExistence(timeout: 4) || !invite.isHittable { app.swipeUp() }
        XCTAssertTrue(invite.waitForExistence(timeout: 5))
        invite.tap()
        let enable = app.buttons["sharing.enable"].firstMatch
        if !enable.waitForExistence(timeout: 4) || !enable.isHittable { app.swipeUp() }
        XCTAssertTrue(enable.waitForExistence(timeout: 5))
        enable.tap()
        let decline = app.buttons["sharing.decline"].firstMatch
        XCTAssertTrue(decline.waitForExistence(timeout: 8))
        XCTAssertEqual(decline.label, "Keep offline")
        XCTAssertFalse(app.buttons["sharing.confirm"].isEnabled)
        decline.tap()
        XCTAssertFalse(app.textFields["sharing.contact"].exists)
        XCTAssertTrue(enable.waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["feed.switch"].waitForExistence(timeout: 12))
        app.buttons["feed.stop"].tap()
        XCTAssertTrue(app.buttons["feed.undo"].waitForExistence(timeout: 5))
        #else
        throw XCTSkip("Only a disposable Simulator history may be used.")
        #endif
    }
}
