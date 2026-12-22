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
