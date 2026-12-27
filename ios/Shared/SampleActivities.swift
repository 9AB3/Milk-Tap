import ActivityKit
import Foundation

/// An independent ActivityKit type keeps sample operations out of the
/// personal activity inventory, even if two sessions have the same UUID.
struct SampleAttributes: ActivityAttributes, Sendable {
    let feedID: UUID

    struct ContentState: Codable, Hashable, Sendable {
        let step: String
        let side: Side
        let start: Date
        let sideStart: Date
        let otherSeconds: Int
    }
}

#if MILKTAP_APP
/// A received switch can update the display, but a remote start or a relaunch
/// must never create a Live Activity behind the user's back.
struct SampleActivityPlan {
    enum Change: Equatable {
        case begin(UUID, SampleAttributes.ContentState)
        case update(String, SampleAttributes.ContentState)
    }

    let ending: [String]
    let change: Change?

    init(state: TrackerState?, enabled: Bool, starting requestedID: UUID?, visible: [String: UUID]) {
        guard enabled, let state, state.settings.liveActivities, let active = state.active,
              let content = SampleSurface(state)?.current else {
            ending = Array(visible.keys)
            change = nil
            return
        }
        let keep = visible.first { $0.value == active.id }?.key
        ending = visible.keys.filter { $0 != keep }
        if let keep {
            change = .update(keep, content)
        } else {
            change = requestedID == active.id ? .begin(active.id, content) : nil
        }
    }
}

actor SampleActivities {
    private typealias Display = Activity<SampleAttributes>
    static let shared = SampleActivities()
    private var tail: Task<Void, Never>?

    static var areEnabled: Bool {
        SharedTracker.samplesAvailable && ActivityAuthorizationInfo().areActivitiesEnabled
    }

    private static var visible: [Display] {
        Display.activities.filter { $0.activityState == .active || $0.activityState == .stale }
    }

    /// Clean up Phase 2.1 cards on upgrade without opening the sample file.
    static func endRetiredActivities() async {
        guard !SharedTracker.samplesAvailable else { return }
        for display in visible { await display.end(nil, dismissalPolicy: .immediate) }
    }

    static func isVisible(for feedID: UUID) -> Bool {
        visible.contains { $0.attributes.feedID == feedID }
    }

    func reconcile(_ store: TrackerStore, starting requestedID: UUID? = nil) async {
        guard store.samples, store.fileURL.lastPathComponent == SampleClock.fileName else { return }
        let previous = tail
        let task = Task {
            await previous?.value
            await applyLatest(store, starting: requestedID)
        }
        tail = task
        await task.value
    }

    private func applyLatest(_ store: TrackerStore, starting requestedID: UUID?) async {
        let displays = Self.visible
        let plan = SampleActivityPlan(
            state: try? store.read(), enabled: Self.areEnabled, starting: requestedID,
            visible: Dictionary(uniqueKeysWithValues: displays.map { ($0.id, $0.attributes.feedID) })
        )
        for display in displays where plan.ending.contains(display.id) {
            await display.end(nil, dismissalPolicy: .immediate)
        }
        switch plan.change {
        case .begin(let id, let content):
            _ = try? Display.request(
                attributes: SampleAttributes(feedID: id),
                content: ActivityContent(state: content, staleDate: nil)
            )
        case .update(let id, let content):
            if let display = displays.first(where: { $0.id == id }), display.content.state != content {
                await display.update(ActivityContent(state: content, staleDate: nil))
            }
        case nil: break
        }
    }
}
#endif
