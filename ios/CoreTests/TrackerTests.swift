import Foundation
import XCTest
@testable import MilkCore

final class TrackerTests: XCTestCase {
    // A fictional 02:10 UTC on a fixed day.
    private let start = Date(timeIntervalSince1970: 1_735_689_600 + 2 * 3600 + 10 * 60)

    func testBriefExampleAcrossIndependentWidgetAndAppInstances() throws {
        let file = testFile()
        let widget = TrackerStore(fileURL: file)
        let app = TrackerStore(fileURL: file)
        var preferences = Preferences()
        XCTAssertTrue(preferences.showLastOnWidget)
        XCTAssertFalse(preferences.remindersEnabled)
        preferences.remindersEnabled = true
        try app.update { try $0.apply(.settings(preferences)) }
        try widget.update { try $0.apply(.start(.left), now: start) }
        let left = try XCTUnwrap(app.read().active)
        XCTAssertEqual(left.start, start)
        XCTAssertNil(try app.read().nextReminder(now: start))
        XCTAssertTrue(try app.read().pendingChanges.isEmpty)

        let switched = start.addingTimeInterval(8 * 60)
        try app.update { try $0.apply(.switchSide(left.revision), now: switched) }
        let right = try XCTUnwrap(TrackerStore(fileURL: file).read().active)
        XCTAssertEqual(right.start, start)
        XCTAssertEqual(right.sideStart, switched)
        XCTAssertEqual(right.side, .right)
        XCTAssertEqual(right.id, left.id)
        XCTAssertNotEqual(right.revision, left.revision)

        let finished = start.addingTimeInterval(15 * 60)
        try widget.update { try $0.apply(.stop(right.revision), now: finished) }
        let state = try app.read()
        XCTAssertNil(state.active)
        XCTAssertEqual(state.feeds.count, 1)
        let feed = try XCTUnwrap(state.feeds.first)
        XCTAssertEqual(feed.id, left.id)
        XCTAssertEqual(feed.lastSide, .right)
        XCTAssertEqual(feed.duration, 900)
        XCTAssertEqual(feed.duration(on: .left), 480)
        XCTAssertEqual(feed.duration(on: .right), 420)
        XCTAssertEqual(state.nextReminder(now: finished), start.addingTimeInterval(3 * 3600))

        preferences.anchor = .end
        let fromEnd = try app.update { try $0.apply(.settings(preferences)) }
        XCTAssertEqual(fromEnd.nextReminder(now: finished), finished.addingTimeInterval(3 * 3600))
        let five = start.addingTimeInterval(170 * 60)
        try widget.update { try $0.apply(.start(.right), now: five) }
        XCTAssertNil(try app.read().nextReminder(now: five))
    }

    func testTimerActionsAreBoundToCurrentRevision() throws {
        var state = TrackerState()
        try state.apply(.start(.right), now: start)
        let first = try XCTUnwrap(state.active)
        XCTAssertThrowsError(try state.apply(.start(.left), now: start))
        XCTAssertThrowsError(try state.apply(.stop(first.revision), now: start))
        XCTAssertThrowsError(try state.apply(.switchSide(first.revision), now: start.addingTimeInterval(-5)))
        XCTAssertEqual(state.active, first)
        try state.apply(.switchSide(first.revision), now: start.addingTimeInterval(10))
        XCTAssertThrowsError(try state.apply(.switchSide(first.revision)))
        XCTAssertThrowsError(try state.apply(.stop(first.revision)))
        XCTAssertThrowsError(try state.apply(.discard(first.revision)))
        let second = try XCTUnwrap(state.active)
        try state.apply(.switchSide(second.revision), now: start.addingTimeInterval(25))
        let third = try XCTUnwrap(state.active)
        try state.apply(.stop(third.revision), now: start.addingTimeInterval(45))
        XCTAssertThrowsError(try state.apply(.stop(third.revision)))
        XCTAssertEqual(state.feeds.count, 1)
        XCTAssertEqual(state.feeds.first?.duration(on: .right), 30)
        XCTAssertEqual(state.feeds.first?.duration(on: .left), 15)
    }

