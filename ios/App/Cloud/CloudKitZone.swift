import CloudKit
import Foundation

enum CloudFailure: Error {
    case ineligible, signedOut, unavailable, wrongAccount, removed, privateZoneMissing
    case invalidInvitation, alreadySharing, interrupted, conflict, invalidRecord
}

struct PartnerInfo: Equatable {
    let shareTag: String
    var name: String?
    var accepted: Bool
    var url: URL?
}

struct ZonePage {
    let rows: [SyncRecord]
    let token: Data
    let more: Bool
    var feedingDayChanged = false
}

/// Keep the exchange, transaction ordering and conflict retries executable in
/// tests with real CKRecord values but no account, credentials or network.
protocol ZoneTransport {
    var zone: CKRecordZone.ID { get }
    func verifyAccount() async throws
    func readRecords(_ ids: [CKRecord.ID]) async throws -> [CKRecord.ID: CKRecord]
    func saveAtomically(_ records: [CKRecord]) async throws
    func changes(since: Data?) async throws -> ZonePage
}

struct CloudKitZone: ZoneTransport {
    static let family = CloudConfiguration.labZone
    static let recordType = "MilkTapSession"
    static let headType = "MilkTapHead"
    let container: CKContainer
    let binding: SyncBinding
    let store: TrackerStore
    let configuration: CloudConfiguration

    init(container: CKContainer, binding: SyncBinding, store: TrackerStore) throws {
        let config = CloudConfiguration.current
        try config.authorize(store, binding: binding)
        try SharingValidation.owner(of: binding)
        guard container.containerIdentifier == CloudConfiguration.containerID else { throw CloudFailure.ineligible }
        self.configuration = config
        self.container = container
        self.binding = binding
        self.store = store
    }

    var db: CKDatabase {
        binding.shared ? container.sharedCloudDatabase : container.privateCloudDatabase
    }
    var zone: CKRecordZone.ID {
        CKRecordZone.ID(zoneName: binding.zoneName, ownerName: binding.ownerName)
    }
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
    @discardableResult
    func ensurePrivateZone(allowCreation: Bool) async throws -> CKRecordZone {
        guard !binding.shared else { throw CloudFailure.interrupted }
        let recordZone: CKRecordZone
        do {
            recordZone = try await db.recordZone(for: zone)
        } catch let error as CKError where [.zoneNotFound, .unknownItem, .userDeletedZone].contains(error.code) {
            guard allowCreation else { throw CloudFailure.privateZoneMissing }
            try await verifyAccount()
            recordZone = try await db.save(CKRecordZone(zoneID: zone))
        }
        try SharingValidation.zone(recordZone.zoneID, expected: zone, reference: recordZone.share?.recordID)
        return recordZone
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
              event.id.uuidString == record.recordID.recordName, (try? event.validate()) != nil
        else { throw CloudFailure.invalidRecord }
        return event
    }

    func readRecords(_ ids: [CKRecord.ID]) async throws -> [CKRecord.ID: CKRecord] {
        try configuration.requireConsent(store, binding: binding)
        guard ids.allSatisfy({ $0.zoneID == zone }) else { throw CloudFailure.ineligible }
        var values: [CKRecord.ID: CKRecord] = [:]
        let results = try await db.records(for: ids)
        for key in ids {
            guard let item = results[key] else { throw CloudFailure.invalidRecord }
            do { values[key] = try item.get() }
            catch let error as CKError where error.code == .unknownItem { continue }
        }
        try configuration.check(try values.values.filter { $0.recordType == Self.recordType }.map(Self.decode))
        return values
    }

    func saveAtomically(_ records: [CKRecord]) async throws {
        // The network boundary rechecks the actual records and the current
        // binding. A valid container or an iCloud account is never consent.
        try configuration.requireConsent(store, binding: binding)
        try configuration.check(try records.compactMap { record in
            guard record.recordID.zoneID == zone else { throw CloudFailure.ineligible }
            if record.recordType == FeedingDayExchange.recordType {
                guard records.count == 1, !binding.shared || record.recordChangeTag != nil else {
                    throw CloudFailure.ineligible
                }
                _ = try FeedingDayExchange.decode(record)
                return nil
            }
            if record.recordType == Self.headType && record.recordID.recordName == "current" {
                if let pointer = record["activeID"] {
                    guard let name = pointer as? String, let id = UUID(uuidString: name),
                          SampleClock.day(of: id) == nil else { throw CloudFailure.ineligible }
                }
                return nil
            }
            return try Self.decode(record)
        })
        try Task.checkCancellation()
        let result = try await db.modifyRecords(saving: records, deleting: [],
                                                savePolicy: .ifServerRecordUnchanged, atomically: true)
        do {
            try CloudWrites.checked(result.saveResults, for: records)
        } catch {
            throw ZoneWriteFailure(cause: error, record: CloudWrites.recordType(in: records, results: result.saveResults))
        }
    }

