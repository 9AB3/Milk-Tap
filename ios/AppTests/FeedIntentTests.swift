import AppIntents
import XCTest
@testable import MilkTap

final class FeedIntentTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: TrackerStore { TrackerStore(fileURL: directory.appendingPathComponent("tracker.json")) }
    private let start = Date(timeIntervalSince1970: 1_735_697_400)

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testPairedWidgetsAndLiveActivityUseFirstStartThroughSwitchAndStop() throws {
        XCTAssertEqual(SharedTracker.widgetKind, "MilkTapTracker")
        let leftPanel = FeedSurface(try store.read())
        let rightPanel = FeedSurface(try store.read())
        XCTAssertEqual(leftPanel.leftButton, .left)
        XCTAssertEqual(rightPanel.rightButton, .right)
        let leftStart = leftPanel.intent(.left)
        let rightStart = rightPanel.intent(.right)
        XCTAssertNotNil(try leftStart.apply(to: store, at: start))
        XCTAssertNil(try rightStart.apply(to: store, at: start.addingTimeInterval(1)))

        let first = FeedSurface(try store.read())
        XCTAssertEqual(first.leftButton, .change)
        XCTAssertEqual(first.rightButton, .stop)
        XCTAssertEqual(first.start, start)
        let change = first.intent(.change)
        let stopOnLeft = first.intent(.stop)
        XCTAssertNotNil(try change.apply(to: store, at: start.addingTimeInterval(480)))
        XCTAssertNil(try change.apply(to: store, at: start.addingTimeInterval(481)))
        XCTAssertNil(try stopOnLeft.apply(to: store, at: start.addingTimeInterval(482)))

        let live = try XCTUnwrap(FeedSurface(store.read()).current)
        XCTAssertEqual(live.start, start)
        XCTAssertEqual(live.side, .right)
        XCTAssertEqual(live.otherSideSeconds, 480)
        let stop = FeedIntent(.stop, revision: live.revision, fromActivity: true)
        XCTAssertNotNil(try stop.apply(to: store, at: start.addingTimeInterval(900)))
        XCTAssertNil(try stop.apply(to: store, at: start.addingTimeInterval(901)))
        // A delayed start from *before* the completed session must be inert.
        XCTAssertNil(try rightStart.apply(to: store, at: start.addingTimeInterval(902)))
        let state = try store.read()
        XCTAssertNil(state.active)
        XCTAssertEqual(state.feeds.count, 1)
        let feed = try XCTUnwrap(state.feeds.first)
        XCTAssertEqual(feed.duration(on: .left), 480)
        XCTAssertEqual(feed.duration(on: .right), 420)
        XCTAssertEqual(feed.elapsed(sinceStartAt: start.addingTimeInterval(7200)), 7200)
        let compact = FeedSurface(state)
        XCTAssertEqual(compact.start, start)
        XCTAssertEqual(compact.side, .right)
        XCTAssertEqual(compact.last?.duration, 900)
        XCTAssertEqual(compact.last?.left, 480)
        XCTAssertEqual(compact.last?.right, 420)
        XCTAssertFalse(compact.running)
    }

    func testControlCentreStateAndDelayedStopAgainstDifferentFeed() throws {
        let idle = FeedSurface(try store.read())
        XCTAssertTrue(idle.allows(.right))
        XCTAssertTrue(idle.allows(.left))
        XCTAssertFalse(idle.allows(.change))
        XCTAssertFalse(idle.allows(.stop))
        try idle.intent(.right).apply(to: store, at: start)
        let running = FeedSurface(try store.read())
        XCTAssertFalse(running.allows(.right))
        XCTAssertFalse(running.allows(.left))
        XCTAssertTrue(running.allows(.change))
        XCTAssertTrue(running.allows(.stop))
        let stop = running.intent(.stop)
        try stop.apply(to: store, at: start.addingTimeInterval(20))
        let next = FeedSurface(try store.read())
        try next.intent(.left).apply(to: store, at: start.addingTimeInterval(200))
        XCTAssertNil(try stop.apply(to: store, at: start.addingTimeInterval(202)))
        XCTAssertNil(try running.intent(.change).apply(to: store, at: start.addingTimeInterval(203)))
        XCTAssertEqual(try store.read().active?.side, .left)
        XCTAssertEqual(try store.read().feeds.count, 1)
    }

    func testNoDetailsInHiddenProjectionAndNoStartsAcrossStorageScopes() throws {
        var state = TrackerState()
        let intent = FeedIntent(.left, revision: state.contentRevision, lab: !SharedTracker.isCloudLab)
        XCTAssertNil(try intent.apply(to: store, at: start))
        XCTAssertNil(try store.read().active)
        var settings = state.settings
        settings.showLastOnWidget = false
        try state.apply(.settings(settings))
        try state.apply(.start(.left), now: start)
        let revision = try XCTUnwrap(state.active?.revision)
        try state.apply(.stop(revision), now: start.addingTimeInterval(60))
        XCTAssertNil(FeedSurface(state).side)
        XCTAssertNil(FeedSurface(state).start)
    }

    func testCrossDeviceWidgetCommandsRefreshBothPanelsAndPreservePrivacy() throws {
        let owner = store
        let partner = TrackerStore(fileURL: directory.appendingPathComponent("partner.json"))
        let personal = SyncBinding(accountID: "a", zoneName: SyncBinding.personalZone, ownerName: "a", shared: false)
        let invitation = SyncBinding(accountID: "b", zoneName: SyncBinding.personalZone, ownerName: "a", shared: true)
        try owner.update { try $0.connect(personal, includeLocal: true) }
        try partner.update { try $0.connect(invitation, includeLocal: false) }
        XCTAssertFalse(FeedSurface(try owner.read()).available)
        try owner.update { $0.choosePrivacy(true) }
        let startButton = FeedSurface(try owner.read()).intent(.left)
        try startButton.apply(to: owner, at: start)
        let started = try owner.read().pendingChanges
        try partner.update { try $0.merge(started, for: invitation) }
        let hidden = FeedSurface(try partner.read())
        XCTAssertFalse(hidden.available)
        XCTAssertFalse(hidden.running)
        XCTAssertFalse(hidden.allows(.stop))
        XCTAssertNil(hidden.start)
        XCTAssertNil(hidden.side)
        try partner.update { $0.choosePrivacy(true) }
        let partnerPanel = FeedSurface(try partner.read())
        XCTAssertEqual(partnerPanel.start, start)
        XCTAssertEqual(partnerPanel.side, .left)
        let staleStop = FeedSurface(try owner.read()).intent(.stop)
        try partnerPanel.intent(.change).apply(to: partner, at: start.addingTimeInterval(600))
        let switched = try partner.read().pendingChanges
        try owner.update { try $0.merge(switched, for: personal) }
        XCTAssertNil(try staleStop.apply(to: owner, at: start.addingTimeInterval(605)))
        let ownerPanel = FeedSurface(try owner.read())
        XCTAssertEqual(ownerPanel.start, start)
        XCTAssertEqual(ownerPanel.side, .right)
        try ownerPanel.intent(.stop).apply(to: owner, at: start.addingTimeInterval(1200))
        let completed = try owner.read().pendingChanges
        try partner.update { try $0.merge(completed, for: invitation) }
        let partnerResult = FeedSurface(try partner.read())
        XCTAssertFalse(partnerResult.running)
        XCTAssertEqual(partnerResult.start, start)
        XCTAssertEqual(partnerResult.side, .right)
        XCTAssertEqual(try partner.read().feeds, try owner.read().feeds)
        let delayedStart = partnerResult.intent(.right)
        try partner.update { $0.disconnect() }
        XCTAssertNil(try delayedStart.apply(to: partner, at: start.addingTimeInterval(1250)))
        XCTAssertNil(FeedSurface(try partner.read()).side)
        XCTAssertNil(FeedSurface(try partner.read()).start)
    }

    func testReminderProjectionIsLocalPrivateAndExpires() throws {
        var state = TrackerState()
        var settings = state.settings
        settings.remindersEnabled = true
        try state.apply(.settings(settings))
        try state.apply(.start(.left), now: start)
        let completed = start.addingTimeInterval(600)
        try state.apply(.stop(XCTUnwrap(state.active?.revision)), now: completed)
        let due = start.addingTimeInterval(3 * 3600)
        XCTAssertEqual(FeedSurface(state, now: completed).reminder, due)
        XCTAssertNil(FeedSurface(state, now: due).reminder)
        state.choosePrivacy(false)
        XCTAssertNil(FeedSurface(state, now: completed).reminder)
        state.choosePrivacy(true)
        try state.apply(.start(.right), now: completed)
        XCTAssertNil(FeedSurface(state, now: completed).reminder)
    }

    func testDeletingLatestRestoresPreviousStartInBothPanels() throws {
        var state = TrackerState()
        let first = Feed(segments: [.init(side: .left, start: start, end: start.addingTimeInterval(1800))])
        let later = Feed(segments: [.init(side: .right, start: start.addingTimeInterval(10800),
                                         end: start.addingTimeInterval(12000))])
        try state.apply(.save(later))
        try state.apply(.save(first))
        XCTAssertEqual(FeedSurface(state).start, later.start)
        XCTAssertEqual(FeedSurface(state).side, .right)
        try state.apply(.delete(later.id))
        XCTAssertEqual(FeedSurface(state).start, first.start)
        XCTAssertEqual(FeedSurface(state).side, .left)
    }
}

