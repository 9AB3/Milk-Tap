import Foundation

/// All exchange operations require the exact account and zone that started them.
/// This identity is local metadata and never part of a session's cloud payload.
struct SyncBinding: Codable, Hashable, Sendable {
    static let personalZone = "MilkTapPersonalV1"

    let accountID: String
    let zoneName: String
    let ownerName: String
    let shared: Bool

    func validate() throws {
        guard !accountID.isEmpty, !zoneName.isEmpty, !ownerName.isEmpty else { throw TrackerError.invalidSync }
    }
}

/// One logical record for the session's entire lifetime, including deletion.
/// Wall time is for display only. Device clock skew cannot decide a conflict.
struct SyncRecord: Identifiable, Codable, Equatable, Sendable {
    enum Value: Codable, Equatable, Sendable {
        case active(ActiveFeed)
        case parked(ActiveFeed)
        case completed(Feed)
        case deleted

        fileprivate var priority: Int {
            switch self {
            case .active: return 0
            case .parked: return 1
            case .completed: return 2
            case .deleted: return 3
            }
        }
    }

    let id: UUID
    let mutationID: UUID
    let revision: Int
    let modifiedAt: Date
    let value: Value
    fileprivate let sample: SampleRecipe?
    var isSample: Bool { sample != nil }
    // A new start can arrive one page before the previous stop. A provisional
    // hold names that earlier session so a proven non-overlap can release it.
    fileprivate let waitingFor: UUID?
    // Only an explicit local restore of a known tombstone advances generation.
    // No number of delayed edits to an older generation can resurrect a feed.
    private let generation: Int
    private let ancestors: [UUID]

    var feed: Feed? {
        if case let .completed(feed) = value { return feed }
        return nil
    }

    var timer: ActiveFeed? {
        switch value {
        case .active(let timer), .parked(let timer): return timer
        default: return nil
        }
    }

    init(id: UUID, mutationID: UUID = UUID(), value: Value, modifiedAt: Date,
         previous: SyncRecord? = nil, waitingFor: UUID? = nil, sample: SampleRecipe? = nil) {
        self.id = id
        self.mutationID = mutationID
        let recipe = (sample ?? previous?.sample)?.updated(for: value)
        self.sample = recipe
        self.modifiedAt = recipe?.timestamp ?? modifiedAt
        self.value = value
        self.waitingFor = waitingFor
        revision = (previous?.revision ?? 0) + 1
        generation = (previous?.generation ?? 0) + (previous?.value == .deleted ? 1 : 0)
        // Bounded lineage distinguishes normal updates from concurrent branches.
        // Older ambiguous branches go to review instead of being discarded.
        ancestors = previous.map { Array($0.ancestors.suffix(511)) + [$0.mutationID] } ?? []
    }

    func validateSample() throws { try validate(samples: true) }

    /// The transport checks the record in isolation. The store additionally
    /// requires every row to match its own domain, including hidden drafts.
    func validate(samples: Bool? = nil) throws {
        guard samples == nil || samples == isSample,
              (1..<Int.max).contains(revision), generation >= 0, generation < revision,
              Segment.validDate(modifiedAt), ancestors.count <= 512,
              !ancestors.contains(mutationID) else { throw TrackerError.invalidSync }
        let day = sample?.day
        guard SampleClock.day(of: id) == day, SampleClock.day(of: mutationID) == day,
              ancestors.allSatisfy({ SampleClock.day(of: $0) == day }) else { throw TrackerError.invalidSync }
        if let waitingFor {
            guard case .parked = value, waitingFor != id,
                  (SampleClock.day(of: waitingFor) != nil) == isSample else { throw TrackerError.invalidSync }
        }
        try sample?.validate(self)
        switch value {
        case .active(let timer), .parked(let timer):
            guard timer.id == id, generation == 0, SampleClock.day(of: timer.revision) == day else {
                throw TrackerError.invalidSync
            }
            try timer.validate()
        case .completed(let feed):
            guard feed.id == id else { throw TrackerError.invalidSync }
            try feed.validate()
        case .deleted: break
        }
    }

