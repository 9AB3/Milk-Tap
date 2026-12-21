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
    let cloud: CloudAccount

    init(store: TrackerStore) throws {
        self.store = store
        state = try store.read()
        cloud = CloudAccount(store: store)
        cloud.onChange = { [weak self] in self?.reload() }
        monitor.pathUpdateHandler = { [weak self] path in
            if path.status == .satisfied {
                Task { @MainActor [weak self] in self?.cloud.sync() }
            }
        }
        monitor.start(queue: DispatchQueue(label: "MilkTap.Connectivity"))
    }

    deinit { monitor.cancel() }

    func activate() {
        // A widget action can finish while the application is suspended.
        reload()
        cloud.sync()
        Task { await refreshPermissions() }
    }

    private func reload() {
        do {
            let latest = try store.read()
            if latest != state { state = latest }
            reconcile()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @discardableResult
    func perform(_ action: TrackerAction) -> Bool {
        do {
            let displayed = state
            state = try store.update { current in
                // A network response may already have committed while its
                // main-actor callback is waiting behind this button action.
                let editedID: UUID?
                switch action {
                case .save(let feed): editedID = feed.id
                case .delete(let id): editedID = id
                default: editedID = nil
                }
                if let id = editedID {
                    guard current.accountID == displayed.accountID,
                          current.mutationID(for: id) == displayed.mutationID(for: id)
                    else { throw TrackerError.historyChanged }
                }
                try current.apply(action)
            }
            reconcile()
            switch action {
            case .save, .delete, .stop: cloud.sync()
            default: break
            }
            return true
        } catch {
            reload()
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func reconcile() {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["MILK_TAP_UI_TEST"] != nil { return }
        #endif
        SharedTracker.refreshWidget()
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
