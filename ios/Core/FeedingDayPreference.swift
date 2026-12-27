import Foundation

/// The only value exchanged across phones. A logical revision and mutation
/// ID order concurrent edits independently of clock skew and delivery order.
struct FeedingDayPreference: Codable, Equatable, Sendable {
    static let defaultMinutes = 360
    let version: Int
    let minutes: Int
    // Only a local, never-synced edit may lack the owner's time zone.
    var timeZoneID: String?
    let revision: Int
    let mutationID: UUID

    init(minutes: Int, timeZoneID: String?, revision: Int, mutationID: UUID = UUID()) {
        version = 1
        self.minutes = minutes
        self.timeZoneID = timeZoneID
        self.revision = revision
        self.mutationID = mutationID
    }

    func validate(allowUnbound: Bool = false) throws {
        guard version == 1, (0..<1440).contains(minutes), (0..<Int.max).contains(revision) else {
            throw TrackerError.invalidSync
        }
        if let timeZoneID {
            guard !timeZoneID.isEmpty, timeZoneID.utf8.count <= 128,
                  TimeZone(identifier: timeZoneID) != nil else { throw TrackerError.invalidSync }
        } else if !allowUnbound {
            throw TrackerError.invalidSync
        }
    }

    func precedes(_ other: Self) -> Bool {
        if revision != other.revision { return revision < other.revision }
        return mutationID.uuidString < other.mutationID.uuidString
    }
}

/// An offline draft and its acknowledgement live separately from feed
/// mutations, so editing a boundary cannot restart or displace a timer.
struct FeedingDayState: Codable, Equatable, Sendable {
    var value: FeedingDayPreference
    var pending: Bool
    // Set in the same transaction that consumes a CloudKit change page.
    // A crash before the separate preference fetch must not lose the update.
    var needsRefresh: Bool?

    func validate() throws { try value.validate(allowUnbound: pending) }
}

enum FeedingDaySyncError: Error { case awaitingOwner }
