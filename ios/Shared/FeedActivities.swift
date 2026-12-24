import ActivityKit
import Foundation

/// Only dates needed for the system-rendered timers, never the full history.
struct FeedAttributes: ActivityAttributes, Sendable {
    let feedID: UUID
    let lab: Bool

    struct ContentState: Codable, Hashable, Sendable {
        let revision: UUID
        let side: Side
        let start: Date
        let timerOrigin: Date?
        let pausedAt: Date?
        var clockStart: Date { timerOrigin ?? start }
        let sideTimerStart: Date
        let otherSideSeconds: Int

        init(_ active: ActiveFeed, revision: UUID) {
            self.revision = revision
            side = active.side
            start = active.start
            timerOrigin = active.timerOrigin
            pausedAt = active.pausedAt
            sideTimerStart = active.timerStart(on: active.side)
            otherSideSeconds = Int(active.duration(on: active.side.opposite, at: active.sideStart))
        }
    }
}

#if MILKTAP_APP
/// The app and LiveActivityIntent run here. App extensions cannot request
/// new Live Activities themselves.
struct FeedActivityHandle: Sendable {
    let id: String
    let attributes: FeedAttributes
    let state: FeedAttributes.ContentState
}

protocol FeedActivityDriver: Sendable {
    func existing() async -> [FeedActivityHandle]
    func enabled() async -> Bool
    func begin(_ attributes: FeedAttributes, state: FeedAttributes.ContentState) async throws
    func update(_ id: String, state: FeedAttributes.ContentState) async
    func end(_ id: String) async
}

private struct ActivityKitDriver: FeedActivityDriver {
    typealias FeedActivity = Activity<FeedAttributes>

    static var visible: [FeedActivity] {
        FeedActivity.activities.filter { $0.activityState == .active || $0.activityState == .stale }
    }

    func existing() -> [FeedActivityHandle] {
        Self.visible.map { FeedActivityHandle(id: $0.id, attributes: $0.attributes, state: $0.content.state) }
    }

    func enabled() -> Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    func begin(_ attributes: FeedAttributes, state: FeedAttributes.ContentState) throws {
        _ = try FeedActivity.request(attributes: attributes, content: ActivityContent(state: state, staleDate: nil))
    }

    func update(_ id: String, state: FeedAttributes.ContentState) async {
        let activity = Self.visible.first { $0.id == id }
        await activity?.update(ActivityContent(state: state, staleDate: nil))
    }

    func end(_ id: String) async {
        let activity = Self.visible.first { $0.id == id }
        await activity?.end(nil, dismissalPolicy: .immediate)
    }
}

actor FeedActivities {
    static let shared = FeedActivities(driver: ActivityKitDriver())
    static var areEnabled: Bool { ActivityKitDriver().enabled() }

    static func isVisible(for feedID: UUID) -> Bool {
        ActivityKitDriver.visible.contains {
            $0.attributes.feedID == feedID && $0.attributes.lab == SharedTracker.isCloudLab
        }
    }

    private let driver: any FeedActivityDriver
    private var tail: Task<Void, Never>?

    init(driver: any FeedActivityDriver) {
        self.driver = driver
    }

    /// Enqueue through suspension points too. A stop can arrive while a
    /// previous request is still starting or switching an activity.
    func reconcile(_ store: TrackerStore, starting requestedID: UUID? = nil) async {
        guard !store.samples else { return }
        let previous = tail
        let task = Task {
            await previous?.value
            await applyLatest(store, starting: requestedID)
        }
        tail = task
        await task.value
    }

    private func applyLatest(_ store: TrackerStore, starting requestedID: UUID?) async {
        let existing = await driver.existing()
        let enabled = await driver.enabled()
        guard enabled, let state = try? store.read(), !state.isSample,
              state.settings.liveActivities, state.allowsActiveDetails, let active = state.active else {
            for activity in existing { await driver.end(activity.id) }
            return
        }

        var kept: FeedActivityHandle?
        for activity in existing {
            if activity.attributes.feedID == active.id,
               activity.attributes.lab == SharedTracker.isCloudLab, kept == nil {
                kept = activity
            } else {
                await driver.end(activity.id)
            }
        }

        let content = FeedAttributes.ContentState(active, revision: state.contentRevision)
        if let kept {
            if kept.state != content { await driver.update(kept.id, state: content) }
        } else if requestedID == active.id {
            // Only a local start or explicit "Show Live Activity" may begin one.
            // A partner update, relaunch or system dismissal must not resurrect it.
            let attributes = FeedAttributes(feedID: active.id, lab: SharedTracker.isCloudLab)
            // iOS can decline creation, e.g. when too many activities are active.
            // The durable feed and independent widget remain fully usable.
            try? await driver.begin(attributes, state: content)
        }
    }
}
#endif