    fileprivate func outranks(_ other: Self) -> Bool {
        if generation != other.generation { return generation > other.generation }
        // A provisional hold and a running feed are both open. Prefer genuine
        // side progress over extra revisions caused by reordered page arrivals.
        let rank = waitingFor == nil ? value.priority : 0
        let otherRank = other.waitingFor == nil ? other.value.priority : 0
        if rank != otherRank { return rank > otherRank }
        if rank == 0, let lhs = timer, let rhs = other.timer, lhs.segments.count != rhs.segments.count {
            return lhs.segments.count > rhs.segments.count
        }
        if revision != other.revision { return revision > other.revision }
        return mutationID.uuidString > other.mutationID.uuidString
    }

    fileprivate func supersedes(_ other: Self) -> Bool {
        if generation > other.generation || ancestors.contains(other.mutationID) || value == other.value {
            return true
        }
        // Switches and stops can arrive before intervening snapshots. An
        // earlier timer is already included if all its boundaries agree.
        guard let previous = other.timer, let segments = feed?.segments ?? timer?.segments,
              previous.segments.count < segments.count,
              segments.starts(with: previous.segments) else { return false }
        let next = segments[previous.segments.count]
        guard next.side == previous.side, next.start == previous.sideStart,
              (next.breaks ?? []).starts(with: previous.sideBreaks ?? []) else { return false }
        guard let pausedAt = previous.pausedAt else { return true }
        return next.end == pausedAt || next.breaks?.contains { $0.start == pausedAt } == true
    }
}

/// Keep the original wire format for ordinary feeds. A pre-pause build
/// must reject unfamiliar timing data instead of silently stripping breaks
/// and saving a longer feed. No CloudKit fields or record IDs change.
extension SyncRecord {
    private struct TimedPayload: Codable {
        let version: Int
        let session: SyncRecord
    }

    func cloudPayload() throws -> Data {
        let needsBreaks = timer?.isPaused == true || timer?.sideBreaks != nil ||
            (timer?.segments ?? feed?.segments ?? []).contains { $0.breaks != nil }
        let encoder = JSONEncoder()
        if needsBreaks { return try encoder.encode(TimedPayload(version: 2, session: self)) }
        return try encoder.encode(self)
    }

    static func fromCloudPayload(_ data: Data) throws -> SyncRecord {
        let decoder = JSONDecoder()
        if let wrapper = try? decoder.decode(TimedPayload.self, from: data) {
            guard wrapper.version == 2 else { throw TrackerError.invalidSync }
            return wrapper.session
        }
        return try decoder.decode(SyncRecord.self, from: data)
    }
}

struct FeedConflict: Identifiable, Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case overlap, alternative, parked }
    var id: UUID { other.mutationID }
    let kind: Kind
    let current: SyncRecord?
    let other: SyncRecord
}

enum ConflictResolution: Sendable { case dismiss, removeOther, recover }

struct FeedHistory: Codable, Equatable, Sendable {
    private var records: [UUID: SyncRecord] = [:]
    private var activeID: UUID?
    private var pending: Set<UUID> = []
    private var alternatives: [UUID: SyncRecord] = [:]
    private var dismissed: Set<UUID> = []
    private var acceptedOverlaps: [UUID: UUID] = [:]

    var active: ActiveFeed? { activeID.flatMap { records[$0]?.timer } }
    var activeSample: SampleRecipe? { activeID.flatMap { records[$0]?.sample } }

    var deletedSampleIDs: [UUID] {
        records.values.filter { $0.sample?.phase == .deleted }
            .sorted { $0.modifiedAt > $1.modifiedAt }.map(\.id)
    }

    mutating func startSample(_ side: Side) throws {
        // Include tombstones and review candidates. Rapid repeats and deletes
        // must not rewind the virtual clock or overwrite a prior exercise.
        let day = max(records.values.compactMap { $0.sample?.nextDay }.max() ?? 0,
                      alternatives.values.compactMap { $0.sample?.nextDay }.max() ?? 0)
        let recipe = try SampleRecipe(day: day, first: side)
        let timer = ActiveFeed(sample: recipe)
        write(id: timer.id, value: .active(timer), at: recipe.start, mutation: timer.revision, sample: recipe)
    }

