#if DEBUG
import CloudKit
import Foundation

// Compiled in Debug only, including unsigned tests. A signed lab build additionally
// needs the matching Debug flag, container and isolated App Group file.
enum CloudFailure: Error {
    case signedOut, unavailable, wrongAccount, removed, privateZoneMissing
    case invalidInvitation, alreadySharing, interrupted, conflict, invalidRecord
}

struct PartnerInfo: Equatable {
    var name: String?
    var accepted: Bool
    var url: URL?
}

struct CloudKitZone {
    static let family = "MilkTapFamilyV1"
    static let recordType = "MilkTapSession"
    static let headType = "MilkTapHead"
    let container: CKContainer
    let binding: SyncBinding
    let store: TrackerStore

    var db: CKDatabase {
        binding.shared ? container.sharedCloudDatabase : container.privateCloudDatabase
    }
    var zone: CKRecordZone.ID {
        CKRecordZone.ID(zoneName: binding.zoneName, ownerName: binding.ownerName)
    }
    private var headID: CKRecord.ID { CKRecord.ID(recordName: "current", zoneID: zone) }
    var shareID: CKRecord.ID { CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zone) }

    static func account(_ container: CKContainer) async throws -> String {
        switch try await container.accountStatus() {
        case .available: return try await container.userRecordID().recordName
        case .noAccount: throw CloudFailure.signedOut
        default: throw CloudFailure.unavailable
        }
    }

    func verifyAccount() async throws {
        guard try await Self.account(container) == binding.accountID else { throw CloudFailure.wrongAccount }
        try Task.checkCancellation()
    }

    // A shared zone is never created from the participant's phone.
    func ensurePrivateZone(allowCreation: Bool) async throws {
        guard !binding.shared else { throw CloudFailure.interrupted }
        do {
            _ = try await db.recordZone(for: zone)
        } catch let error as CKError where [.zoneNotFound, .unknownItem, .userDeletedZone].contains(error.code) {
            guard allowCreation else { throw CloudFailure.privateZoneMissing }
            try await verifyAccount()
            _ = try await db.save(CKRecordZone(zoneID: zone))
        }
    }

    func subscribe() async throws {
        let key = binding.shared ? "family-shared-v1" : "family-private-v1"
        do {
            _ = try await db.subscription(for: key)
        } catch let error as CKError where error.code == .unknownItem {
            let subscription = CKDatabaseSubscription(subscriptionID: key)
            let info = CKSubscription.NotificationInfo()
            info.shouldSendContentAvailable = true
            subscription.notificationInfo = info
            _ = try await db.save(subscription)
        }
    }

    // No names, reminder settings or device preferences in these records.
    static func decode(_ record: CKRecord) throws -> SyncRecord {
        guard record.recordType == recordType, let data = record["payload"] as? Data,
              data.count <= 900_000,
              let event = try? JSONDecoder().decode(SyncRecord.self, from: data),
              event.id.uuidString == record.recordID.recordName
        else { throw CloudFailure.invalidRecord }
        return event
    }

    private func currentState() throws -> TrackerState {
        let current = try store.read()
        guard current.binding == binding, current.syncEnabled else { throw CloudFailure.interrupted }
        return current
    }

    // Advance the token in the *same* locked commit as its changes. If the app
    // exits before this point the page is replayed. Never infer deletions from
    // a missing row or an empty zone. Deletions are explicit versioned values.
    private func pull(changed: @MainActor () -> Void) async throws {
        let bytes = try currentState().changeToken
        var token = bytes.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0) }
        var reset = false
        while true {
            try Task.checkCancellation()
            do {
                let page = try await db.recordZoneChanges(inZoneWith: zone, since: token, resultsLimit: 200)
                var rows: [SyncRecord] = []
                for result in page.modificationResultsByID.values {
                    let record = try result.get().record
                    if record.recordType == Self.recordType {
                        rows.append(try Self.decode(record))
                    }
                }
                if binding.shared && page.deletions.contains(where: { $0.recordID == shareID }) {
                    throw CloudFailure.removed
                }
                let data = try NSKeyedArchiver.archivedData(withRootObject: page.changeToken, requiringSecureCoding: true)
                try await verifyAccount()
                try store.update { state in
                    guard state.binding == binding, state.syncEnabled else { throw CloudFailure.interrupted }
                    try state.merge(rows, for: binding)
                    state.changeToken = data
                }
                if !rows.isEmpty { await changed() }
                token = page.changeToken
                if !page.moreComing { return }
            } catch let error as CKError where error.code == .changeTokenExpired && !reset {
                reset = true
                token = nil
            }
        }
    }

    private func recordID(_ id: UUID) -> CKRecord.ID {
        CKRecord.ID(recordName: id.uuidString, zoneID: zone)
    }

    private func readRecords(_ ids: [CKRecord.ID]) async throws -> [CKRecord.ID: CKRecord] {
        var values: [CKRecord.ID: CKRecord] = [:]
        let results = try await db.records(for: ids)
        for key in ids {
            guard let item = results[key] else { throw CloudFailure.invalidRecord }
            do { values[key] = try item.get() }
            catch let error as CKError where error.code == .unknownItem { continue }
        }
        return values
    }

    // One zone-wide CAS record serializes simultaneous starts, even with
    // different session IDs. Keep each fetched CKRecord's server change tag.
    private func sendBatch(_ batch: [SyncRecord], changed: @MainActor () -> Void) async throws {
        let keys = Set(batch.map { recordID($0.id) })
        var remote = try await readRecords([headID] + Array(keys))
        let head = remote.removeValue(forKey: headID) ?? CKRecord(recordType: Self.headType, recordID: headID)
        guard head.recordType == Self.headType else { throw CloudFailure.invalidRecord }
        if let pointer = head["activeID"] as? String, let active = UUID(uuidString: pointer),
           !keys.contains(recordID(active)) {
            let current = try await db.record(for: recordID(active))
            remote[current.recordID] = current
        }

        let others = try remote.values.map(Self.decode)
        try await verifyAccount()
        let merged = try store.update { state in
            guard state.binding == binding, state.syncEnabled else { throw CloudFailure.interrupted }
            try state.merge(others, for: binding)
        }
        if !others.isEmpty { await changed() }
        let submitted = merged.pendingChanges.filter { keys.contains(recordID($0.id)) || remote[recordID($0.id)] != nil }
        guard !submitted.isEmpty else { return }
        let writes: [CKRecord] = try submitted.map { value in
            let id = recordID(value.id)
            let record = remote[id] ?? CKRecord(recordType: Self.recordType, recordID: id)
            record["payload"] = try JSONEncoder().encode(value) as NSData
            return record
        }
        // A start that arrived during the fetch may be outside this batch.
        // A later pass commits its pointer with its own session.
        if let active = merged.active {
            if keys.contains(recordID(active.id)) || remote[recordID(active.id)] != nil {
                head["activeID"] = active.id.uuidString as NSString
            }
        } else {
            head["activeID"] = nil
        }
        head["transactionID"] = UUID().uuidString as NSString
        try await verifyAccount()
        let fresh = try currentState()
        guard fresh.contentRevision == merged.contentRevision else { throw CloudFailure.conflict }
        let result = try await db.modifyRecords(saving: [head] + writes, deleting: [],
                                                savePolicy: .ifServerRecordUnchanged, atomically: true)
        for record in [head] + writes {
            guard let saved = result.saveResults[record.recordID] else { throw CloudFailure.invalidRecord }
            _ = try saved.get()
        }
        try await verifyAccount()
        try store.update {
            guard $0.binding == binding else { throw CloudFailure.interrupted }
            try $0.acknowledge(submitted, for: binding)
        }
    }

    private static func isCollision(_ error: Error) -> Bool {
        if case CloudFailure.conflict = error { return true }
        guard let ck = error as? CKError else { return false }
        if [.serverRecordChanged, .batchRequestFailed].contains(ck.code) { return true }
        return ck.partialErrorsByItemID?.values.contains(where: isCollision) == true
    }

    func exchange(changed: @MainActor () -> Void) async throws {
        var retries = 0
        try await pull(changed: changed)
        while true {
            let pending = try currentState().pendingChanges
            if pending.isEmpty { break }
            do {
                try await sendBatch(Array(pending.prefix(80)), changed: changed)
                retries = 0
            } catch where Self.isCollision(error) && retries < 3 {
                retries += 1
                try await pull(changed: changed)
            }
        }
        try await verifyAccount()
        try store.update {
            guard $0.binding == binding, $0.syncEnabled else { throw CloudFailure.interrupted }
            if $0.pendingChanges.isEmpty { $0.lastSync = Date() }
        }
        await changed()
    }
}
#endif
