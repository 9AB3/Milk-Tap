import AppIntents
import XCTest
@testable import MilkTap

final class FeedIntentTests: XCTestCase {
    func testDuplicateAndStaleButtonsDoNotChangeAnotherSegment() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("tracker.json")
        let widget = TrackerStore(fileURL: file)
        let app = TrackerStore(fileURL: file)
        let start = Date(timeIntervalSince1970: 1_735_697_400)
        try FeedIntent(.left).apply(to: widget, at: start)
        try FeedIntent(.right).apply(to: widget, at: start.addingTimeInterval(1))
        let left = try XCTUnwrap(app.read().active)
        XCTAssertEqual(left.side, .left)
        let change = FeedIntent(.change, revision: left.revision)
        try change.apply(to: widget, at: start.addingTimeInterval(480))
        try change.apply(to: widget, at: start.addingTimeInterval(481))
        try FeedIntent(.stop, revision: left.revision).apply(to: widget, at: start.addingTimeInterval(482))
        let right = try XCTUnwrap(app.read().active)
        XCTAssertEqual(right.side, .right)
        let stop = FeedIntent(.stop, revision: right.revision)
        try stop.apply(to: widget, at: start.addingTimeInterval(900))
        try stop.apply(to: widget, at: start.addingTimeInterval(901))
        let state = try app.read()
        XCTAssertNil(state.active)
        XCTAssertEqual(state.feeds.count, 1)
        let feed = try XCTUnwrap(state.feeds.first)
        XCTAssertEqual(feed.duration(on: .left), 480)
        XCTAssertEqual(feed.duration(on: .right), 420)
    }
}
