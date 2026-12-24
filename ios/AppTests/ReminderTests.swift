import UserNotifications
import XCTest
@testable import MilkTap

final class ReminderTests: XCTestCase {
    func testAbsoluteNonRepeatingRequestHasSoundAndStableID() throws {
        let due = Date().addingTimeInterval(600)
        let request = LocalReminders.request(for: due)
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertFalse(trigger.repeats)
        XCTAssertNotNil(request.content.sound)
        let actual = try XCTUnwrap(trigger.nextTriggerDate())
        XCTAssertEqual(actual.timeIntervalSince1970, ceil(due.timeIntervalSince1970), accuracy: 0.01)
        XCTAssertEqual(request.identifier, LocalReminders.request(for: due.addingTimeInterval(200)).identifier)
    }

    func testLabNotificationsDoNotReuseOfflineDeliveryIdentifiers() {
        XCTAssertEqual(LocalReminders.identifier(forLab: false), "milk-tap.next-feed")
        XCTAssertNotEqual(LocalReminders.identifier, LocalReminders.otherIdentifier)
        XCTAssertEqual(LocalReminders.identifier, LocalReminders.identifier(forLab: SharedTracker.isCloudLab))
        XCTAssertEqual(LocalReminders.otherIdentifier, LocalReminders.identifier(forLab: !SharedTracker.isCloudLab))
        let request = LocalReminders.request(for: Date().addingTimeInterval(100))
        XCTAssertEqual(request.identifier, LocalReminders.identifier)
        XCTAssertTrue(request.content.userInfo.isEmpty)
    }

    func testSampleRemindersOnlyPreviewAndNeverAffectPersonalDelivery() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TrackerStore(fileURL: directory.appendingPathComponent(SampleClock.fileName), samples: true)
        let state = try store.update {
            var options = $0.settings
            options.remindersEnabled = true
            options.anchor = .start
            options.intervalMinutes = 180
            try $0.apply(.settings(options))
            try $0.apply(.start(.left))
            let first = try XCTUnwrap($0.active?.revision)
            try $0.apply(.switchSide(first))
            let next = try XCTUnwrap($0.active?.revision)
            try $0.apply(.stop(next))
        }
        XCTAssertEqual(state.sampleReminder.map(SampleClock.format), "05:00")
        let delivery = InterruptingDelivery(store: store)
        let scheduler = ReminderScheduler(delivery: delivery)
        try await scheduler.reconcile(store)
        let changed = try store.update {
            var options = $0.settings
            options.anchor = .end
            try $0.apply(.settings(options))
        }
        XCTAssertEqual(changed.sampleReminder.map(SampleClock.format), "05:25")
        try await scheduler.reconcile(store)
        let calls = await delivery.dates
        XCTAssertTrue(calls.isEmpty)
    }

    func testWidgetStartDuringSchedulingCancelsStaleRequest() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TrackerStore(fileURL: directory.appendingPathComponent("tracker.json"))
        let start = Date().addingTimeInterval(-1200)
        let feed = Feed(segments: [Segment(side: .left, start: start, end: start.addingTimeInterval(600))])
        try store.update {
            try $0.apply(.save(feed))
            try $0.apply(.settings(Preferences(remindersEnabled: true)))
        }
        let delivery = InterruptingDelivery(store: store)
        let scheduler = ReminderScheduler(delivery: delivery)
        try await scheduler.reconcile(store)
        let deliveries = await delivery.dates
        XCTAssertEqual(deliveries, [start.addingTimeInterval(10800), nil])
        XCTAssertEqual(try store.read().active?.side, .right)
    }

    func testSharedUpdatesRespectLocalReminderAndCancelOnRevoke() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TrackerStore(fileURL: directory.appendingPathComponent("tracker.json"))
        let owner = SyncBinding(accountID: "a", zoneName: SyncBinding.personalZone, ownerName: "a", shared: false)
        let guest = SyncBinding(accountID: "b", zoneName: SyncBinding.personalZone, ownerName: "a", shared: true)
        let delivery = RecordingDelivery()
        let scheduler = ReminderScheduler(delivery: delivery)
        let start = Date().addingTimeInterval(-7200)
        let end = start.addingTimeInterval(1500)
        var source = TrackerState()
        try source.connect(owner, includeLocal: true)
        try source.apply(.save(Feed(segments: [Segment(side: .left, start: start, end: end)])))
        XCTAssertNil(source.nextReminder())
        let received = try store.update {
            try $0.connect(guest, includeLocal: false)
            $0.choosePrivacy(true)
            var options = $0.settings
            options.remindersEnabled = true
            options.intervalMinutes = 180
            try $0.apply(.settings(options))
            try $0.merge(source.pendingChanges, for: guest)
        }
        try await scheduler.reconcile(store)
        XCTAssertEqual(FeedSurface(received).reminder, start.addingTimeInterval(10800))
        let changed = try store.update {
            var options = $0.settings
            options.anchor = .end
            try $0.apply(.settings(options))
        }
        try await scheduler.reconcile(store)
        XCTAssertEqual(FeedSurface(changed).start, start)
        XCTAssertEqual(FeedSurface(changed).reminder, end.addingTimeInterval(10800))

        try source.apply(.start(.right), now: start.addingTimeInterval(7100))
        try store.update { try $0.merge(source.pendingChanges, for: guest) }
        try await scheduler.reconcile(store)
        try source.apply(.discard(XCTUnwrap(source.active?.revision)))
        try store.update { try $0.merge(source.pendingChanges, for: guest) }
        try await scheduler.reconcile(store)
        try store.update { $0.disconnect() }
        try await scheduler.reconcile(store)
        let calls = await delivery.dates
        XCTAssertEqual(calls, [start.addingTimeInterval(10800), end.addingTimeInterval(10800),
                               nil, end.addingTimeInterval(10800), nil])
    }
}

private actor RecordingDelivery: ReminderDelivery {
    private(set) var dates: [Date?] = []
    func replace(with due: Date?) async throws { dates.append(due) }
}

private actor InterruptingDelivery: ReminderDelivery {
    let store: TrackerStore
    private(set) var dates: [Date?] = []

    init(store: TrackerStore) { self.store = store }

    func replace(with due: Date?) async throws {
        dates.append(due)
        if dates.count == 1 {
            try store.update { try $0.apply(.start(.right)) }
        }
    }
}
