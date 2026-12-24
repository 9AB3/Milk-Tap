import AppIntents
import XCTest
@testable import MilkTap

/// Two independent App Group files with the same real-history zone.
/// Transport is simulated by exchanging only the durable pending records.
final class FeedWidgetSharingTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let start = Date(timeIntervalSince1970: 1_735_718_400) // 08:00 UTC
    private let owner = SyncBinding(accountID: "a", zoneName: SyncBinding.personalZone,
                                    ownerName: "a", shared: false)
    private let guest = SyncBinding(accountID: "b", zoneName: SyncBinding.personalZone,
                                    ownerName: "a", shared: true)

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func phone(_ binding: SyncBinding) throws -> TrackerStore {
        let url = directory.appendingPathComponent(binding.accountID).appendingPathComponent("tracker.json")
        let store = TrackerStore(fileURL: url)
        try store.update {
            try $0.connect(binding, includeLocal: false)
            $0.choosePrivacy(true)
        }
        return store
    }

    private func send(_ source: TrackerStore, to target: TrackerStore) throws {
        let rows = try source.read().pendingChanges
        try target.update { try $0.merge(rows, for: XCTUnwrap($0.binding), lastPage: true) }
        try source.update { try $0.acknowledge(rows, for: XCTUnwrap($0.binding)) }
    }

    func testStartOnOnePhoneFinishOnTheOtherAndKeepPreviousDurationWhileRunning() throws {
        let a = try phone(owner)
        let b = try phone(guest)
        let stop = start.addingTimeInterval(25 * 60)
        let now = start.addingTimeInterval(2 * 3600)
        try FeedSurface(a.read()).intent(.left).apply(to: a, at: start)
        let oldStop = FeedSurface(try a.read()).intent(.stop)
        try send(a, to: b)
        let remote = FeedSurface(try b.read())
        XCTAssertEqual(remote.current?.start, start)
        XCTAssertEqual(remote.current?.side, .left)
        XCTAssertEqual(FeedSurface(try b.read(), now: start).counts?.rolling, 1)
        XCTAssertTrue(remote.allows(.stop))
        XCTAssertNotNil(try remote.intent(.stop).apply(to: b, at: stop))
        try send(b, to: a)
        XCTAssertNil(try oldStop.apply(to: a, at: now))
        let last = try XCTUnwrap(FeedSurface(a.read(), now: now).last)
        XCTAssertEqual(last, FeedSurface(try b.read(), now: now).last)
        XCTAssertEqual(now.timeIntervalSince(last.start), 7200)
        XCTAssertEqual(last.duration, 1500)
        XCTAssertEqual(last.side, .left)
        try FeedSurface(b.read()).intent(.right).apply(to: b, at: now)
        try send(b, to: a)
        for phone in [a, b] {
            let surface = FeedSurface(try phone.read(), now: now)
            XCTAssertEqual(surface.last, last)
            XCTAssertEqual(surface.current?.side, .right)
            XCTAssertEqual(surface.counts?.rolling, 2)
            XCTAssertEqual(surface.start, now)
            XCTAssertNil(surface.reminder)
        }
    }

    func testRemoteEditAndDeletionRefreshDurationAndInvalidateOldControls() throws {
        let a = try phone(owner)
        let b = try phone(guest)
        var feed = Feed(segments: [Segment(side: .left, start: start, end: start.addingTimeInterval(900))])
        try a.update { try $0.apply(.save(feed)) }
        try send(a, to: b)
        let old = FeedSurface(try a.read())
        XCTAssertEqual(old.last?.duration, 900)
        feed.segments.append(Segment(side: .right, start: feed.end, end: start.addingTimeInterval(1500)))
        try b.update { try $0.apply(.save(feed)) }
        try send(b, to: a)
        XCTAssertNil(try old.intent(.left).apply(to: a, at: start.addingTimeInterval(2000)))
        let updated = FeedSurface(try a.read())
        XCTAssertEqual(updated.last?.duration, 1500)
        XCTAssertEqual(updated.last?.right, 600)
        XCTAssertEqual(updated.side, .right)
        XCTAssertEqual(updated.start, start)
        XCTAssertEqual(FeedSurface(try a.read(), now: start).counts?.rolling, 1)
        try b.update { try $0.apply(.delete(feed.id)) }
        try send(b, to: a)
        let deleted = FeedSurface(try a.read())
        XCTAssertNil(deleted.last)
        XCTAssertNil(deleted.side)
        XCTAssertNil(deleted.start)
        XCTAssertEqual(FeedSurface(try a.read(), now: start).counts?.rolling, 0)
    }

    func testSharedPrivacyRemovesEveryDetailAndBlocksEvenFreshCommands() throws {
        let a = try phone(owner)
        let b = try phone(guest)
        try a.update {
            try $0.apply(.start(.right), now: start)
            try $0.apply(.stop(XCTUnwrap($0.active?.revision)), now: start.addingTimeInterval(900))
            try $0.apply(.start(.left), now: start.addingTimeInterval(3600))
        }
        try send(a, to: b)
        let now = start.addingTimeInterval(4000)
        for phone in [a, b] {
            let old = FeedSurface(try phone.read())
            let state = try phone.update { $0.choosePrivacy(false) }
            let hidden = FeedSurface(state)
            XCTAssertFalse(hidden.available)
            XCTAssertFalse(hidden.running)
            XCTAssertNil(hidden.current)
            XCTAssertNil(hidden.last)
            XCTAssertNil(hidden.counts)
            XCTAssertNil(hidden.reminder)
            XCTAssertNil(hidden.side)
            XCTAssertNil(hidden.start)
            for command in [FeedCommand.left, .right, .change, .stop] {
                XCTAssertFalse(hidden.allows(command))
                let tap = FeedIntent(command, revision: state.contentRevision)
                XCTAssertNil(try tap.apply(to: phone, at: now))
            }
            try phone.update { $0.choosePrivacy(true) }
            XCTAssertNil(try old.intent(.stop).apply(to: phone, at: now))
            XCTAssertTrue(FeedSurface(try phone.read()).running)
        }
    }

    func testRejoiningSameActiveFeedRejectsPreviousWidgetAndActivityActions() throws {
        let a = try phone(owner)
        let b = try phone(guest)
        let source = try a.update { try $0.apply(.start(.left), now: start) }
        try send(a, to: b)
        let old = FeedSurface(try b.read())
        let stop = FeedIntent(.stop, revision: old.revision, fromActivity: true)
        let disconnected = try b.update { $0.disconnect() }
        XCTAssertNil(FeedSurface(disconnected).current)
        try b.update {
            try $0.connect(guest, includeLocal: false)
            try $0.merge(source.pendingChanges, for: guest)
            $0.choosePrivacy(true)
        }
        XCTAssertEqual(try b.read().active, source.active)
        let now = start.addingTimeInterval(900)
        XCTAssertNil(try old.intent(.change).apply(to: b, at: now))
        XCTAssertNil(try stop.apply(to: b, at: now))

        let fresh = FeedSurface(try b.read())
        try b.update {
            var settings = $0.settings
            settings.liveActivities = false
            try $0.apply(.settings(settings))
        }
        let activityTap = FeedIntent(.stop, revision: fresh.revision, fromActivity: true)
        XCTAssertNil(try activityTap.apply(to: b, at: now))
        XCTAssertNotNil(try FeedSurface(b.read()).intent(.stop).apply(to: b, at: now))
        XCTAssertEqual(try b.read().feeds.count, 1)
    }
}
