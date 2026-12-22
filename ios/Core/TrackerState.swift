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

    // Absent in installed personal snapshots. The exercise remains isolated
    // even after an existing tracker opts in to personal cloud sync.
    private enum Exercise: String, Codable, Sendable { case generatedV1 }
    private let exercise: Exercise?
    var isSample: Bool { exercise != nil }

    init(samples: Bool = false) {
        exercise = samples ? .generatedV1 : nil
        if samples {
            settings.showLastOnWidget = false
            settings.liveActivities = false
            needsPrivacyChoice = true
        }
    }

    private(set) var ownerAccountID: String?
    private(set) var binding: SyncBinding?
    var syncEnabled = false
    var changeToken: Data?
    var lastSync: Date?

    private struct PersonalCopy: Codable, Equatable, Sendable {
        let history: FeedHistory
        let showLastOnWidget: Bool
        let needsPrivacyChoice: Bool
        // Scoped to this invitation. Leaving before the last page discards
        // only this request and returns the unchanged local history.
        var mergeAfterPull: Bool?
    }

    private var personal: PersonalCopy?
    // The owner's log can retain shared records after disconnect. Keep its
    // Lock Screen privacy policy in effect even with no current connection.
    private var hasPersonalCloudHistory: Bool?
    private var quarantine: [SyncBinding: [SyncRecord]] = [:]
    // Separate from the outbox. Unresolved alternatives must never be
    // automatically promoted to a feed or sent on an authorized rejoin.
    private var quarantinedAlternatives: [SyncBinding: [SyncRecord]]?

    var active: ActiveFeed? { history.active }
    var feeds: [Feed] { history.feeds }
    var awaitingHistoryMerge: Bool { personal?.mergeAfterPull == true }
    var pendingChanges: [SyncRecord] { binding == nil ? [] : history.pendingChanges }
    var quarantinedChangeCount: Int {
        quarantine.values.reduce(0) { $0 + $1.count }
            + (quarantinedAlternatives?.values.reduce(0) { $0 + $1.count } ?? 0)
    }
    var conflicts: [FeedConflict] { history.conflicts }

    func mutationID(for feedID: UUID) -> UUID? { history.mutationID(for: feedID) }

    var allowsWidgetDetails: Bool { !needsPrivacyChoice && settings.showLastOnWidget }
    var requiresActivePrivacy: Bool {
        isSample || binding?.shared == true || hasPersonalCloudHistory == true
    }
    var allowsActiveDetails: Bool { !requiresActivePrivacy || allowsWidgetDetails }

    mutating func choosePrivacy(_ enabled: Bool) {
        if needsPrivacyChoice || settings.showLastOnWidget != enabled { contentRevision = UUID() }
        needsPrivacyChoice = false
        settings.showLastOnWidget = enabled
    }

    /// Exercise clocks tick from a system-generated reference for this step.
    /// The script advances exactly ten minutes per switch, even on rapid taps.
    var sampleTimerStart: Date? {
        guard isSample, let timer = active, let tick = history.activeSample?.stepBegan else { return nil }
        return tick.addingTimeInterval(-timer.elapsed(at: timer.sideStart))
    }

    var sampleSideTimerStart: Date? {
        guard isSample, let timer = active, let tick = history.activeSample?.stepBegan else { return nil }
        return tick.addingTimeInterval(-timer.duration(on: timer.side, at: timer.sideStart))
    }

    var sampleNow: Date {
        if isSample, let sample = history.activeSample, let tick = sample.stepBegan {
            return sample.stepStart.addingTimeInterval(max(0, Date().timeIntervalSince(tick)))
        }
        guard isSample, let last = feeds.first else { return SampleClock.start(day: 0).addingTimeInterval(7200) }
        return max(last.start.addingTimeInterval(7200), last.end)
    }

    var sampleReminder: Date? { isSample ? reminder(after: sampleNow) : nil }

    /// Scheduled notifications are never produced from the exercise timeline.
    func nextReminder(now: Date = Date()) -> Date? { isSample ? nil : reminder(after: now) }

    private func reminder(after now: Date) -> Date? {
        guard settings.remindersEnabled, active == nil, let latest = feeds.first else { return nil }
        let anchor = settings.anchor == .start ? latest.start : latest.end
        let target = anchor.addingTimeInterval(TimeInterval(settings.intervalMinutes) * 60)
        return target > now ? target : nil
    }

    mutating func apply(_ action: TrackerAction, now: Date = Date()) throws {
        switch action {
        case let .start(side):
            guard active == nil else { throw TrackerError.alreadyRunning }
            if isSample {
                try history.startSample(side)
            } else {
                guard Segment.validDate(now) else { throw TrackerError.invalidDuration }
                history.track(ActiveFeed(side: side, start: now), at: now)
            }
        case let .switchSide(revision):
            guard var current = active, current.revision == revision else { throw TrackerError.staleTimer }
            let boundary = isSample ? current.sideStart.addingTimeInterval(SampleClock.switchInterval) : now
            try current.switchSide(at: boundary)
            history.track(current, at: boundary)
        case let .stop(revision):
            guard let current = active, current.revision == revision else { throw TrackerError.staleTimer }
            let end = isSample ? current.sideStart.addingTimeInterval(SampleClock.finalInterval) : now
            history.save(try current.completed(at: end), at: end)
        case let .discard(revision):
            guard let current = active, current.revision == revision else { throw TrackerError.staleTimer }
            try history.delete(current.id, at: now)
        case let .save(feed):
            guard !isSample, SampleClock.day(of: feed.id) == nil else { throw TrackerError.invalidSync }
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
            var updated = preferences
            if requiresActivePrivacy && preferences.showLastOnWidget && !allowsWidgetDetails {
                // An unrelated preference change must never count as explicit
                // permission to expose a partner's data. Use choosePrivacy.
                updated.showLastOnWidget = false
            }
            if updated.showLastOnWidget != settings.showLastOnWidget {
                choosePrivacy(updated.showLastOnWidget)
            }
            settings = updated
            return
        }
        contentRevision = UUID()
    }

    var deletedSampleIDs: [UUID] { isSample ? history.deletedSampleIDs : [] }

    mutating func editSample(_ id: UUID) throws {
        guard isSample else { throw TrackerError.invalidSync }
        try history.editSample(id)
        contentRevision = UUID()
    }

    mutating func restoreSample(_ id: UUID) throws {
        guard isSample else { throw TrackerError.invalidSync }
        try history.restoreSample(id)
        contentRevision = UUID()
    }

    private func checkDomain(_ target: SyncBinding) throws {
        try target.validate()
        guard (target.zoneName == SampleClock.zoneName) == isSample else { throw TrackerError.invalidSync }
    }

    /// Called after explicit private opt-in or acceptance of a specific invitation.
    /// A participant gets a separate history. Even when importing local feeds,
    /// the original local history and privacy preferences stay intact.
    mutating func connect(_ target: SyncBinding, includeLocal: Bool) throws {
        try checkDomain(target)
        guard ownerAccountID == nil || ownerAccountID == target.accountID else { throw TrackerError.accountChanged }
        if let binding {
            guard binding == target else { throw TrackerError.accountChanged }
            if !syncEnabled { contentRevision = UUID() }
            syncEnabled = true
            return
        }
        if target.shared {
            guard active == nil else { throw TrackerError.alreadyRunning }
            var shared = FeedHistory()
            if let interrupted = quarantine[target] {
                // Only an explicit rejoin of this exact zone can resume its queue.
                try shared.resume(interrupted)
            }
            if let drafts = quarantinedAlternatives?[target] {
                try shared.restoreAlternatives(drafts)
            }
            quarantine.removeValue(forKey: target)
            quarantinedAlternatives?.removeValue(forKey: target)
            let personalZone = target.zoneName == SyncBinding.personalZone
            if includeLocal && !personalZone { shared.include(history) }
            personal = PersonalCopy(history: history, showLastOnWidget: settings.showLastOnWidget,
                                    needsPrivacyChoice: needsPrivacyChoice,
                                    mergeAfterPull: personalZone && includeLocal && !feeds.isEmpty ? true : nil)
            history = shared
            settings.showLastOnWidget = false
            needsPrivacyChoice = true
        } else {
            guard includeLocal || history.isEmpty else { throw TrackerError.historyChanged }
            if target.zoneName == SyncBinding.personalZone && hasPersonalCloudHistory != true {
                hasPersonalCloudHistory = true
                settings.showLastOnWidget = false
                needsPrivacyChoice = true
            }
            history.requeueAll()
        }
        contentRevision = UUID()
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
        }
        if binding != nil { contentRevision = UUID() }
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
    mutating func merge(_ rows: [SyncRecord], for source: SyncBinding, lastPage: Bool = false) throws {
        guard syncEnabled, source == binding else { throw TrackerError.accountChanged }
        var updated = history
        try checkDomain(source)
        let changed = try updated.merge(rows, samples: isSample)
        if lastPage, awaitingHistoryMerge, let local = personal?.history {
            guard source.shared, source.zoneName == SyncBinding.personalZone else { throw TrackerError.invalidSync }
            updated.includePersonalFeeds(local)
            personal?.mergeAfterPull = nil
            contentRevision = UUID()
        } else if changed {
            contentRevision = UUID()
        }
        history = updated
    }

    mutating func acknowledge(_ submitted: [SyncRecord], for source: SyncBinding) throws {
        guard syncEnabled, source == binding else { throw TrackerError.accountChanged }
        try checkDomain(source)
        for record in submitted { try record.validate(samples: isSample) }
        history.acknowledge(submitted)
    }

    mutating func resolve(_ conflict: FeedConflict, using decision: ConflictResolution, now: Date = Date()) throws {
        if try history.resolve(conflict, using: decision, now: now) { contentRevision = UUID() }
    }

    func validate() throws {
        try settings.validate()
        try history.validate(samples: isSample)
        try personal?.history.validate(samples: isSample)
        guard (binding?.shared == true) == (personal != nil), !syncEnabled || binding != nil else {
            throw TrackerError.unreadableRecords
        }
        if let binding {
            try checkDomain(binding)
            guard binding.accountID == ownerAccountID else { throw TrackerError.accountChanged }
        }
        if awaitingHistoryMerge {
            guard binding?.zoneName == SyncBinding.personalZone else { throw TrackerError.invalidSync }
        }
        if hasPersonalCloudHistory == true {
            guard !isSample, ownerAccountID != nil else { throw TrackerError.invalidSync }
        }
        for grouped in [quarantine, quarantinedAlternatives ?? [:]] {
            for (target, rows) in grouped {
                guard target.shared, target.accountID == ownerAccountID else { throw TrackerError.accountChanged }
                try checkDomain(target)
                for row in rows { try row.validate(samples: isSample) }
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
