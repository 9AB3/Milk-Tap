import CloudKit
import Foundation

/// One independent settings record in the already authorised private or
/// shared zone. Older builds ignore this type in their feed change pages.
struct FeedingDayExchange {
    static let recordType = "MilkTapFeedingDay"
    static let recordName = "feeding-day-v1"

    let store: TrackerStore
    let binding: SyncBinding
    let transport: any ZoneTransport

    static func decode(_ record: CKRecord) throws -> FeedingDayPreference {
        guard record.recordType == recordType, record.recordID.recordName == recordName,
              let bytes = record["payload"] as? Data, bytes.count <= 1024,
              let value = try? JSONDecoder().decode(FeedingDayPreference.self, from: bytes),
              (try? value.validate()) != nil else { throw CloudFailure.invalidRecord }
        return value
    }

    private func authorizedState() throws -> TrackerState {
        try Task.checkCancellation()
        let state = try store.read()
        guard !state.isSample, state.syncEnabled, state.binding == binding,
              state.ownerAccountID == binding.accountID,
              transport.zone.zoneName == binding.zoneName,
              transport.zone.ownerName == binding.ownerName else { throw CloudFailure.interrupted }
        return state
    }

    // Read the actual record, including its server change tag, independently
    // of the session change token. This also recovers clients upgrading after
    // a previous version already consumed the preference's change page.
    func exchange(ownerTimeZone: TimeZone = .current) async throws {
        let id = CKRecord.ID(recordName: Self.recordName, zoneID: transport.zone)
        var retries = 0
        while true {
            _ = try authorizedState()
            try await transport.verifyAccount()
            let existing = try await transport.readRecords([id])[id]
            if let existing, existing.recordID != id { throw CloudFailure.invalidRecord }
            let remote = try existing.map(Self.decode)
            try await transport.verifyAccount()
            try Task.checkCancellation()
            let merged = try store.update { state in
                try state.mergeFeedingDay(remote, for: binding, ownerTimeZone: ownerTimeZone)
            }
            guard let edit = merged.pendingFeedingDay else { return }
            let record = existing ?? CKRecord(recordType: Self.recordType, recordID: id)
            record["payload"] = try JSONEncoder().encode(edit) as NSData
            try await transport.verifyAccount()
            guard try authorizedState().pendingFeedingDay == edit else {
                // A newer picker change already requested another sync.
                return
            }
            do {
                try await transport.saveAtomically([record])
            } catch where ZoneExchange.isCollision(error) && retries < 3 {
                retries += 1
                continue
            }
            try await transport.verifyAccount()
            try Task.checkCancellation()
            try store.update { try $0.acknowledgeFeedingDay(edit, for: binding) }
            return
        }
    }
}