    func changes(since bytes: Data?) async throws -> ZonePage {
        try configuration.requireConsent(store, binding: binding)
        let token = bytes.flatMap {
            try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0)
        }
        let page = try await db.recordZoneChanges(inZoneWith: zone, since: token, resultsLimit: 200)
        let day = CKRecord.ID(recordName: FeedingDayExchange.recordName, zoneID: zone)
        var rows: [SyncRecord] = []
        // The dedicated read handles even per-item day errors separately.
        for (id, result) in page.modificationResultsByID where id != day {
            let record = try result.get().record
            if record.recordType == Self.recordType { rows.append(try Self.decode(record)) }
        }
        if binding.shared && page.deletions.contains(where: { $0.recordID == shareID }) {
            throw CloudFailure.removed
        }
        let data = try NSKeyedArchiver.archivedData(withRootObject: page.changeToken, requiringSecureCoding: true)
        try configuration.check(rows)
        let changed = page.modificationResultsByID[day] != nil ||
            page.deletions.contains(where: { $0.recordID == day })
        return ZonePage(rows: rows, token: data, more: page.moreComing, feedingDayChanged: changed)
    }
}

struct ZoneExchange {
    let store: TrackerStore
    let binding: SyncBinding
    let transport: any ZoneTransport

    private var headID: CKRecord.ID { CKRecord.ID(recordName: "current", zoneID: transport.zone) }

    private func currentState() throws -> TrackerState {
        let current = try store.read()
        guard current.binding == binding, current.syncEnabled else { throw CloudFailure.interrupted }
        return current
    }

    // Advance each token with its page under one lock. Empty pages never
    // imply deletion. Only explicit, versioned tombstones delete feeds.
    private func pull(changed: @MainActor () -> Void) async throws {
        var token = try currentState().changeToken
        var reset = false
        while true {
            try Task.checkCancellation()
            do {
                let page = try await transport.changes(since: token)
                try await transport.verifyAccount()
                try store.update { state in
                    guard state.binding == binding, state.syncEnabled else { throw CloudFailure.interrupted }
                    try state.merge(page.rows, for: binding, lastPage: !page.more)
                    if page.feedingDayChanged { state.invalidateFeedingDay() }
                    state.changeToken = page.token
                }
                if !page.rows.isEmpty { await changed() }
                token = page.token
                if !page.more { return }
            } catch let error as CKError where error.code == .changeTokenExpired && !reset {
                reset = true
                token = nil
            }
        }
    }

    private func recordID(_ id: UUID) -> CKRecord.ID {
        CKRecord.ID(recordName: id.uuidString, zoneID: transport.zone)
    }

    // One zone-wide CAS record serializes simultaneous starts, even with
    // different session IDs. Keep each fetched CKRecord's server change tag.
    private func sendBatch(_ batch: [SyncRecord], changed: @MainActor () -> Void) async throws {
        let keys = Set(batch.map { recordID($0.id) })
        var remote = try await transport.readRecords([headID] + Array(keys))
        let head = remote.removeValue(forKey: headID) ?? CKRecord(recordType: CloudKitZone.headType, recordID: headID)
        guard head.recordType == CloudKitZone.headType else { throw CloudFailure.invalidRecord }
        if let pointer = head["activeID"] {
            guard let text = pointer as? String, let active = UUID(uuidString: text),
                  store.samples == (SampleClock.day(of: active) != nil) else { throw CloudFailure.invalidRecord }
            let key = recordID(active)
            if !keys.contains(key) {
                guard let current = try await transport.readRecords([key])[key] else { throw CloudFailure.invalidRecord }
                remote[key] = current
            }
        }

        let others = try remote.values.map(CloudKitZone.decode)
        try await transport.verifyAccount()
        let merged = try store.update { state in
            guard state.binding == binding, state.syncEnabled else { throw CloudFailure.interrupted }
            try state.merge(others, for: binding)
        }
        if !others.isEmpty { await changed() }
        let submitted = merged.pendingChanges.filter { keys.contains(recordID($0.id)) || remote[recordID($0.id)] != nil }
        guard !submitted.isEmpty else { return }
        for record in submitted { try record.validate(samples: store.samples) }
        let writes: [CKRecord] = try submitted.map { value in
            let id = recordID(value.id)
            let record = remote[id] ?? CKRecord(recordType: CloudKitZone.recordType, recordID: id)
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
        try await transport.verifyAccount()
        let fresh = try currentState()
        guard fresh.contentRevision == merged.contentRevision else { throw CloudFailure.conflict }
        try await transport.saveAtomically([head] + writes)
        try await transport.verifyAccount()
        try store.update {
            guard $0.binding == binding else { throw CloudFailure.interrupted }
            try $0.acknowledge(submitted, for: binding)
        }
    }

    static func isCollision(_ error: Error) -> Bool {
        if let write = error as? ZoneWriteFailure { return isCollision(write.cause) }
        if case CloudFailure.conflict = error { return true }
        guard let ck = error as? CKError else { return false }
        if ck.code == .serverRecordChanged { return true }
        // A rollback is a consequence, not evidence of a colliding writer.
        // Never retry an entire batch on a schema or permission failure.
        guard ck.code == .partialFailure, let errors = ck.partialErrorsByItemID else { return false }
        let causes = errors.values.filter { ($0 as? CKError)?.code != .batchRequestFailed }
        return !causes.isEmpty && causes.allSatisfy(isCollision)
    }

    func exchange(changed: @MainActor () -> Void) async throws {
        var retries = 0
        _ = try currentState()
        try await transport.verifyAccount()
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
        try await transport.verifyAccount()
        try store.update {
            guard $0.binding == binding, $0.syncEnabled else { throw CloudFailure.interrupted }
            if $0.pendingChanges.isEmpty { $0.lastSync = Date() }
        }
        await changed()
    }
}