extension FeedIntentTests {
    func testPauseAndResumeTravelBetweenWidgetAndLiveActivity() throws {
        let idle = FeedSurface(try store.read())
        XCTAssertNotNil(try idle.intent(.right).apply(to: store, at: start))
        let running = FeedSurface(try store.read())
        let pause = FeedIntent(.pause, revision: running.revision, fromActivity: true)
        let frozenAt = start.addingTimeInterval(60)
        XCTAssertNotNil(try pause.apply(to: store, at: frozenAt))
        XCTAssertNil(try pause.apply(to: store, at: frozenAt))
        let frozen = FeedSurface(try store.read())
        XCTAssertEqual(frozen.current?.pausedAt, frozenAt)
        XCTAssertEqual(frozen.leftButton, .resume)
        XCTAssertFalse(frozen.allows(.change))
        XCTAssertNil(try frozen.intent(.change).apply(to: store, at: frozenAt))
        XCTAssertNil(try running.intent(.stop).apply(to: store, at: frozenAt))
        let resume = frozen.intent(.resume)
        XCTAssertNotNil(try resume.apply(to: store, at: start.addingTimeInterval(180)))
        XCTAssertNil(try resume.apply(to: store, at: start.addingTimeInterval(181)))
        let resumed = FeedSurface(try store.read())
        XCTAssertEqual(resumed.current?.start, start)
        XCTAssertEqual(resumed.current?.clockStart, start.addingTimeInterval(120))
        XCTAssertNil(resumed.current?.pausedAt)
        XCTAssertNotNil(try resumed.intent(.stop).apply(to: store, at: start.addingTimeInterval(240)))
        XCTAssertEqual(try store.read().feeds.first?.duration, 120)
    }
}
