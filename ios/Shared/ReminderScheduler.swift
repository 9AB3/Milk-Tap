import Foundation
import UserNotifications

extension Date {
    var notificationInstant: Date {
        Date(timeIntervalSince1970: ceil(timeIntervalSince1970))
    }
}

protocol ReminderDelivery: Sendable {
    func replace(with due: Date?) async throws
}

struct LocalReminders: ReminderDelivery {
    // Keep the original identifier for users upgrading the offline tracker.
    // Both signed variants use the same bundle ID and notification centre.
    static func identifier(forLab lab: Bool) -> String {
        lab ? "milk-tap.fictional-lab.next-feed" : "milk-tap.next-feed"
    }

    static let identifier = identifier(forLab: SharedTracker.isCloudLab)
    static let otherIdentifier = identifier(forLab: !SharedTracker.isCloudLab)

    static func request(for due: Date) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = SharedTracker.isCloudLab ? "Milk Tap · Test" : "Milk Tap"
        content.body = "It’s time for your reminder."
        content.sound = .default
        // Use an absolute instant. A change of time zone must not shift the
        // interval that the user selected. Round up to the next whole second.
        let instant = due.notificationInstant
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = calendar.dateComponents(in: calendar.timeZone, from: instant)
        var triggerDate = DateComponents()
        triggerDate.calendar = calendar
        triggerDate.timeZone = calendar.timeZone
        triggerDate.year = parts.year
        triggerDate.month = parts.month
        triggerDate.day = parts.day
        triggerDate.hour = parts.hour
        triggerDate.minute = parts.minute
        triggerDate.second = parts.second
        let trigger = UNCalendarNotificationTrigger(dateMatching: triggerDate, repeats: false)
        return UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
    }

    func replace(with due: Date?) async throws {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.otherIdentifier])
        center.removeDeliveredNotifications(withIdentifiers: [Self.otherIdentifier])
        guard let due, due > Date() else {
            center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])
            return
        }
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional || status == .ephemeral else {
            center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])
            return
        }
        // Adding with the same identifier replaces the old request atomically.
        // Cancel even the old one if replacement fails.
        do {
            try await center.add(Self.request(for: due))
        } catch {
            center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])
            throw error
        }
    }
}

actor ReminderScheduler {
    static let shared = ReminderScheduler()
    private let delivery: any ReminderDelivery

    init(delivery: any ReminderDelivery = LocalReminders()) {
        self.delivery = delivery
    }

    func reconcile(_ store: TrackerStore) async throws {
        // Sample reminders are a simulation. Never cancel or replace a
        // personal alert in response to the fictional exercise.
        guard !store.samples else { return }
        // The app and extension have separate actors. An overlapping writer can
        // arrive during a suspension, so check durable state after each request.
        var due = try store.read().nextReminder()
        while true {
            try await delivery.replace(with: due)
            let latest = try store.read().nextReminder()
            if latest == due { return }
            due = latest
        }
    }
}
