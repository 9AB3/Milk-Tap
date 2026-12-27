import AppIntents
import XCTest
@testable import MilkTap

final class SampleSurfaceTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let owner = SyncBinding(accountID: "owner", zoneName: SampleClock.zoneName,
                                    ownerName: "owner", shared: false)
    private let guest = SyncBinding(accountID: "guest", zoneName: SampleClock.zoneName,
                                    ownerName: "owner", shared: true)

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func device(_ binding: SyncBinding) throws -> TrackerStore {
        let url = directory.appendingPathComponent(binding.accountID).appendingPathComponent(SampleClock.fileName)
        let store = TrackerStore(fileURL: url, samples: true)
        try store.update { try $0.connect(binding, includeLocal: false) }
        return store
    }

    private func control(_ command: FeedCommand, on store: TrackerStore,
                         activity: Bool = false) throws -> SampleFeedIntent {
        let surface = try XCTUnwrap(SampleSurface(store.read()))
        return SampleFeedIntent(command, step: surface.step, fromActivity: activity)
    }

    func testNoSampleDetailsOrControlsWithoutLocalPermissionAndConnection() throws {
        var unbound = TrackerState(samples: true)
        unbound.choosePrivacy(true)
        XCTAssertNil(SampleSurface(unbound))
        let a = try device(owner)
        XCTAssertNil(SampleSurface(try a.read()))
        try a.update { $0.choosePrivacy(true) }
        let start = try control(.left, on: a)
        XCTAssertTrue(try start.apply(to: a))
        let stop = try control(.stop, on: a)
        try a.update { $0.choosePrivacy(false) }
        XCTAssertNil(SampleSurface(try a.read()))
        XCTAssertFalse(try stop.apply(to: a))
        XCTAssertNotNil(try a.read().active)
        try a.update { $0.choosePrivacy(true) }
        let delayed = try control(.change, on: a)
        try a.update { $0.disconnect() }
        XCTAssertNil(SampleSurface(try a.read()))
        XCTAssertFalse(try delayed.apply(to: a))
    }

    func testPersonalAndSampleButtonsCannotCrossStoreBoundaries() throws {
        let personal = TrackerStore(fileURL: directory.appendingPathComponent("tracker.json"))
        let a = try device(owner)
        try a.update { $0.choosePrivacy(true) }
        let idle = try a.read()
        XCTAssertNil(try FeedIntent(.left, revision: idle.contentRevision).apply(to: a, at: .now))
        XCTAssertEqual(try a.read(), idle)
        let start = try control(.right, on: a)
        XCTAssertFalse(try start.apply(to: personal))
        XCTAssertTrue(try start.apply(to: a))
        let ordinary = try personal.update { try $0.apply(.start(.left)) }
        XCTAssertNil(SampleSurface(ordinary))
        let personalRevision = try XCTUnwrap(ordinary.active?.revision)
        let mismatched = SampleFeedIntent(.stop, step: personalRevision.uuidString)
        XCTAssertFalse(try mismatched.apply(to: personal))
        XCTAssertFalse(try mismatched.apply(to: a))
        XCTAssertEqual(try personal.read(), ordinary)
        let sample = try a.read()
        XCTAssertNotNil(sample.active)
        let wrongSurface = FeedSurface(sample)
        XCTAssertNil(wrongSurface.side)
        XCTAssertNil(wrongSurface.start)
        XCTAssertNil(wrongSurface.reminder)
        XCTAssertFalse(wrongSurface.allows(.left))
        let sampleRevision = try XCTUnwrap(sample.active?.revision)
        XCTAssertNil(try FeedIntent(.stop, revision: sampleRevision).apply(to: a, at: .now))
        XCTAssertEqual(try a.read(), sample)
    }

    func testWidgetHandoverAcrossTwoSampleStoresUsesSharedClockAndStaleGuards() throws {
        let a = try device(owner)
        let b = try device(guest)
        try a.update { $0.choosePrivacy(true) }
        let start = try control(.left, on: a)
        XCTAssertTrue(try start.apply(to: a))
        let obsolete = try control(.stop, on: a)
        let initial = try a.read().pendingChanges
        try b.update { try $0.merge(initial, for: guest) }
        XCTAssertNil(SampleSurface(try b.read()))
        try b.update { $0.choosePrivacy(true) }
        let onA = try XCTUnwrap(SampleSurface(a.read())?.current)
        let onB = try XCTUnwrap(SampleSurface(b.read())?.current)
        XCTAssertEqual(onA.start, onB.start)
        XCTAssertEqual(onB.side, .left)
        let change = try control(.change, on: b)
        XCTAssertTrue(try change.apply(to: b))
        XCTAssertFalse(try change.apply(to: b))
        let updates = try b.read().pendingChanges
        try a.update { try $0.merge(updates, for: owner) }
        XCTAssertFalse(try obsolete.apply(to: a))
        let right = try XCTUnwrap(SampleSurface(a.read())?.current)
        XCTAssertEqual(right.side, .right)
        XCTAssertEqual(right.otherSeconds, 600)
        XCTAssertEqual(right.start, try b.read().sampleTimerStart)
        let stop = try control(.stop, on: a)
        XCTAssertTrue(try stop.apply(to: a))
        XCTAssertFalse(try stop.apply(to: a))
        XCTAssertFalse(try start.apply(to: a))
        let completed = try a.read().pendingChanges
        try b.update { try $0.merge(completed, for: guest) }
        for phone in [a, b] {
            let state = try phone.read()
            XCTAssertEqual(state.feeds.count, 1)
            let feed = try XCTUnwrap(state.feeds.first)
            XCTAssertEqual(SampleClock.format(feed.start), "02:00")
            XCTAssertEqual(SampleClock.format(feed.end), "02:25")
            XCTAssertEqual(feed.duration(on: .left), 600)
            XCTAssertEqual(feed.duration(on: .right), 900)
            let surface = try XCTUnwrap(SampleSurface(state))
            XCTAssertNil(surface.current)
            XCTAssertEqual(surface.lastSide, .right)
            XCTAssertEqual(surface.elapsed, 7200)
        }
    }

    func testSampleActivityRequiresExplicitStartAndFollowsPartnerChanges() throws {
        let a = try device(owner)
        let b = try device(guest)
        try a.update { $0.choosePrivacy(true) }
        try b.update { $0.choosePrivacy(true) }
        try control(.left, on: a).apply(to: a)
        let rows = try a.read().pendingChanges
        try b.update { try $0.merge(rows, for: guest) }
        let initial = try b.read()
        let id = try XCTUnwrap(initial.active?.id)
        XCTAssertFalse(initial.settings.liveActivities)
        XCTAssertNil(SampleActivityPlan(state: initial, enabled: true, starting: id, visible: [:]).change)
        let optedIn = try b.update {
            var settings = $0.settings
            settings.liveActivities = true
            try $0.apply(.settings(settings))
        }
        XCTAssertNil(SampleActivityPlan(state: optedIn, enabled: true, starting: nil, visible: [:]).change)
        let content = try XCTUnwrap(SampleSurface(optedIn)?.current)
        XCTAssertEqual(SampleActivityPlan(state: optedIn, enabled: true, starting: id, visible: [:]).change,
                       .begin(id, content))
        let visible = ["sample": id]
        try control(.change, on: a).apply(to: a)
        let switched = try a.read().pendingChanges
        let changed = try b.update { try $0.merge(switched, for: guest) }
        let next = try XCTUnwrap(SampleSurface(changed)?.current)
        XCTAssertEqual(SampleActivityPlan(state: changed, enabled: true, starting: nil, visible: visible).change,
                       .update("sample", next))
        let stop = try control(.stop, on: b, activity: true)
        XCTAssertTrue(try stop.apply(to: b))
        let ended = SampleActivityPlan(state: try b.read(), enabled: true, starting: id, visible: visible)
        XCTAssertEqual(ended.ending, ["sample"])
        XCTAssertNil(ended.change)
    }
}
