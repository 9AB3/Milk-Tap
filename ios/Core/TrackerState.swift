import Foundation

enum ReminderAnchor: String, Codable, CaseIterable, Sendable {
    case start, end
}

struct Preferences: Codable, Equatable, Sendable {
    var remindersEnabled = false
    var intervalMinutes = 180
    var anchor: ReminderAnchor = .start
    var showLastOnWidget = true
    var liveActivities = true

    func validate() throws {
        guard (1...1440).contains(intervalMinutes) else { throw TrackerError.invalidInterval }
    }
}

enum TrackerError: Error, Equatable, LocalizedError {
    case accountChanged, alreadyRunning, staleTimer, historyChanged, missingFeed, invalidDuration, invalidSegments
    case futureFeed, tooManySegments, invalidInterval, unreadableRecords, storageUnavailable, invalidSync

    var errorDescription: String? {
        switch self {
        case .accountChanged: return "This history is linked to a different Apple Account or shared zone."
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
        case .invalidSync: return "The update contained invalid data. Your local history is unchanged."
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
    // Every process must see the same revision before the first feed exists.
    static let emptyRevision = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
    private(set) var contentRevision = emptyRevision
    private(set) var settings = Preferences()
    private(set) var needsPrivacyChoice = false
    private var history = FeedHistory()

    private(set) var ownerAccountID: String?
    private(set) var binding: SyncBinding?
    var syncEnabled = false
    var changeToken: Data?
    var lastSync: Date?

    private struct PersonalCopy: Codable, Equatable, Sendable {
        let history: FeedHistory
        let showLastOnWidget: Bool
        let needsPrivacyChoice: Bool
    }

    private var personal: PersonalCopy?
    private var quarantine: [SyncBinding: [SyncRecord]] = [:]
    // Separate from the outbox. Unresolved alternatives must never be
    // automatically promoted to a feed or sent on an authorized rejoin.
    private var quarantinedAlternatives: [SyncBinding: [SyncRecord]]?

    var active: ActiveFeed? { history.active }
    var feeds: [Feed] { history.feeds }
    var pendingChanges: [SyncRecord] { binding == nil ? [] : history.pendingChanges }
    var quarantinedChangeCount: Int {
        quarantine.values.reduce(0) { $0 + $1.count }
            + (quarantinedAlternatives?.values.reduce(0) { $0 + $1.count } ?? 0)
    }
    var conflicts: [FeedConflict] { history.conflicts }

    func mutationID(for feedID: UUID) -> UUID? { history.mutationID(for: feedID) }

    var allowsWidgetDetails: Bool { !needsPrivacyChoice && settings.showLastOnWidget }
    var allowsActiveDetails: Bool { binding?.shared != true || allowsWidgetDetails }

    mutating func choosePrivacy(_ enabled: Bool) {
        needsPrivacyChoice = false
        settings.showLastOnWidget = enabled
    }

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
            history.track(ActiveFeed(side: side, start: now), at: now)
        case let .switchSide(revision):
            guard var current = active, current.revision == revision else { throw TrackerError.staleTimer }
            try current.switchSide(at: now)
            history.track(current, at: now)
        case let .stop(revision):
            guard let current = active, current.revision == revision else { throw TrackerError.staleTimer }
            history.save(try current.completed(at: now), at: now)
        case let .discard(revision):
            guard let current = active, current.revision == revision else { throw TrackerError.staleTimer }
            try history.delete(current.id, at: now)
        case let .save(feed):
            try feed.validate()
            guard feed.end <= now else { throw TrackerError.futureFeed }
            guard feed.id != active?.id else { throw TrackerError.alreadyRunning }
            let before = mutationID(for: feed.id)
            history.save(feed, at: now)
            guard mutationID(for: feed.id) != before else { return }
        case let .delete(id):
            guard history.containsFeed(id) else { throw TrackerError.missingFeed }
            try history.delete(id, at: now)
        case let .settings(preferences):
            try preferences.validate()
            if preferences.showLastOnWidget != settings.showLastOnWidget { needsPrivacyChoice = false }
            settings = preferences
            return
        }
        contentRevision = UUID()
    }

    /// Called after explicit private opt-in or acceptance of a specific invitation.
    /// A participant gets a separate history. Even when importing local feeds,
    /// the original local history and privacy preferences stay intact.
    mutating func connect(_ target: SyncBinding, includeLocal: Bool) throws {
        try target.validate()
        guard ownerAccountID == nil || ownerAccountID == target.accountID else { throw TrackerError.accountChanged }
        if let binding {
            guard binding == target else { throw TrackerError.accountChanged }
            syncEnabled = true
            return
        }
        if target.shared {
            guard active == nil else { throw TrackerError.alreadyRunning }
            var shared = FeedHistory()
            if let interrupted = quarantine[target] {
                // Only an explicit rejoin of this exact zone can resume its queue.
                try shared.resume(interrupted)
                quarantine.removeValue(forKey: target)
            }
            if let drafts = quarantinedAlternatives?[target] {
                try shared.restoreAlternatives(drafts)
                quarantinedAlternatives?.removeValue(forKey: target)
            }
            if includeLocal { shared.include(feeds) }
            personal = PersonalCopy(history: history, showLastOnWidget: settings.showLastOnWidget,
                                    needsPrivacyChoice: needsPrivacyChoice)
            history = shared
            settings.showLastOnWidget = false
            needsPrivacyChoice = true
            contentRevision = UUID()
        } else {
            guard includeLocal || history.isEmpty else { throw TrackerError.historyChanged }
            history.requeueAll()
        }
        ownerAccountID = target.accountID
        binding = target
        syncEnabled = true
        lastSync = nil
        changeToken = nil
    }

