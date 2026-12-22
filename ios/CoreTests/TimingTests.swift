import Foundation
import XCTest
@testable import MilkCore

final class TimingTests: XCTestCase {
    private func instant(_ string: String) throws -> Date {
        try XCTUnwrap(ISO8601DateFormatter().date(from: string))
    }

    func testStartIsTheAnchorOnBothSidesAndIndependentOfReminderChoice() throws {
        var state = TrackerState()
        let start = try instant("2026-01-15T02:10:00Z")
        let end = try instant("2026-01-15T02:25:00Z")
        let now = try instant("2026-01-15T04:10:00Z")
        try state.apply(.start(.left), now: start)
        let original = try XCTUnwrap(state.active)
        try state.apply(.switchSide(original.revision), now: instant("2026-01-15T02:18:00Z"))
        let right = try XCTUnwrap(state.active)
        XCTAssertEqual(right.elapsed(at: end), 900)
        try state.apply(.stop(right.revision), now: end)
        let feed = try XCTUnwrap(state.feeds.first)
        XCTAssertEqual(feed.duration(on: .left), 480)
        XCTAssertEqual(feed.duration(on: .right), 420)
        XCTAssertEqual(feed.lastSide, .right)
        XCTAssertEqual(feed.elapsed(sinceStartAt: end), 900)
        let revision = state.contentRevision
        for anchor in ReminderAnchor.allCases {
            try state.apply(.settings(.init(remindersEnabled: true, anchor: anchor)))
            XCTAssertEqual(state.contentRevision, revision)
            XCTAssertEqual(state.feeds.first?.elapsed(sinceStartAt: now), 7200)
            let target = try instant(anchor == .start ? "2026-01-15T05:10:00Z" : "2026-01-15T05:25:00Z")
            XCTAssertEqual(state.nextReminder(now: now), target)
            XCTAssertNil(state.nextReminder(now: target))
        }
    }

    func testMultipleSwitchesAccumulateAndNegativeElapsedIsClamped() throws {
        var state = TrackerState()
        let start = try instant("2026-01-15T02:00:00Z")
        let before = start.addingTimeInterval(-10)
        try state.apply(.start(.left), now: start)
        XCTAssertEqual(state.active?.elapsed(at: before), 0)
        XCTAssertEqual(state.active?.duration(on: .left, at: before), 0)
        for offset in [600.0, 1200.0] {
            let revision = try XCTUnwrap(state.active?.revision)
            try state.apply(.switchSide(revision), now: start.addingTimeInterval(offset))
        }
        let left = try XCTUnwrap(state.active)
        let end = start.addingTimeInterval(1500)
        XCTAssertEqual(left.elapsed(at: end), 1500)
        XCTAssertEqual(left.duration(on: .left, at: end), 900)
        XCTAssertEqual(left.duration(on: .right, at: end), 600)
        XCTAssertEqual(left.timerStart(on: .left), end.addingTimeInterval(-900))
        try state.apply(.stop(left.revision), now: end)
        let feed = try XCTUnwrap(state.feeds.first)
        XCTAssertEqual(feed.lastSide, .left)
        XCTAssertEqual(feed.elapsed(sinceStartAt: before), 0)
        XCTAssertEqual(feed.elapsed(sinceStartAt: start.addingTimeInterval(7200)), 7200)
        XCTAssertEqual(feed.duration(on: .left), 900)
    }

    func testMidnightAndBothDSTTransitionsUseAbsoluteInstants() throws {
        for (begin, finish) in [
            ("2026-01-14T23:45:00Z", "2026-01-15T00:10:00Z"),
            ("2026-03-08T01:45:00-05:00", "2026-03-08T03:10:00-04:00"),
            ("2026-11-01T01:45:00-04:00", "2026-11-01T01:10:00-05:00")
        ] {
            let start = try instant(begin)
            let end = try instant(finish)
            let now = start.addingTimeInterval(7200)
            var tracker = TrackerState()
            try tracker.apply(.settings(.init(remindersEnabled: true)))
            try tracker.apply(.start(.left), now: start)
            let first = try XCTUnwrap(tracker.active)
            try tracker.apply(.switchSide(first.revision), now: start.addingTimeInterval(600))
            let second = try XCTUnwrap(tracker.active)
            try tracker.apply(.stop(second.revision), now: end)
            let feed = try XCTUnwrap(tracker.feeds.first)
            XCTAssertEqual(feed.duration, 1500)
            XCTAssertEqual(feed.duration(on: .left), 600)
            XCTAssertEqual(feed.duration(on: .right), 900)
            XCTAssertEqual(feed.elapsed(sinceStartAt: now), 7200)
            XCTAssertEqual(tracker.nextReminder(now: now), start.addingTimeInterval(10_800))
        }
    }

    func testChronologicalOrderCorrectsAfterDeleteEditAndMissedFeed() throws {
        let start = try instant("2026-07-01T02:00:00Z")
        let second = try instant("2026-07-01T05:00:00Z")
        let now = try instant("2026-07-01T06:00:00Z")
        let earlier = Feed(segments: [.init(side: .left, start: start, end: start.addingTimeInterval(1800))])
        var later = Feed(segments: [.init(side: .right, start: second, end: second.addingTimeInterval(1200))])
        var state = TrackerState()
        try state.apply(.settings(.init(remindersEnabled: true)))
        try state.apply(.save(later), now: now)
        try state.apply(.save(earlier), now: now)
        XCTAssertEqual(state.feeds, [later, earlier])
        XCTAssertEqual(later.interval(since: earlier), 10800)
        XCTAssertEqual(earlier.interval(since: later), 0)
        XCTAssertEqual(state.feeds.first?.elapsed(sinceStartAt: now), 3600)
        XCTAssertEqual(state.feeds.first?.duration, 1200)
        try state.apply(.delete(later.id), now: now)
        XCTAssertEqual(state.feeds.first?.lastSide, .left)
        XCTAssertEqual(state.feeds.first?.elapsed(sinceStartAt: now), 14400)
        XCTAssertNil(state.nextReminder(now: now))
        later.segments[0].start.addTimeInterval(-1800)
        try state.apply(.save(later), now: now)
        XCTAssertEqual(state.feeds.first?.elapsed(sinceStartAt: now), 5400)
        XCTAssertEqual(later.interval(since: earlier), 9000)
    }

    func testDuplicateWidgetStartsCanUsePersistentContentRevision() throws {
        var state = TrackerState()
        let empty = state.contentRevision
        XCTAssertEqual(empty, TrackerState().contentRevision)
        let start = try instant("2026-07-01T02:00:00Z")
        try state.apply(.start(.left), now: start)
        let running = state.contentRevision
        XCTAssertNotEqual(running, empty)
        try state.apply(.stop(XCTUnwrap(state.active?.revision)), now: start.addingTimeInterval(600))
        XCTAssertNotEqual(state.contentRevision, empty)
        XCTAssertNotEqual(state.contentRevision, running)
        let stored = try JSONDecoder().decode(TrackerState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(stored.contentRevision, state.contentRevision)
    }
}
