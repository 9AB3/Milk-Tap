import Foundation

/// The payload inside a protected file. Only completed feeds are portable.
/// Version 1 stores Date as seconds from 2001-01-01 UTC, retaining fractions.
enum FeedArchive {
    static let maxBytes = 8 * 1_024 * 1_024

    enum Failure: LocalizedError {
        case tooLarge, unsupported, invalid, empty, future

        var errorDescription: String? {
            switch self {
            case .tooLarge: return "This history exceeds the file size limit."
            case .unsupported: return "This file needs a newer version of Milk Tap."
            case .invalid: return "This isn’t a valid Milk Tap feeding history file."
            case .empty: return "There are no completed feeds in this history."
            case .future: return "The file contains a feed in the future. Check the time on this iPhone."
            }
        }
    }

    private struct Payload: Codable {
        let format: String
        let version: Int
        let feeds: [Feed]
    }

    static func encode(_ feeds: [Feed]) throws -> Data {
        try validate(feeds, now: nil)
        let data = try JSONEncoder().encode(Payload(format: "MilkTap", version: 1, feeds: feeds))
        guard data.count <= maxBytes else { throw Failure.tooLarge }
        return data
    }

    static func decode(_ data: Data, now: Date = Date()) throws -> [Feed] {
        guard data.count <= maxBytes else { throw Failure.tooLarge }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
              payload.format == "MilkTap" else { throw Failure.invalid }
        guard payload.version == 1 else { throw Failure.unsupported }
        try validate(payload.feeds, now: now)
        return payload.feeds
    }

    fileprivate static func validate(_ feeds: [Feed], now: Date?) throws {
        guard !feeds.isEmpty else { throw Failure.empty }
        var records = [UUID: Feed]()
        for feed in feeds {
            guard SampleClock.day(of: feed.id) == nil else { throw Failure.invalid }
            do { try feed.validate() } catch { throw Failure.invalid }
            if let now, feed.end > now { throw Failure.future }
            if let other = records.updateValue(feed, forKey: feed.id), other != feed {
                throw Failure.invalid
            }
        }
    }
}

extension TrackerState {
    /// Alternate sides and contiguous boundaries are guaranteed by validation.
    /// This key also recognises exact duplicates exported under a different ID.
    private struct FeedKey: Hashable {
        let first: Side?
        let start: Date
        let boundaries: [Date]

        init(_ feed: Feed) {
            first = feed.segments.first?.side
            start = feed.start
            boundaries = feed.segments.map(\.end)
        }
    }

    func newFeeds(in archive: [Feed], now: Date = Date()) throws -> [Feed] {
        guard !isSample else { throw FeedArchive.Failure.invalid }
        try FeedArchive.validate(archive, now: now)
        var seen = Set(feeds.map(FeedKey.init))
        return archive.filter { feed in
            // Deleted IDs have a mutation, so an old export cannot resurrect them.
            feed.id != active?.id && mutationID(for: feed.id) == nil && seen.insert(FeedKey(feed)).inserted
        }
    }

    mutating func importFeeds(_ archive: [Feed], now: Date = Date()) throws -> Int {
        let additions = try newFeeds(in: archive, now: now)
        var updated = self
        for feed in additions { try updated.apply(.save(feed), now: now) }
        self = updated
        return additions.count
    }
}
