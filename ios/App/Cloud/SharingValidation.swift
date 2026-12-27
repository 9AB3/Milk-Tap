import CloudKit
import Foundation

/// The same custom zone is addressed differently on the two accounts.
/// Compare identifiers in memory only. Never use them in diagnostics.
enum SharingValidation {
    static func owner(of binding: SyncBinding) throws {
        if binding.shared {
            guard !binding.ownerName.isEmpty, binding.ownerName != CKCurrentUserDefaultName,
                  binding.ownerName != binding.accountID else { throw InvitationProblem.incorrectOwner }
        } else {
            guard binding.ownerName == CKCurrentUserDefaultName else { throw InvitationProblem.incorrectOwner }
        }
    }

    static func zone(_ actual: CKRecordZone.ID, expected: CKRecordZone.ID,
                     reference: CKRecord.ID?) throws {
        guard actual.ownerName == expected.ownerName else { throw InvitationProblem.incorrectOwner }
        guard actual == expected, actual != CKRecordZone.default().zoneID else { throw InvitationProblem.invalidZone }
        if let reference {
            guard reference.zoneID == actual, reference.recordName == CKRecordNameZoneWideShare else {
                throw InvitationProblem.invalidConfiguration
            }
        }
    }

    static func writable(_ capabilities: CKRecordZone.Capabilities) throws {
        // .sharing alone only supports a hierarchy, not the whole zone.
        guard capabilities.contains(.zoneWideSharing) else { throw InvitationProblem.sharingUnsupported }
    }

    static func identity(hasAccount: Bool, user: String?, owner: String, matchesOwner: Bool,
                         role: CKShare.ParticipantRole) throws -> InvitationIdentity {
        guard role == .privateUser || role == .unknown || role == .owner else {
            throw InvitationProblem.invalidParticipant
        }
        // A lookup can resolve an address without a corresponding iCloud
        // account. Milk Tap requires an existing account, without later vetting.
        return InvitationIdentity(hasAccount: hasAccount,
                                  isOwner: matchesOwner || role == .owner || user == owner ||
                                      user == CKCurrentUserDefaultName)
    }

    static func recipient(role: CKShare.ParticipantRole, permission: CKShare.ParticipantPermission,
                          status: CKShare.ParticipantAcceptanceStatus, matches: Bool) throws {
        guard role != .unknown, permission != .unknown, status != .unknown else {
            throw InvitationProblem.notReady
        }
        guard role == .privateUser, permission == .readWrite, status == .pending || status == .accepted else {
            throw InvitationProblem.invalidParticipant
        }
        guard matches else { throw InvitationProblem.existing }
    }

    static func hierarchy(_ id: CKRecord.ID?, zone: CKRecordZone.ID) -> Bool {
        guard let id else { return false }
        return id.zoneID == zone && id.recordName != CKRecordNameZoneWideShare
    }

    static func confirmHierarchy(_ candidates: Set<CKRecord.ID>, results: CloudWrites.Results) throws -> Bool {
        // A historical change may refer to a deleted share. Only unknownItem
        // proves absence. Do not suppress transport errors as a negative check.
        var found = false
        for id in candidates {
            guard let result = results[id] else { throw CloudFailure.invalidRecord }
            do {
                let record = try result.get()
                guard record.recordID == id, record is CKShare else { throw CloudFailure.invalidRecord }
                found = true
            } catch let error as CKError where error.code == .unknownItem {
                continue
            }
        }
        return found
    }
}

/// CloudKit can deliver a successful operation containing a failed item.
/// Keep all item errors for classification, even if an earlier record was
/// rolled back. Only the safe InvitationFailure projection reaches the UI.
enum CloudWrites {
    typealias Results = [CKRecord.ID: Result<CKRecord, Error>]

    static func checked(_ results: Results, for records: [CKRecord], allowMissing: Bool = false) throws {
        let errors = results.compactMapValues { result -> Error? in
            if case .failure(let error) = result { return error }
            return nil
        }
        if errors.count == 1, let error = errors.values.first { throw error }
        if !errors.isEmpty {
            throw NSError(domain: CKErrorDomain, code: CKError.Code.partialFailure.rawValue,
                          userInfo: [CKPartialErrorsByItemIDKey: errors])
        }
        let expected = Set(records.map(\.recordID))
        guard expected.count == records.count, Set(results.keys).isSubset(of: expected) else {
            throw CloudFailure.invalidRecord
        }
        for record in records {
            guard let result = results[record.recordID] else {
                if allowMissing { continue }
                throw CloudFailure.invalidRecord
            }
            let saved = try result.get()
            guard saved.recordID == record.recordID, saved.recordType == record.recordType else {
                throw CloudFailure.invalidRecord
            }
        }
    }

    static func savedShare(_ results: Results, for share: CKShare) throws -> CKShare? {
        // A missing projection may be recovered by bounded reads. A failed
        // save must never be turned into apparent success by those reads.
        try checked(results, for: [share], allowMissing: true)
        guard let result = results[share.recordID] else { return nil }
        guard let confirmed = try result.get() as? CKShare else { throw InvitationProblem.invalidShare }
        return confirmed
    }

    static func recordType(in records: [CKRecord], results: Results) -> InvitationFailure.Record {
        let types = Set(records.compactMap { record -> String? in
            guard let result = results[record.recordID] else { return record.recordType }
            if case .failure(let error) = result, (error as? CKError)?.code != .batchRequestFailed {
                return record.recordType
            }
            return nil
        })
        guard types.count == 1, let value = types.first else { return .unspecified }
        return InvitationFailure.Record(rawValue: value) ?? .unspecified
    }
}

/// Local to one exchange. Do not persist the server error or expose its text.
struct ZoneWriteFailure: Error {
    let cause: Error
    let record: InvitationFailure.Record
}
