import Foundation

/// Completed feeds and tombstones share the same id across devices.
/// Each edit has its own mutationID that remains stable across network retries.
struct FeedChange: Codable, Equatable, Sendable {
    let id: UUID
    let mutationID: UUID
    let baseVersion: Int
    let segments: [Segment]?

    private enum CodingKeys: String, CodingKey { case id, mutationID, baseVersion, segments }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(mutationID, forKey: .mutationID)
        try container.encode(baseVersion, forKey: .baseVersion)
        try container.encode(segments, forKey: .segments) // JSON null means deletion.
    }
}

struct RemoteFeed: Codable, Equatable, Sendable {
    let id: UUID
    let mutationID: UUID
    let version: Int
    let segments: [Segment]?
}

extension RemoteFeed {
    // Require the key even for a deletion. A malformed or incomplete response
    // must never silently convert an existing feed into a tombstone.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        mutationID = try container.decode(UUID.self, forKey: .mutationID)
        version = try container.decode(Int.self, forKey: .version)
        segments = try container.decode([Segment]?.self, forKey: .segments)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(mutationID, forKey: .mutationID)
        try container.encode(version, forKey: .version)
        try container.encode(segments, forKey: .segments)
    }

    private enum CodingKeys: String, CodingKey { case id, mutationID, version, segments }
}

struct FeedHistory: Codable, Equatable, Sendable {
    private struct Record: Codable, Equatable, Sendable {
        let mutationID: UUID
        var version: Int
        let segments: [Segment]?
        let pending: Bool
        // A response can be lost after the server has committed. Keep only the
        // ids of our unacknowledged edits, so a retry after another local edit
        // can recognize the earlier write without keeping copies of the feed.
        var predecessors: Set<UUID> = []
    }

    private var records: [UUID: Record] = [:]

    func mutationID(for feedID: UUID) -> UUID? { records[feedID]?.mutationID }

    var feeds: [Feed] {
        records.compactMap { id, record in
            record.segments.map { Feed(id: id, segments: $0) }
        }.sorted {
            if $0.start != $1.start { return $0.start > $1.start }
            if $0.end != $1.end { return $0.end > $1.end }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    var pendingChanges: [FeedChange] {
        records.compactMap { id, record -> FeedChange? in
            guard record.pending else { return nil }
            return FeedChange(
                id: id, mutationID: record.mutationID, baseVersion: record.version, segments: record.segments
            )
        }.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    mutating func save(_ feed: Feed) {
        guard records[feed.id]?.segments != feed.segments else { return }
        set(feed.id, segments: feed.segments)
    }

    mutating func delete(_ id: UUID) throws {
        guard records[id]?.segments != nil else { throw TrackerError.missingFeed }
        set(id, segments: nil)
    }

    private mutating func set(_ id: UUID, segments: [Segment]?) {
        let old = records[id]
        var record = Record(
            mutationID: UUID(), version: old?.version ?? 0, segments: segments, pending: true
        )
        if let old, old.pending {
            record.predecessors = old.predecessors
            record.predecessors.insert(old.mutationID)
        }
        records[id] = record
    }

    /// The server returns the full history. Only a submitted record can lose
    /// a conflict. Unsent batches and edits made during an upload stay queued.
    mutating func merge(_ rows: [RemoteFeed], submitted: [FeedChange]) throws -> Bool {
        var seen: Set<UUID> = []
        for row in rows {
            guard row.version > 0, seen.insert(row.id).inserted else { throw TrackerError.invalidSync }
            if let segments = row.segments {
                try Feed(id: row.id, segments: segments).validate()
            }
        }

        let attempted = Dictionary(submitted.map { ($0.id, $0.mutationID) }, uniquingKeysWith: { first, _ in first })
        var conflict = false
        for row in rows {
            if var local = records[row.id] {
                guard row.version > local.version else { continue }
                if local.pending && row.mutationID != local.mutationID {
                    if local.predecessors.contains(row.mutationID) {
                        local.version = row.version
                        local.predecessors.remove(row.mutationID)
                        records[row.id] = local
                        continue
                    }
                    guard attempted[row.id] == local.mutationID else { continue }
                    conflict = true
                }
            }
            records[row.id] = Record(
                mutationID: row.mutationID, version: row.version, segments: row.segments, pending: false
            )
        }
        return conflict
    }

    func validate(excluding activeID: UUID?) throws {
        for (id, record) in records {
            guard id != activeID, record.version >= 0, record.version > 0 || record.pending else {
                throw TrackerError.unreadableRecords
            }
            if let segments = record.segments { try Feed(id: id, segments: segments).validate() }
        }
    }
}
