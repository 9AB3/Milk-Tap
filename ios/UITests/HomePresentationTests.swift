import UIKit
import XCTest

final class HomePresentationTests: XCTestCase {
    @MainActor
    private func launch() throws -> XCUIApplication {
        #if targetEnvironment(simulator)
        let app = XCUIApplication()
        app.launchEnvironment["MILK_TAP_UI_TEST"] = UUID().uuidString
        return app
        #else
        throw XCTSkip("Use disposable simulator-only history.")
        #endif
    }

    @MainActor
    func testUndoExpiresAndANewStartClearsItImmediately() throws {
        let app = try launch()
        app.launch()
        let left = app.buttons["feed.left"]
        let undo = app.buttons["feed.undo"]
        XCTAssertTrue(left.waitForExistence(timeout: 10))
        left.tap()
        app.buttons["feed.stop"].tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertTrue(undo.waitForNonExistence(timeout: 23))
        left.tap()
        app.buttons["feed.stop"].tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        app.buttons["feed.right"].tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testDarkAppearanceAndAccessibleTextKeepControlsReachable() throws {
        let app = try launch()
        app.launchArguments = ["-AppleInterfaceStyle", "Dark", "-UIPreferredContentSizeCategoryName",
                               UIContentSizeCategory.accessibilityExtraLarge.rawValue]
        app.launchEnvironment["MILK_TAP_SCREENSHOTS"] = "1"
        app.launch()
        XCTAssertTrue(app.staticTexts["summary.sinceStart"].waitForExistence(timeout: 10))
        for metric in ["home.today", "home.rolling"] {
            XCTAssertTrue(app.buttons[metric].waitForExistence(timeout: 8))
            XCTAssertFalse(app.buttons[metric].label.isEmpty)
        }
        for id in ["feed.left", "feed.right"] {
            let control = app.buttons[id]
            // The accessibility tree can precede the safe-area layout.
            // Require a hit target without scrolling the content.
            XCTAssertTrue(control.wait(for: \.isHittable, toEqual: true, timeout: 10), id)
            XCTAssertFalse(control.label.isEmpty)
            XCTAssertGreaterThanOrEqual(control.frame.height, 44)
        }
        app.buttons["feed.right"].tap()
        app.buttons["feed.switch"].tap()
        let stop = app.buttons["feed.stop"]
        XCTAssertTrue(stop.wait(for: \.isHittable, toEqual: true, timeout: 10))
        XCTAssertGreaterThanOrEqual(stop.frame.height, 44)
        stop.tap()
        XCTAssertTrue(app.buttons["feed.undo"].waitForExistence(timeout: 5))
    }
}
