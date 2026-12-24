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

    @MainActor
    func testConfirmedInvitationFailureKeepsContactAndExplainsTheFailure() throws {
        #if targetEnvironment(simulator)
        let app = XCUIApplication()
        app.launchEnvironment["MILK_TAP_UI_TEST"] = UUID().uuidString
        app.launchEnvironment["MILK_TAP_PARTNER_UI_TEST"] = "1"
        app.launchEnvironment["MILK_TAP_INVITATION_UI_TEST"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["home.settings"].waitForExistence(timeout: 12))
        app.buttons["home.settings"].tap()
        let invite = app.buttons["Invite Partner"].firstMatch
        if !invite.waitForExistence(timeout: 4) || !invite.isHittable { app.swipeUp() }
        XCTAssertTrue(invite.waitForExistence(timeout: 5))
        invite.tap()
        let contact = app.textFields["sharing.contact"].firstMatch
        if !contact.waitForExistence(timeout: 4) || !contact.isHittable { app.swipeUp() }
        XCTAssertTrue(contact.waitForExistence(timeout: 5))
        contact.tap()
        let address = "parent@example.org"
        contact.typeText(address)
        let submit = app.buttons["sharing.invite"].firstMatch
        if !submit.isHittable { app.swipeUp() }
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        submit.tap()
        let confirm = app.alerts.buttons["Invite Partner"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        // No CloudKit entitlements in this offline Simulator configuration.
        // XCUIElementQuery's identifier subscript is limited to 128 characters.
        // Match the full visible message, even when it wraps across lines.
        let message = "Sharing is unavailable in this build. Update Milk Tap on both phones. " +
            "If sharing still fails, contact support with the technical details."
        let failure = app.staticTexts.matching(NSPredicate(format: "label == %@", message)).firstMatch
        XCTAssertTrue(failure.waitForExistence(timeout: 6))
        XCTAssertTrue(contact.waitForExistence(timeout: 5))
        XCTAssertEqual(contact.value as? String, address)
        XCTAssertTrue(app.buttons["Technical details"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Up to date on this iPhone"].exists)
        let details = app.buttons["Technical details"].firstMatch
        if !details.isHittable { app.swipeDown() }
        details.tap()
        let copy = app.buttons["Copy technical details"].firstMatch
        if !copy.waitForExistence(timeout: 4) || !copy.isHittable { app.swipeUp() }
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        copy.tap()
        XCTAssertTrue(app.staticTexts["Details copied on this iPhone for five minutes."].waitForExistence(timeout: 5))
        #else
        throw XCTSkip("Only a disposable Simulator history may be used.")
        #endif
    }
}
