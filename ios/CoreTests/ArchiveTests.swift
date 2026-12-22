import Foundation
import XCTest
@testable import MilkCore

final class ArchiveTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 710_000_000.123456)
    private var now: Date { start.addingTimeInterval(7_200) }

    private func sample(_ offset: TimeInterval = 0) -> Feed {
        let first = start.addingTimeInterval(offset)
        let second = first.addingTimeInterval(480)
        return Feed(segments: [
            Segment(side: .left, start: first, end: second),
            Segment(side: .right, start: second, end: first.addingTimeInterval(900))
        ])
    }

    func testRestoreExactRecordsIdempotentlyAndKeepDevicePreferences() throws {
        let latest = sample()
        let earlier = sample(-7_200)
        let data = try FeedArchive.encode([earlier, latest])
        let records = try FeedArchive.decode(data, now: now)
        XCTAssertEqual(records, [earlier, latest])
        var state = TrackerState()
        var preferences = state.settings
        preferences.remindersEnabled = true
        preferences.intervalMinutes = 180
        try state.apply(.settings(preferences))
        XCTAssertEqual(try state.importFeeds(records, now: now), 2)
        XCTAssertEqual(state.feeds, [latest, earlier])
        XCTAssertEqual(state.settings, preferences)
        XCTAssertEqual(state.nextReminder(now: now), start.addingTimeInterval(10_800))
        let previous = state
        XCTAssertEqual(try state.importFeeds(records, now: now), 0)
        XCTAssertEqual(state, previous)
    }

    func testSkipDuplicatesWithoutOverwritingEditsOrRevivingDeletes() throws {
        var state = TrackerState()
        let first = sample()
        let second = sample(-3_600)
        let third = sample(-7_200)
        var edited = first
        edited.segments[1].end.addTimeInterval(10)
        try state.apply(.save(edited), now: now)
        try state.apply(.save(second), now: now)
        try state.apply(.delete(second.id), now: now)
        let copy = Feed(segments: third.segments)
        let archive = [first, second, third, copy, third]
        XCTAssertEqual(try state.newFeeds(in: archive, now: now), [third])
        XCTAssertEqual(try state.importFeeds(archive, now: now), 1)
        XCTAssertEqual(state.feeds, [edited, third])
    }

    func testImportPreservesActiveTimerAndRefusesItsIdentifier() throws {
        var state = TrackerState()
        try state.apply(.start(.left), now: now)
        let running = try XCTUnwrap(state.active)
        let manual = sample()
        let collision = Feed(id: running.id, segments: sample(-3_600).segments)
        XCTAssertEqual(try state.importFeeds([manual, collision], now: now), 1)
        XCTAssertEqual(state.feeds, [manual])
        XCTAssertEqual(state.active, running)
        XCTAssertNil(state.nextReminder(now: now))
    }

    func testMalformedFilesAndUnknownVersionsAreRejected() throws {
        let valid = try FeedArchive.encode([sample()])
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: valid) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["format", "version", "feeds"])
        object["version"] = 42
        XCTAssertThrowsError(try FeedArchive.decode(JSONSerialization.data(withJSONObject: object)))
        object["version"] = 1
        object["format"] = "Other"
        XCTAssertThrowsError(try FeedArchive.decode(JSONSerialization.data(withJSONObject: object)))
        XCTAssertThrowsError(try FeedArchive.decode(Data(valid.dropLast())))
        XCTAssertThrowsError(try FeedArchive.decode(Data(repeating: 0, count: FeedArchive.maxBytes + 1)))
        XCTAssertThrowsError(try FeedArchive.encode([]))
    }

    func testInvalidRecordAbortsEntireImport() throws {
        var state = TrackerState()
        try state.apply(.save(sample(-7_200)), now: now)
        let initial = state
        let valid = sample()
        var gap = sample(-3_600)
        gap.segments[1].start.addTimeInterval(1)
        let conflicting = Feed(id: valid.id, segments: sample(-2_000).segments)
        let future = sample(8_000)
        for bad in [gap, conflicting, future, Feed(segments: [])] {
            XCTAssertThrowsError(try state.importFeeds([valid, bad], now: now))
            XCTAssertEqual(state, initial)
        }
        XCTAssertThrowsError(try FeedArchive.decode(FeedArchive.encode([future]), now: now))
    }
}
