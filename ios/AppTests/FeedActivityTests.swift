import XCTest
@testable import MilkTap

final class FeedActivityTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: TrackerStore { TrackerStore(fileURL: directory.appendingPathComponent("tracker.json")) }
    private let start = Date(timeIntervalSince1970: 1_735_697_400)

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testStartSwitchReopenAndStopKeepOneActivityUntilCompletion() async throws {
        let driver = RecordingActivities()
        let manager = FeedActivities(driver: driver)
        let original = try begin()
        async let first: Void = manager.reconcile(store, starting: original.id)
        async let duplicate: Void = manager.reconcile(store, starting: original.id)
        _ = await (first, duplicate)
        let initial = await driver.existing()
        XCTAssertEqual(initial.count, 1)
        let initialID = try XCTUnwrap(initial.first?.id)

        // Incoming switches reuse the same activity, even across relaunches.
        let resumed = FeedActivities(driver: driver)
        let right = try store.update {
            try $0.apply(.switchSide(original.revision), now: start.addingTimeInterval(600))
        }
        await resumed.reconcile(store)
        let second = await driver.existing()
        XCTAssertEqual(second.first?.id, initialID)
        XCTAssertEqual(second.first?.state.side, .right)
        XCTAssertEqual(second.first?.state.start, start)
        let rightRevision = try XCTUnwrap(right.active?.revision)
        let left = try store.update {
            try $0.apply(.switchSide(rightRevision), now: start.addingTimeInterval(1200))
        }
        await resumed.reconcile(store)
        let third = await driver.existing()
        XCTAssertEqual(third.first?.id, initialID)
        XCTAssertEqual(third.first?.state.start, start)
        XCTAssertEqual(third.first?.state.otherSideSeconds, 600)
        XCTAssertEqual(third.first?.state.sideTimerStart, start.addingTimeInterval(600))
        let revision = try XCTUnwrap(left.active?.revision)
        try store.update { try $0.apply(.stop(revision), now: start.addingTimeInterval(1500)) }
        await resumed.reconcile(store)
        await resumed.reconcile(store, starting: original.id)
        let finished = await driver.existing()
        XCTAssertTrue(finished.isEmpty)
        XCTAssertEqual(try store.read().feeds.first?.duration, 1500)
    }

    func testRemoteStartRequiresLocalActivationAndDismissalIsRespected() async throws {
        let driver = RecordingActivities()
        let manager = FeedActivities(driver: driver)
        let feed = try begin()
        await manager.reconcile(store)
        let remote = await driver.existing()
        XCTAssertTrue(remote.isEmpty)
        await manager.reconcile(store, starting: feed.id)
        let requested = await driver.existing()
        let activity = try XCTUnwrap(requested.first)
        await driver.end(activity.id)
        await manager.reconcile(store)
        let dismissed = await driver.existing()
        XCTAssertTrue(dismissed.isEmpty)
        await manager.reconcile(store, starting: feed.id)
        try store.update { try $0.apply(.discard(feed.revision)) }
        await manager.reconcile(store)
        let discarded = await driver.existing()
        XCTAssertTrue(discarded.isEmpty)
        XCTAssertTrue(try store.read().feeds.isEmpty)
    }

    func testPermissionDeniedAndSettingsChangesNeverInterruptFeed() async throws {
        let driver = RecordingActivities()
        let manager = FeedActivities(driver: driver)
        let feed = try begin()
        await driver.setAllowed(false)
        await manager.reconcile(store, starting: feed.id)
        let denied = await driver.existing()
        XCTAssertTrue(denied.isEmpty)
        await driver.setAllowed(true)
        await manager.reconcile(store, starting: feed.id)
        try store.update {
            var preferences = $0.settings
            preferences.liveActivities = false
            try $0.apply(.settings(preferences))
        }
        await manager.reconcile(store, starting: feed.id)
        let off = await driver.existing()
        XCTAssertTrue(off.isEmpty)
        XCTAssertEqual(try store.read().active, feed)
    }

    func testActivityFromDifferentBuildIsRemovedBeforeLocalActivation() async throws {
        let driver = RecordingActivities()
        let manager = FeedActivities(driver: driver)
        let feed = try begin()
        let revision = try store.read().contentRevision
        await driver.begin(FeedAttributes(feedID: feed.id, lab: !SharedTracker.isCloudLab),
                           state: FeedAttributes.ContentState(feed, revision: revision))
        await manager.reconcile(store)
        let foreign = await driver.existing()
        XCTAssertTrue(foreign.isEmpty)
        await manager.reconcile(store, starting: feed.id)
        let current = await driver.existing()
        XCTAssertEqual(current.first?.attributes.lab, SharedTracker.isCloudLab)
    }

    func testJoiningAndRevocationRequireLocalPermissionAndDismissRemoteTimer() async throws {
        let driver = RecordingActivities()
        let manager = FeedActivities(driver: driver)
        let source = SyncBinding(accountID: "owner", zoneName: SyncBinding.personalZone,
                                 ownerName: "owner", shared: false)
        let guest = SyncBinding(accountID: "guest", zoneName: SyncBinding.personalZone,
                                ownerName: "owner", shared: true)
        var remote = TrackerState()
        try remote.connect(source, includeLocal: true)
        try remote.apply(.start(.left), now: start)
        let feed = try XCTUnwrap(remote.active)
        try store.update {
            try $0.connect(guest, includeLocal: false)
            try $0.merge(remote.pendingChanges, for: guest)
        }
        await manager.reconcile(store, starting: feed.id)
        let denied = await driver.existing()
        XCTAssertTrue(denied.isEmpty)

        try store.update { $0.choosePrivacy(true) }
        await manager.reconcile(store)
        let beforeRequest = await driver.existing()
        XCTAssertTrue(beforeRequest.isEmpty)
        await manager.reconcile(store, starting: feed.id)
        let running = await driver.existing()
        XCTAssertEqual(running.first?.state.start, start)
        try remote.apply(.switchSide(feed.revision), now: start.addingTimeInterval(600))
        let switched = try store.update { try $0.merge(remote.pendingChanges, for: guest) }
        await manager.reconcile(store)
        let updated = await driver.existing()
        XCTAssertEqual(updated.first?.id, running.first?.id)
        XCTAssertEqual(updated.first?.state.revision, switched.contentRevision)
        XCTAssertEqual(updated.first?.state.side, .right)
        XCTAssertEqual(updated.first?.state.start, start)
        try store.update { $0.disconnect() }
        await manager.reconcile(store)
        let ended = await driver.existing()
        XCTAssertTrue(ended.isEmpty)
    }

    private func begin() throws -> ActiveFeed {
        let state = try store.update {
            var preferences = $0.settings
            preferences.liveActivities = true
            try $0.apply(.settings(preferences))
            try $0.apply(.start(.left), now: start)
        }
        return try XCTUnwrap(state.active)
    }
}

private actor RecordingActivities: FeedActivityDriver {
    private var handles: [FeedActivityHandle] = []
    private var allowed = true
    func setAllowed(_ enabled: Bool) { allowed = enabled }
    func enabled() -> Bool { allowed }
    func existing() -> [FeedActivityHandle] { handles }
    func begin(_ attributes: FeedAttributes, state: FeedAttributes.ContentState) {
        handles.append(FeedActivityHandle(id: UUID().uuidString, attributes: attributes, state: state))
    }
    func update(_ id: String, state: FeedAttributes.ContentState) {
        if let index = handles.firstIndex(where: { $0.id == id }) {
            handles[index] = FeedActivityHandle(id: id, attributes: handles[index].attributes, state: state)
        }
    }
    func end(_ id: String) { handles.removeAll { $0.id == id } }
}