    func testHistoryEditsDeleteUndoAndReminders() throws {
        var state = TrackerState()
        var prefs = Preferences(remindersEnabled: true, intervalMinutes: 60)
        try state.apply(.settings(prefs))
        let first = sample()
        let second = sample(offset: 1200)
        let now = start.addingTimeInterval(1500)
        try state.apply(.save(second), now: now)
        try state.apply(.save(first), now: now)
        XCTAssertEqual(state.feeds, [second, first])
        XCTAssertEqual(state.nextReminder(now: now), second.start.addingTimeInterval(3600))
        var edit = second
        edit.segments[0].side = .right
        edit.segments[0].start.addTimeInterval(-300)
        try state.apply(.save(edit), now: now)
        XCTAssertEqual(state.feeds, [edit, first])
        XCTAssertEqual(state.nextReminder(now: now), edit.start.addingTimeInterval(3600))
        try state.apply(.delete(second.id), now: now)
        XCTAssertEqual(state.nextReminder(now: now), first.start.addingTimeInterval(3600))
        XCTAssertThrowsError(try state.apply(.delete(second.id)))
        try state.apply(.save(edit), now: now)
        XCTAssertEqual(state.feeds, [edit, first])
        XCTAssertNil(state.nextReminder(now: edit.start.addingTimeInterval(3600)))
        XCTAssertNil(state.nextReminder(now: edit.start.addingTimeInterval(3601)))
        try state.apply(.start(.right), now: now)
        let active = try XCTUnwrap(state.active)
        try state.apply(.discard(active.revision), now: now)
        XCTAssertEqual(state.feeds, [edit, first])
        XCTAssertEqual(state.nextReminder(now: now), edit.start.addingTimeInterval(3600))
        prefs.remindersEnabled = false
        try state.apply(.settings(prefs))
        XCTAssertNil(state.nextReminder(now: now))
    }

    func testRejectsInvalidEditorAndSettingsWithoutChangingState() throws {
        var state = TrackerState()
        let feed = sample()
        let now = feed.end
        for invalid in [
            Feed(segments: []),
            Feed(segments: [Segment(side: .left, start: now, end: now)]),
            Feed(segments: [Segment(side: .left, start: now, end: start)]),
            Feed(segments: [Segment(side: .right, start: Date(timeIntervalSince1970: -1), end: now)]),
            Feed(segments: feed.segments + feed.segments),
            Feed(segments: feed.segments + [Segment(side: .left, start: now, end: now.addingTimeInterval(1))]),
            Feed(segments: feed.segments + [Segment(side: .right, start: now.addingTimeInterval(1),
                                                   end: now.addingTimeInterval(2))])
        ] {
            XCTAssertThrowsError(try state.apply(.save(invalid), now: now.addingTimeInterval(60)))
        }
        XCTAssertThrowsError(try state.apply(.save(feed), now: start))
        XCTAssertThrowsError(try state.apply(.settings(Preferences(intervalMinutes: 0))))
        XCTAssertThrowsError(try state.apply(.settings(Preferences(intervalMinutes: 1441))))
        XCTAssertEqual(state, TrackerState())
    }

    func testAlwaysAbleToStopAtSegmentLimit() throws {
        var state = TrackerState()
        try state.apply(.start(.left), now: start)
        for step in 1...255 {
            let revision = try XCTUnwrap(state.active?.revision)
            try state.apply(.switchSide(revision), now: start.addingTimeInterval(Double(step)))
        }
        let revision = try XCTUnwrap(state.active?.revision)
        let now = start.addingTimeInterval(256)
        XCTAssertThrowsError(try state.apply(.switchSide(revision), now: now))
        try state.apply(.stop(revision), now: now)
        XCTAssertEqual(state.feeds.first?.segments.count, 256)
    }

    func testStoreRollsBackFailedUpdatesAndPreservesUnreadableData() throws {
        let file = testFile()
        let store = TrackerStore(fileURL: file)
        let before = try store.update { try $0.apply(.save(sample()), now: start.addingTimeInterval(70)) }
        XCTAssertThrowsError(try store.update {
            try $0.apply(.start(.right), now: start)
            throw TrackerError.invalidSync
        })
        XCTAssertEqual(try store.read(), before)
        for bytes in [Data("not json".utf8), Data("{\"version\":42,\"state\":{}}".utf8)] {
            try bytes.write(to: file)
            XCTAssertThrowsError(try store.read())
            XCTAssertThrowsError(try store.update { $0 = TrackerState() })
            XCTAssertEqual(try Data(contentsOf: file), bytes)
        }
    }

    func testConcurrentWritersDoNotLoseFeeds() throws {
        let file = testFile()
        let feeds = (0..<32).map { sample(offset: Double($0) * 60) }
        let now = start.addingTimeInterval(3600)
        DispatchQueue.concurrentPerform(iterations: feeds.count) { index in
            do {
                try TrackerStore(fileURL: file).update { try $0.apply(.save(feeds[index]), now: now) }
            } catch {
                XCTFail("Unexpected failure writing a feed: \(error)")
            }
        }
        XCTAssertEqual(try TrackerStore(fileURL: file).read().feeds, Array(feeds.reversed()))
    }

    private func sample(offset: TimeInterval = 0) -> Feed {
        let date = start.addingTimeInterval(offset)
        return Feed(segments: [Segment(side: .left, start: date, end: date.addingTimeInterval(60))])
    }

    private func testFile() -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("tracker.json")
    }
}
