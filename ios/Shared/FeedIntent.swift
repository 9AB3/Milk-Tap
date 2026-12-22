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

/// Shared projection for the compact widget, both panels and Control Centre.
/// Private timestamps and sides never enter a timeline when hidden.
struct FeedSurface: Sendable {
    let lab = SharedTracker.isCloudLab
    private let personal: Bool
    let running: Bool
    let revision: UUID
    let side: Side?
    let start: Date?

    let reminder: Date?

    init(_ state: TrackerState, now: Date = .now) {
        personal = !state.isSample
        guard personal else {
            // An incorrectly routed sample must not appear in any ordinary
            // widget or Control Centre button, even as an active/idle hint.
            running = false
            revision = UUID()
            side = nil
            start = nil
            reminder = nil
            return
        }
        reminder = state.allowsWidgetDetails ? state.nextReminder(now: now) : nil
        if let active = state.active {
            running = true
            revision = active.revision
            side = state.allowsActiveDetails ? active.side : nil
            start = state.allowsActiveDetails ? active.start : nil
        } else {
            running = false
            revision = state.contentRevision
            let last = state.allowsWidgetDetails ? state.feeds.first : nil
            side = last?.lastSide
            start = last?.start
        }
    }

    var leftButton: FeedCommand { running ? .change : .left }
    var rightButton: FeedCommand { running ? .stop : .right }

    func allows(_ command: FeedCommand) -> Bool {
        personal && lab == SharedTracker.isCloudLab && command.startsFeed != running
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

    init() {}

    init(_ command: FeedCommand, revision: UUID, lab: Bool = SharedTracker.isCloudLab) {
        self.command = command
        self.revision = revision.uuidString
        self.lab = lab
    }

    func perform() async throws -> some IntentResult {
        let store = try SharedTracker.open()
        let committed = try apply(to: store, at: Date())
        // Even a stale control should request a fresh projection for its next tap.
        SharedTracker.refreshWidget()
        guard let committed else { return .result() }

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
            // Compare under the same cross-process lock as the mutation. The
            // idle revision also changes after a complete start/stop cycle.
            guard lab == SharedTracker.isCloudLab, let revision else { return }
            switch command {
            case .left, .right:
                guard state.active == nil, revision == state.contentRevision.uuidString else { return }
                try state.apply(.start(command == .left ? .left : .right), now: timestamp)
            case .change, .stop:
                guard let current = state.active?.revision, current.uuidString == revision else { return }
                try state.apply(command == .stop ? .stop(current) : .switchSide(current), now: timestamp)
            }
            changed = true
        }
        return changed ? result : nil
    }
}
