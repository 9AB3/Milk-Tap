import AppIntents
import Foundation

enum FeedCommand: String, AppEnum {
    case left, right, change, pause, resume, stop

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Feed control"
    static let caseDisplayRepresentations: [FeedCommand: DisplayRepresentation] = [
        .left: "Left", .right: "Right", .change: "Switch", .pause: "Pause", .resume: "Resume", .stop: "Stop"
    ]

    var startsFeed: Bool { self == .left || self == .right }
}

/// LiveActivityIntent directs execution to the app process, even for a button
/// hosted in a widget. It also allows a user-initiated background activity start.
struct FeedIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Update feed"
    static let openAppWhenRun = false
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Control") var command: FeedCommand
    @Parameter(title: "Feed revision") var revision: String?
    @Parameter(title: "Fictional data") var lab: Bool?
    @Parameter(title: "Live Activity") var fromActivity: Bool?

    init() {}

    init(_ command: FeedCommand, revision: UUID, lab: Bool = SharedTracker.isCloudLab,
         fromActivity: Bool = false) {
        self.command = command
        self.revision = revision.uuidString
        self.lab = lab
        self.fromActivity = fromActivity
    }

    func perform() async throws -> some IntentResult {
        let store = try SharedTracker.open()
        let committed = try apply(to: store, at: Date())
        // Even a stale control should request a fresh projection for its next tap.
        SharedTracker.refreshWidget()
        guard let committed else {
            #if MILKTAP_APP
            await FeedActivities.shared.reconcile(store)
            #endif
            return .result()
        }

        #if MILKTAP_APP
        let startedID = command.startsFeed ? committed.active?.id : nil
        async let publication: Void = TrackerModel.intentDidCommit(store)
        async let activity: Void = FeedActivities.shared.reconcile(store, starting: startedID)
        #endif
        // Scheduling errors must not present a committed feed as a failed tap.
        // Foreground reconciliation also reports delivery issues in the app.
        try? await ReminderScheduler.shared.reconcile(store)
        #if MILKTAP_APP
        _ = await (publication, activity)
        #endif
        return .result()
    }

    @discardableResult
    func apply(to store: TrackerStore, at timestamp: Date) throws -> TrackerState? {
        guard !store.samples else { return nil }
        var changed = false
        let result = try store.update { state in
            // Check the *local history* revision under the file lock. Cloud
            // timers can retain their own ID and revision across a rejoin.
            guard lab == SharedTracker.isCloudLab, !state.isSample, state.allowsActiveDetails,
                  revision == state.contentRevision.uuidString,
                  fromActivity != true || (state.settings.liveActivities && !command.startsFeed)
            else { return }
            switch command {
            case .left, .right:
                guard state.active == nil else { return }
                try state.apply(.start(command == .left ? .left : .right), now: timestamp)
            case .change, .pause, .resume, .stop:
                guard let timer = state.active else { return }
                let action: TrackerAction
                switch command {
                case .pause where !timer.isPaused: action = .pause(timer.revision)
                case .resume where timer.isPaused: action = .resume(timer.revision)
                case .change where !timer.isPaused: action = .switchSide(timer.revision)
                case .stop: action = .stop(timer.revision)
                default: return
                }
                try state.apply(action, now: timestamp)
            }
            changed = true
        }
        return changed ? result : nil
    }
}
