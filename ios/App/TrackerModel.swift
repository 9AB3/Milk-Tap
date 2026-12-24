import Combine
import Foundation
import Network
import UserNotifications

@MainActor
final class TrackerModel: ObservableObject {
    @Published private(set) var state: TrackerState
    @Published var errorMessage: String?
    @Published private(set) var notificationAccess: UNAuthorizationStatus = .notDetermined
    @Published private(set) var soundsAllowed = true
    @Published private(set) var schedulingFailed = false
    private let store: TrackerStore
    private let monitor = NWPathMonitor()
    let cloud: CloudCoordinator
    @Published private(set) var readable = true
    private static var current: TrackerModel?
    private static var sampleInstance: TrackerModel?
    @Published private(set) var samples: TrackerModel?

    // Re-index on actual history or reporting changes only. Wall clock
    // movement is an input to queries, never a reason to rebuild the index.
    private struct IndexKey: Equatable {
        let revision: UUID
        let binding: SyncBinding?
        let minutes: Int
        let zone: TimeZone
    }
    private var cachedStatistics: (IndexKey, FeedingStatistics)?
    var statistics: FeedingStatistics {
        let key = IndexKey(revision: state.contentRevision, binding: state.binding,
                           minutes: state.feedingDayMinutes, zone: state.reportingTimeZone ?? .current)
        if let cachedStatistics, cachedStatistics.0 == key { return cachedStatistics.1 }
        let result = FeedingStatistics(state: state, timeZone: key.zone)
        cachedStatistics = (key, result)
        return result
    }

    func reportingClockChanged() {
        objectWillChange.send()
        if !store.samples { SharedTracker.refreshWidget() }
    }

    var sharingModel: TrackerModel? {
        cloud.configured ? self : nil
    }

    static func sharingTarget() throws -> TrackerModel {
        let target = try shared(SharedTracker.open())
        guard target.cloud.configured else { throw CloudFailure.ineligible }
        return target
    }


    static func shared(_ store: TrackerStore) throws -> TrackerModel {
        let existing = store.samples ? sampleInstance : current
        if let existing, existing.store.fileURL == store.fileURL {
            existing.reload()
            return existing
        }
        let opened = try TrackerModel(store: store)
        if store.samples { sampleInstance = opened }
        else {
            current = opened
            opened.attachSamples()
        }
        return opened
    }

    private func attachSamples() {
        guard !store.samples, SharedTracker.samplesAvailable, samples == nil else { return }
        // Failure in the exercise must never block access to personal data.
        samples = try? Self.shared(SharedTracker.openSamples())
    }

    static func sampleIntentDidCommit(_ store: TrackerStore) async {
        guard store.samples, let model = try? shared(store) else { return }
        model.cloud.request()
    }

    static func intentDidCommit(_ store: TrackerStore) async {
        // LiveActivityIntent can launch the app without a scene.
        guard !store.samples, let model = try? shared(store) else { return }
        model.cloud.request()
    }

    init(store: TrackerStore) throws {
        self.store = store
        state = try store.read()
        cloud = CloudCoordinator(store: store)
        cloud.onChange = { [weak self] in self?.reload() }
        guard cloud.configured else { return }
        monitor.pathUpdateHandler = { [weak self] path in
            if path.status == .satisfied {
                Task { @MainActor [weak self] in self?.cloud.request() }
            }
        }
        monitor.start(queue: DispatchQueue(label: "MilkTap.Connectivity"))
    }

    deinit { monitor.cancel() }

    func activate() {
        // A widget action can finish while the application is suspended.
        reload(force: true)
        objectWillChange.send()
        cloud.request()
        if !store.samples {
            attachSamples()
            samples?.activate()
            #if MILKTAP_PRODUCTION_CLOUD
            Task { await SampleActivities.endRetiredActivities() }
            #endif
            Task { await refreshPermissions() }
        }
    }

    func reload(force: Bool = false) {
        do {
            let latest = try store.read()
            readable = true
            let changed = latest.contentRevision != state.contentRevision || state.binding != latest.binding ||
                state.settings != latest.settings || state.needsPrivacyChoice != latest.needsPrivacyChoice
            let reportingChanged = latest.feedingDayMinutes != state.feedingDayMinutes ||
                latest.reportingTimeZone != state.reportingTimeZone
            if latest != state { state = latest }
            if changed || force { reconcile() }
            else if reportingChanged { SharedTracker.refreshWidget() }
        } catch {
            readable = false
            errorMessage = error.localizedDescription
        }
    }