    mutating func editSample(_ id: UUID) throws {
        guard let recipe = records[id]?.sample, recipe.phase == .stopped else { throw TrackerError.missingFeed }
        let changed = recipe.flipped()
        save(changed.feed(id: id), at: changed.finish, sample: changed)
    }

    mutating func restoreSample(_ id: UUID) throws {
        guard let recipe = records[id]?.sample, recipe.phase == .deleted else { throw TrackerError.missingFeed }
        save(recipe.feed(id: id), at: recipe.finish)
    }
    func mutationID(for id: UUID) -> UUID? { records[id]?.mutationID }
    func containsFeed(_ id: UUID) -> Bool { records[id]?.feed != nil }
    var isEmpty: Bool { records.isEmpty }

    var feeds: [Feed] {
        records.values.compactMap(\.feed).sorted {
            if $0.start != $1.start { return $0.start > $1.start }
            if $0.end != $1.end { return $0.end > $1.end }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    var pendingChanges: [SyncRecord] {
        pending.compactMap { records[$0] }.sorted {
            if $0.id == activeID || $1.id == activeID { return $0.id == activeID && $1.id != activeID }
            if $0.modifiedAt != $1.modifiedAt { return $0.modifiedAt > $1.modifiedAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    mutating func requeueAll() { pending = Set(records.keys) }

    var unresolvedAlternatives: [SyncRecord] { Array(alternatives.values) }

    mutating func restoreAlternatives(_ drafts: [SyncRecord]) throws {
        for draft in drafts {
            try draft.validate()
            alternatives[draft.mutationID] = draft
        }
    }

    mutating func resume(_ interrupted: [SyncRecord]) throws {
        for row in interrupted {
            try row.validate()
            if case .active = row.value { alternatives[row.mutationID] = row }
            else { records[row.id] = row }
        }
        requeueAll()
    }

    mutating func acknowledge(_ submitted: [SyncRecord]) {
        // An older upload must never clear a switch, stop or edit made in flight.
        for row in submitted where records[row.id] == row { pending.remove(row.id) }
    }

    mutating func track(_ timer: ActiveFeed, at now: Date) {
        write(id: timer.id, value: .active(timer), at: now, mutation: timer.revision)
    }

    mutating func save(_ feed: Feed, at now: Date, sample: SampleRecipe? = nil) {
        guard records[feed.id]?.feed != feed else { return }
        let stopped = feed.id == activeID
        write(id: feed.id, value: .completed(feed), at: now, sample: sample)
        if stopped { reconcileTimers() }
    }

    mutating func delete(_ id: UUID, at now: Date) throws {
        guard let old = records[id], old.value != .deleted else { throw TrackerError.missingFeed }
        let discarded = id == activeID
        write(id: id, value: .deleted, at: now)
        if discarded { reconcileTimers() }
    }

    private mutating func write(id: UUID, value: SyncRecord.Value, at now: Date,
                                mutation: UUID? = nil, waitingFor: UUID? = nil, sample: SampleRecipe? = nil) {
        let day = (sample ?? records[id]?.sample)?.day
        let nextID = mutation ?? day.map(SampleClock.identifier) ?? UUID()
        records[id] = SyncRecord(id: id, mutationID: nextID, value: value, modifiedAt: now,
                                 previous: records[id], waitingFor: waitingFor, sample: sample)
        pending.insert(id)
        if case .active = value { activeID = id }
        else if id == activeID { activeID = nil }
    }

    /// Import the old schema without round-tripping dates or inventing a cloud
    /// account. Tombstones and mutation IDs remain usable for duplicate checks.
    mutating func migrate(id: UUID, mutation: UUID, segments: [Segment]?) {
        let feed = segments.map { Feed(id: id, segments: $0) }
        write(id: id, value: feed.map(SyncRecord.Value.completed) ?? .deleted,
              at: feed?.end ?? Date(timeIntervalSince1970: 0), mutation: mutation)
    }

    /// Import only live, completed local records after explicit sharing consent.
    /// Never transmit private deletion markers or conflict drafts into a new zone.
    mutating func include(_ source: FeedHistory) {
        for feed in source.feeds where records[feed.id] == nil {
            save(feed, at: feed.end, sample: source.records[feed.id]?.sample)
        }
    }

    /// The participant has consented to copying completed feeds. Wait for all
    /// pages of the shared history before deciding which copies are new. A
    /// private deletion, former edit chain or pending timer must stay private.
    mutating func includePersonalFeeds(_ source: FeedHistory) {
        var known = Set(feeds.map(\.segments))
        let running = activeID.flatMap { records[$0] }
        for feed in source.feeds {
            guard records[feed.id]?.value != .deleted, known.insert(feed.segments).inserted else { continue }
            let overlap = running?.timer.map { feed.end > $0.start } ?? false
            if let existing = records[feed.id] ?? (overlap ? running : nil) {
                // The same identifier can be present in both histories after
                // an earlier import or rejoin. Never close a running session
                // or replace the other person's edit with a private version.
                guard !alternatives.values.contains(where: { $0.feed == feed }) else { continue }
                let draft = SyncRecord(id: feed.id, value: .completed(feed), modifiedAt: feed.end)
                preserve(draft, against: existing)
            } else {
                save(feed, at: feed.end)
            }
        }
    }

    /// Merge a possibly incremental, out-of-order delivery. An empty page is
    /// never interpreted as a list of records that disappeared.
    mutating func merge(_ rows: [SyncRecord], samples: Bool) throws -> Bool {
        var changed = false
        for row in rows {
            try row.validate(samples: samples)
            if let local = records[row.id] {
                if row.mutationID == local.mutationID {
                    guard row == local else { throw TrackerError.invalidSync }
                    pending.remove(row.id)
                    continue
                }
                let localWins = local.outranks(row)
                let winner = localWins ? local : row
                let other = localWins ? row : local
                if !winner.supersedes(other) {
                    preserve(other, against: winner)
                    // A losing cloud branch needs a conditional replacement.
                    if localWins { pending.insert(local.id) }
                }
                if localWins { continue }
            }
            if records[row.id] == nil, !alternatives.isEmpty {
                // Only detached timers are pending reauthorization. An update
                // must never remove a different, unresolved historical edit.
                alternatives = alternatives.filter { _, other in
                    other.timer == nil || other.id != row.id || !row.supersedes(other)
                }
            }
            records[row.id] = row
            pending.remove(row.id)
            changed = true
        }
        if changed { reconcileTimers() }
        return changed
    }

    private mutating func preserve(_ displaced: SyncRecord, against winner: SyncRecord) {
        guard displaced.value != .deleted, !dismissed.contains(displaced.mutationID) else { return }
        // Two taps on the same segment should switch only once.
        if let lhs = displaced.timer, let rhs = winner.timer, lhs.start == rhs.start,
           lhs.side == rhs.side, lhs.segments.count == rhs.segments.count,
           lhs.isPaused == rhs.isPaused, lhs.sideBreaks == rhs.sideBreaks,
           lhs.segments.last?.breaks == rhs.segments.last?.breaks,
           lhs.segments.dropLast() == rhs.segments.dropLast() { return }
        alternatives[displaced.mutationID] = displaced
    }

    /// Independent offline starts have different IDs. All devices elect the
    /// earliest start, then the lowest ID. Only a confirmed earlier completion
    /// can release a waiting timer. Actual overlaps stay parked for review.
    private mutating func reconcileTimers() {
        var candidates: [ActiveFeed] = []
        for record in records.values {
            if case .active(let timer) = record.value { candidates.append(timer) }
            guard let previous = record.waitingFor, let blocker = records[previous],
                  let timer = record.timer else { continue }
            switch blocker.value {
            case .completed(let feed) where feed.end <= timer.start:
                candidates.append(timer)
            case .completed, .deleted:
                // A later historical correction must not restart this timer.
                write(id: timer.id, value: .parked(timer), at: timer.sideStart)
            case .active, .parked: break
            }
        }
        candidates.sort {
            if $0.start != $1.start { return $0.start < $1.start }
            return $0.id.uuidString < $1.id.uuidString
        }
        activeID = nil
        guard !candidates.isEmpty else { return }
        let lastFinish = records.values.compactMap { $0.feed?.end }.max()
        for timer in candidates {
            if let lastFinish, lastFinish > timer.start {
                write(id: timer.id, value: .parked(timer), at: timer.sideStart)
            } else if let activeID {
                write(id: timer.id, value: .parked(timer), at: timer.sideStart, waitingFor: activeID)
            } else if records[timer.id]?.waitingFor != nil {
                write(id: timer.id, value: .active(timer), at: timer.sideStart)
            } else {
                activeID = timer.id
            }
        }
    }

    var conflicts: [FeedConflict] {
        var result = alternatives.values.map {
            FeedConflict(kind: .alternative, current: records[$0.id], other: $0)
        }
        for record in records.values {
            if case .parked = record.value {
                result.append(FeedConflict(kind: .parked, current: activeID.flatMap { records[$0] }, other: record))
            }
        }
        // At most one suggestion per overlapping session. Both feeds stay in
        // the log unless the user explicitly removes one.
        var previous: Feed?
        for feed in feeds.reversed() {
            if let previous, feed.start < previous.end, let current = records[previous.id],
               let other = records[feed.id], acceptedOverlaps[other.mutationID] != current.mutationID {
                result.append(FeedConflict(kind: .overlap, current: current, other: other))
            }
            if previous.map({ $0.end < feed.end }) ?? true { previous = feed }
        }
        return result.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    mutating func resolve(_ conflict: FeedConflict, using decision: ConflictResolution, now: Date) throws -> Bool {
        guard conflicts.contains(conflict) else { throw TrackerError.historyChanged }
        let other = conflict.other
        switch (conflict.kind, decision) {
        case (.overlap, .dismiss):
            acceptedOverlaps[other.mutationID] = conflict.current?.mutationID
            return false
        case (.overlap, .removeOther), (.parked, .dismiss):
            try delete(other.id, at: now)
        case (.alternative, .dismiss):
            alternatives.removeValue(forKey: other.mutationID)
            dismissed.insert(other.mutationID)
            return false
        case (.parked, .recover), (.alternative, .recover):
            let feed: Feed
            if let sample = other.sample { feed = sample.feed(id: other.id) }
            else if let finished = other.feed { feed = finished }
            else if let timer = other.timer { feed = try timer.completed(at: now) }
            else { throw TrackerError.historyChanged }
            if conflict.kind == .parked {
                save(feed, at: now)
            } else {
                // Deterministic ID prevents double recovery from two phones.
                guard records[other.mutationID] == nil else { throw TrackerError.historyChanged }
                save(Feed(id: other.mutationID, segments: feed.segments), at: now, sample: other.sample)
                alternatives.removeValue(forKey: other.mutationID)
                dismissed.insert(other.mutationID)
            }
        default: throw TrackerError.historyChanged
        }
        return true
    }

    func validate(samples: Bool) throws {
        guard pending.isSubset(of: records.keys) else { throw TrackerError.unreadableRecords }
        var timer: UUID?
        for (id, record) in records {
            guard id == record.id else { throw TrackerError.unreadableRecords }
            try record.validate(samples: samples)
            if case .active = record.value {
                guard timer == nil else { throw TrackerError.unreadableRecords }
                timer = id
            }
        }
        guard activeID == timer else { throw TrackerError.unreadableRecords }
        for (id, record) in alternatives {
            guard id == record.mutationID else { throw TrackerError.unreadableRecords }
            try record.validate(samples: samples)
        }
    }
}
