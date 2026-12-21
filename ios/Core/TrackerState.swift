import Foundation

enum ReminderAnchor: String, Codable, CaseIterable, Sendable {
    case start, end
}

struct Preferences: Codable, Equatable, Sendable {
    var remindersEnabled = false
    var intervalMinutes = 180
    var anchor: ReminderAnchor = .start
    var showLastOnWidget = false

    func validate() throws {
        guard (1...1440).contains(intervalMinutes) else { throw TrackerError.invalidInterval }
    }
}

enum TrackerError: Error, Equatable, LocalizedError {
    case alreadyRunning, staleTimer, historyChanged, missingFeed, invalidDuration, invalidSegments
    case futureFeed, tooManySegments, invalidInterval, unreadableRecords, storageUnavailable, invalidSync

    var errorDescription: String? {
        switch self {
        case .alreadyRunning: return "A feed is already in progress."
        case .staleTimer: return "The timer changed. Check the current side and try again."
        case .historyChanged: return "This feed changed on another device. Check your history and try again."
        case .missingFeed: return "That feed is no longer in your history."
        case .invalidDuration: return "Each side must end after it starts. Check the times and your iPhone clock."
        case .invalidSegments: return "Choose a starting side and keep the switches in order with no gaps."
        case .tooManySegments: return "A feed can have up to 255 switches. Stop this feed before starting another."
        case .futureFeed: return "Use a finish time in the past."
        case .invalidInterval: return "Choose a reminder interval from one minute to 24 hours."
        case .unreadableRecords: return "Milk Tap couldn’t read your history. Your saved file is unchanged."
        case .storageUnavailable: return "Milk Tap couldn’t access storage. Unlock your iPhone and try again."
        case .invalidSync: return "The backup contained invalid data. Your local history is unchanged."
        }
    }
}

enum TrackerAction: Equatable, Sendable {
    case start(Side)
    case switchSide(UUID)
    case stop(UUID)
    case discard(UUID)
    case save(Feed)
    case delete(UUID)
    case settings(Preferences)
}

struct TrackerState: Codable, Equatable, Sendable {
    private(set) var active: ActiveFeed?
    private(set) var settings = Preferences()
    var accountID: String?
    private var history = FeedHistory()

    var feeds: [Feed] { history.feeds }
    var pendingChanges: [FeedChange] { history.pendingChanges }
    func mutationID(for feedID: UUID) -> UUID? { history.mutationID(for: feedID) }

    func nextReminder(now: Date = Date()) -> Date? {
        guard settings.remindersEnabled, active == nil, let latest = feeds.first else { return nil }
        let anchor = settings.anchor == .start ? latest.start : latest.end
        let target = anchor.addingTimeInterval(TimeInterval(settings.intervalMinutes) * 60)
        return target > now ? target : nil
    }

    mutating func apply(_ action: TrackerAction, now: Date = Date()) throws {
        switch action {
        case let .start(side):
            guard active == nil else { throw TrackerError.alreadyRunning }
            guard Segment.validDate(now) else { throw TrackerError.invalidDuration }
            active = ActiveFeed(side: side, start: now)
        case let .switchSide(revision):
            guard var current = active, current.revision == revision else { throw TrackerError.staleTimer }
            try current.switchSide(at: now)
            active = current
        case let .stop(revision):
            guard let current = active, current.revision == revision else { throw TrackerError.staleTimer }
            let finished = try current.completed(at: now)
            history.save(finished)
            active = nil
        case let .discard(revision):
            guard active?.revision == revision else { throw TrackerError.staleTimer }
            active = nil
        case let .save(feed):
            try feed.validate()
            guard feed.end <= now else { throw TrackerError.futureFeed }
            guard feed.id != active?.id else { throw TrackerError.alreadyRunning }
            history.save(feed)
        case let .delete(id):
            try history.delete(id)
        case let .settings(preferences):
            try preferences.validate()
            settings = preferences
        }
    }

    /// Call only after matching the authenticated account to this store.
    @discardableResult
    mutating func merge(_ rows: [RemoteFeed], submitted: [FeedChange]) throws -> Bool {
        guard !rows.contains(where: { $0.id == active?.id }) else { throw TrackerError.invalidSync }
        return try history.merge(rows, submitted: submitted)
    }

    mutating func clearAccount() {
        self = TrackerState()
    }

    func validate() throws {
        try settings.validate()
        try active?.validate()
        try history.validate(excluding: active?.id)
    }
}