    private func commit(_ changes: (inout TrackerState) throws -> Void) throws {
        let displayed = state
        state = try store.update { current in
            guard current.binding == displayed.binding, current.contentRevision == displayed.contentRevision,
                  current.settings == displayed.settings else { throw TrackerError.historyChanged }
            try changes(&current)
        }
    }

    @discardableResult
    func perform(_ action: TrackerAction) -> Bool {
        do {
            try commit { try $0.apply(action) }
            if case .start = action { reconcile(starting: state.active?.id) }
            else { reconcile() }
            if case .settings = action { return true }
            cloud.request()
            return true
        } catch {
            reload()
            errorMessage = error.localizedDescription
            return false
        }
    }

    func setFeedingDay(_ minutes: Int) {
        guard minutes != state.feedingDayMinutes else { return }
        do {
            let displayed = state
            try commit {
                guard $0.feedingDayMinutes == displayed.feedingDayMinutes,
                      $0.reportingTimeZone == displayed.reportingTimeZone else { throw TrackerError.historyChanged }
                try $0.setFeedingDayMinutes(minutes)
            }
            SharedTracker.refreshWidget()
            cloud.request()
        } catch {
            reload()
            errorMessage = error.localizedDescription
        }
    }

    func choosePrivacy(_ enabled: Bool) {
        do {
            try commit { $0.choosePrivacy(enabled) }
            reconcile()
        } catch {
            reload()
            errorMessage = error.localizedDescription
        }
    }

    func resolve(_ conflict: FeedConflict, using choice: ConflictResolution, at end: Date) {
        do {
            guard end <= Date() else { throw TrackerError.futureFeed }
            try commit { try $0.resolve(conflict, using: choice, now: end) }
            reconcile()
            cloud.request()
        } catch {
            reload()
            errorMessage = error.localizedDescription
        }
    }

    func editSample(_ id: UUID, restore: Bool = false) {
        guard store.samples else { return }
        do {
            try commit {
                if restore { try $0.restoreSample(id) }
                else { try $0.editSample(id) }
            }
            reconcile()
            cloud.request()
        } catch {
            reload()
            errorMessage = error.localizedDescription
        }
    }

    func importFeeds(_ feeds: [Feed]) throws -> Int {
        guard !store.samples else { throw TrackerError.invalidSync }
        var count = 0
        do {
            try commit { count = try $0.importFeeds(feeds) }
        } catch {
            reload()
            throw error
        }
        reconcile()
        if count > 0 { cloud.request() }
        return count
    }

    func enableLiveActivity() {
        guard let id = state.active?.id else { return }
        Task {
            if store.samples {
                await SampleActivities.shared.reconcile(store, starting: id)
            } else {
                await FeedActivities.shared.reconcile(store, starting: id)
            }
            objectWillChange.send()
        }
    }

    private func reconcile(starting: UUID? = nil) {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["MILK_TAP_UI_TEST"] != nil { return }
        #endif
        if store.samples {
            SharedTracker.refreshSamples()
            Task {
                // Test timers never displace personal timers or schedule alerts.
                await SampleActivities.shared.reconcile(store, starting: nil)
                objectWillChange.send()
            }
            return
        }
        SharedTracker.refreshWidget()
        Task {
            await FeedActivities.shared.reconcile(store, starting: starting)
            objectWillChange.send()
        }
        Task {
            do {
                try await ReminderScheduler.shared.reconcile(store)
                schedulingFailed = false
            } catch {
                schedulingFailed = true
                errorMessage = "Your history is saved, but the reminder couldn’t be updated. Open Milk Tap to retry."
            }
        }
    }

    func refreshPermissions() async {
        let current = await UNUserNotificationCenter.current().notificationSettings()
        notificationAccess = current.authorizationStatus
        soundsAllowed = current.soundSetting == .enabled
    }

    func setReminders(_ enabled: Bool) async {
        guard !store.samples else { return }
        if enabled {
            do {
                _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            } catch {
                errorMessage = "Milk Tap couldn’t request notification access. Try again in iPhone Settings."
                return
            }
            await refreshPermissions()
        }
        var settings = state.settings
        settings.remindersEnabled = enabled
        perform(.settings(settings))
    }
}
