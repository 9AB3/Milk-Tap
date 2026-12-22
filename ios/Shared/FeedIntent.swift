import AppIntents
import Foundation

enum FeedCommand: String, AppEnum {
    case left, right, change, stop

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Feed control"
    static let caseDisplayRepresentations: [FeedCommand: DisplayRepresentation] = [
        .left: "Left", .right: "Right", .change: "Switch", .stop: "Stop"
    ]

    var startsFeed: Bool { self == .left || self == .right }
}

/// Only displayable values enter the timeline. A shared history without local
/// permission must not even expose the presence of an active feed.
struct FeedSurface: Sendable {
    struct Completed: Equatable, Sendable {
        let side: Side
        let start: Date
        let duration: TimeInterval
        let left: TimeInterval
        let right: TimeInterval

        init(_ feed: Feed) {
            side = feed.lastSide
            start = feed.start
            duration = feed.duration
            left = feed.duration(on: .left)
            right = feed.duration(on: .right)
        }
    }

    let lab = SharedTracker.isCloudLab
    let available: Bool
    let revision: UUID
    let current: FeedAttributes.ContentState?
    let last: Completed?
    let reminder: Date?

    var running: Bool { current != nil }
    var side: Side? { current?.side ?? last?.side }
    var start: Date? { current?.start ?? last?.start }

    init(_ state: TrackerState, now: Date = .now) {
        available = !state.isSample && state.allowsActiveDetails
        revision = available ? state.contentRevision : UUID()
        current = available ? state.active.map {
            FeedAttributes.ContentState($0, revision: state.contentRevision)
        } : nil
        let showLast = available && state.allowsWidgetDetails
        last = showLast ? state.feeds.first.map(Completed.init) : nil
        reminder = showLast ? state.nextReminder(now: now) : nil
    }

    var leftButton: FeedCommand { running ? .change : .left }
    var rightButton: FeedCommand { running ? .stop : .right }

    func allows(_ command: FeedCommand) -> Bool {
        available && lab == SharedTracker.isCloudLab && command.startsFeed != running
    }

    func intent(_ command: FeedCommand) -> FeedIntent {
        FeedIntent(command, revision: revision, lab: lab)
    }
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
            case .change, .stop:
                guard let current = state.active?.revision else { return }
                try state.apply(command == .stop ? .stop(current) : .switchSide(current), now: timestamp)
            }
            changed = true
        }
        return changed ? result : nil
    }
}
