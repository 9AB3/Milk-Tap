import XCTest

final class HistoryFlowTests: XCTestCase {
    @MainActor
    func testAddEditDeleteAndRestoreFeed() throws {
        #if targetEnvironment(simulator)
        let app = XCUIApplication()
        app.launchEnvironment["MILK_TAP_UI_TEST"] = UUID().uuidString
        app.launch()

        let add = app.buttons["feed.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        let save = app.buttons["editor.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        app.buttons["editor.switch"].tap()
        save.tap()

        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.edit.'"))
        let first = rows.firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        let id = first.identifier
        let row = app.buttons[id]
        row.tap()

        let right = app.segmentedControls.buttons["Right"]
        XCTAssertTrue(right.waitForExistence(timeout: 5))
        right.tap()
        XCTAssertTrue(save.isEnabled)
        save.tap()

        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        XCTAssertEqual(rows.count, 1)
        row.tap()
        XCTAssertTrue(right.waitForExistence(timeout: 5))
        XCTAssertTrue(right.isSelected)

        let delete = app.buttons["editor.delete"]
        if !delete.isHittable { app.swipeUp() }
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        // System alerts expose their button label across iOS versions.
        let confirm = app.buttons["Delete"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        confirm.tap()

        // Synchronise with the completed deletion and sheet dismissal once.
        // Two serial polling waits can consume the seven-second undo window
        // while a slow Simulator is still collecting accessibility snapshots.
        let undo = app.buttons["feed.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        XCTAssertFalse(row.exists)
        undo.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertEqual(rows.count, 1)
        #else
        throw XCTSkip("This test uses a disposable simulator-only history.")
        #endif
    }
}