    /// Hide all participant data immediately on confirmed revocation or leave.
    /// Preserve the interrupted outbox and review drafts separately from app,
    /// widget and export access. The owner's history stays on their device.
    mutating func disconnect() {
        if let binding, binding.shared, let personal {
            let interrupted = history.pendingChanges
            if !interrupted.isEmpty { quarantine[binding] = interrupted }
            let drafts = history.unresolvedAlternatives
            if !drafts.isEmpty {
                if quarantinedAlternatives == nil { quarantinedAlternatives = [:] }
                quarantinedAlternatives?[binding] = drafts
            }
            history = personal.history
            settings.showLastOnWidget = personal.showLastOnWidget
            needsPrivacyChoice = personal.needsPrivacyChoice
            self.personal = nil
            contentRevision = UUID()
        }
        binding = nil
        syncEnabled = false
        lastSync = nil
        changeToken = nil
    }

    mutating func requeueAll() {
        history.requeueAll()
        changeToken = nil
        lastSync = nil
    }

    /// Only apply an entire valid batch. A delayed response may arrive after
    /// revocation, a change of account, or pausing synchronization.
    mutating func merge(_ rows: [SyncRecord], for source: SyncBinding) throws {
        guard syncEnabled, source == binding else { throw TrackerError.accountChanged }
        var updated = history
        if try updated.merge(rows) { contentRevision = UUID() }
        history = updated
    }

    mutating func acknowledge(_ submitted: [SyncRecord], for source: SyncBinding) throws {
        guard syncEnabled, source == binding else { throw TrackerError.accountChanged }
        history.acknowledge(submitted)
    }

    mutating func resolve(_ conflict: FeedConflict, using decision: ConflictResolution, now: Date = Date()) throws {
        if try history.resolve(conflict, using: decision, now: now) { contentRevision = UUID() }
    }

    func validate() throws {
        try settings.validate()
        try history.validate()
        try personal?.history.validate()
        guard (binding?.shared == true) == (personal != nil), !syncEnabled || binding != nil else {
            throw TrackerError.unreadableRecords
        }
        if let binding {
            try binding.validate()
            guard binding.accountID == ownerAccountID else { throw TrackerError.accountChanged }
        }
        for grouped in [quarantine, quarantinedAlternatives ?? [:]] {
            for (target, rows) in grouped {
                guard target.shared, target.accountID == ownerAccountID else { throw TrackerError.accountChanged }
                try target.validate()
                for row in rows { try row.validate() }
            }
        }
    }
}

extension TrackerState {
    /// Read the exact v1 on-disk shape. No previous online account identifier
    /// provides consent to bind this file to an Apple Account.
    static func migrate(_ data: Data) throws -> TrackerState {
        struct Legacy: Decodable {
            struct State: Decodable {
                struct Options: Decodable {
                    let remindersEnabled: Bool
                    let intervalMinutes: Int
                    let anchor: ReminderAnchor
                    let showLastOnWidget: Bool
                }
                struct History: Decodable {
                    struct Record: Decodable {
                        let mutationID: UUID
                        let version: Int
                        let segments: [Segment]?
                        let pending: Bool
                        let predecessors: Set<UUID>
                    }
                    let records: [UUID: Record]
                }
                let settings: Options
                let history: History
                let active: ActiveFeed?
            }
            let state: State
        }
        let old = try JSONDecoder().decode(Legacy.self, from: data).state
        var result = TrackerState()
        result.settings = Preferences(remindersEnabled: old.settings.remindersEnabled,
                                      intervalMinutes: old.settings.intervalMinutes,
                                      anchor: old.settings.anchor,
                                      showLastOnWidget: old.settings.showLastOnWidget)
        // In v1, false could be the untouched default or an explicit privacy
        // choice. Stay private until the user makes a one-time choice.
        result.needsPrivacyChoice = !old.settings.showLastOnWidget
        for (id, record) in old.history.records {
            guard id != old.active?.id, record.version >= 0, record.version > 0 || record.pending else {
                throw TrackerError.unreadableRecords
            }
            result.history.migrate(id: id, mutation: record.mutationID, segments: record.segments)
        }
        if let active = old.active { result.history.track(active, at: active.sideStart) }
        if !result.history.isEmpty { result.contentRevision = UUID() }
        try result.validate()
        return result
    }
}
