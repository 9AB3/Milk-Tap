import AppIntents
import Foundation

enum FeedCommand: String, AppEnum {
    case left, right, change, stop

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Feed control"
    static let caseDisplayRepresentations: [FeedCommand: DisplayRepresentation] = [
        .left: "Left", .right: "Right", .change: "Switch", .stop: "Stop"
    ]
}

struct FeedIntent: AppIntent {
    static let title: LocalizedStringResource = "Update feed"
    static let openAppWhenRun = false
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Control") var command: FeedCommand
    @Parameter(title: "Current segment") var revision: String?

    init() {}

    init(_ command: FeedCommand, revision: UUID? = nil) {
        self.command = command
        self.revision = revision?.uuidString
    }

    func perform() async throws -> some IntentResult {
        defer { SharedTracker.refreshWidget() }
        let store = try SharedTracker.open()
        try apply(to: store, at: Date())
        try await ReminderScheduler.shared.reconcile(store)
        return .result()
    }

    func apply(to store: TrackerStore, at timestamp: Date) throws {
        try store.update { state in
            // Ignore a second tap delivered from an obsolete timeline entry.
            switch command {
            case .left, .right:
                guard state.active == nil else { return }
                try state.apply(.start(command == .left ? .left : .right), now: timestamp)
            case .change, .stop:
                guard let current = state.active?.revision, current.uuidString == revision else { return }
                try state.apply(command == .stop ? .stop(current) : .switchSide(current), now: timestamp)
            }
        }
    }
}
