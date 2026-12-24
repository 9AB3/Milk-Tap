import CloudKit
import XCTest
@testable import MilkTap

/// Exercise the checks on Apple's real value types without instantiating a
/// container or contacting the account signed in on the test device.
final class SharingValidationTests: XCTestCase {
    private let zone = CKRecordZone.ID(zoneName: SyncBinding.personalZone, ownerName: CKCurrentUserDefaultName)

    private func cloud(_ code: CKError.Code) -> Error {
        NSError(domain: CKErrorDomain, code: code.rawValue)
    }

    func testOwnerAddressIsRelativeToTheDatabaseAndMetadataCannotSubstituteAnOwner() throws {
        func binding(shared: Bool, owner: String) -> SyncBinding {
            SyncBinding(accountID: "this-account", zoneName: zone.zoneName, ownerName: owner, shared: shared)
        }
        try SharingValidation.owner(of: binding(shared: false, owner: CKCurrentUserDefaultName))
        try SharingValidation.owner(of: binding(shared: true, owner: "inviting-account"))
        for wrong in [binding(shared: true, owner: CKCurrentUserDefaultName),
                      binding(shared: true, owner: "this-account"), binding(shared: true, owner: ""),
                      binding(shared: false, owner: "inviting-account")] {
            XCTAssertThrowsError(try SharingValidation.owner(of: wrong)) {
                XCTAssertEqual($0 as? InvitationProblem, .incorrectOwner)
            }
        }

        let invited = CKRecordZone.ID(zoneName: zone.zoneName, ownerName: "inviting-account")
        let metadata = InvitationPolicy(
            containerID: CloudConfiguration.containerID,
            shareID: CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: invited),
            publicPermission: .none, role: .privateUser, permission: .readWrite,
            status: .pending, owner: "different-account"
        )
        XCTAssertThrowsError(try metadata.verify(expectedContainer: CloudConfiguration.containerID,
                                                  expectedZone: zone.zoneName)) {
            guard case CloudFailure.invalidInvitation = $0 else { return XCTFail("Unexpected error") }
        }
    }

    func testOnlyTheExpectedCustomZoneAndZoneWideShareReferenceQualify() throws {
        let other = CKRecordZone.ID(zoneName: CloudConfiguration.labZone, ownerName: zone.ownerName)
        let foreign = CKRecordZone.ID(zoneName: zone.zoneName, ownerName: "another-owner")
        let reserved = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zone)
        let hierarchy = CKRecord.ID(recordName: "hierarchy", zoneID: zone)
        let misplaced = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: other)
        let system = CKRecordZone.default().zoneID
        try SharingValidation.zone(zone, expected: zone, reference: nil)
        try SharingValidation.zone(zone, expected: zone, reference: reserved)
        XCTAssertThrowsError(try SharingValidation.zone(system, expected: system, reference: nil)) {
            XCTAssertEqual($0 as? InvitationProblem, .invalidZone)
        }
        XCTAssertThrowsError(try SharingValidation.zone(other, expected: zone, reference: nil)) {
            XCTAssertEqual($0 as? InvitationProblem, .invalidZone)
        }
        XCTAssertThrowsError(try SharingValidation.zone(foreign, expected: zone, reference: nil)) {
            XCTAssertEqual($0 as? InvitationProblem, .incorrectOwner)
        }
        for reference in [hierarchy, misplaced] {
            XCTAssertThrowsError(try SharingValidation.zone(zone, expected: zone, reference: reference)) {
                XCTAssertEqual($0 as? InvitationProblem, .invalidConfiguration)
            }
        }
        XCTAssertTrue(SharingValidation.hierarchy(hierarchy, zone: zone))
        XCTAssertFalse(SharingValidation.hierarchy(hierarchy, zone: other))
        XCTAssertFalse(SharingValidation.hierarchy(reserved, zone: zone))
        XCTAssertFalse(SharingValidation.hierarchy(nil, zone: zone))
        try SharingValidation.writable(.zoneWideSharing)
        XCTAssertThrowsError(try SharingValidation.writable(.sharing)) {
            XCTAssertEqual($0 as? InvitationProblem, .sharingUnsupported)
        }
        XCTAssertThrowsError(try SharingValidation.writable([]))
    }

    func testHierarchyProbeConfirmsOnlyLiveSharesAndReportsAnIncompleteRead() throws {
        let stale = CKRecord.ID(recordName: "former-share", zoneID: zone)
        let missing = Result<CKRecord, Error>.failure(cloud(.unknownItem))
        XCTAssertFalse(try SharingValidation.confirmHierarchy([stale], results: [stale: missing]))
        let root = record(CloudKitZone.headType, name: "current")
        let live = CKShare(rootRecord: root)
        XCTAssertTrue(try SharingValidation.confirmHierarchy([stale, live.recordID],
                      results: [stale: missing, live.recordID: .success(live)]))
        XCTAssertThrowsError(try SharingValidation.confirmHierarchy([stale], results: [:]))
        for code in [CKError.Code.networkFailure, .permissionFailure] {
            XCTAssertThrowsError(try SharingValidation.confirmHierarchy([stale],
                                 results: [stale: .failure(cloud(code))])) {
                XCTAssertEqual(($0 as? CKError)?.code, code)
            }
        }
    }

    func testLookupRejectsPublicUsersAndRecognisesEachSelfInvitationSignal() throws {
        func lookup(_ user: String?, hasAccount: Bool = true, matches: Bool = false,
                    role: CKShare.ParticipantRole = .privateUser) throws -> InvitationIdentity {
            try SharingValidation.identity(hasAccount: hasAccount, user: user, owner: "owner",
                                           matchesOwner: matches, role: role)
        }
        let partner = try lookup("partner")
        XCTAssertTrue(partner.hasAccount)
        XCTAssertFalse(partner.isOwner)
        XCTAssertFalse(try lookup(nil, hasAccount: false).hasAccount)
        XCTAssertTrue(try lookup("owner").isOwner)
        XCTAssertTrue(try lookup(CKCurrentUserDefaultName).isOwner)
        XCTAssertTrue(try lookup(nil, matches: true).isOwner)
        XCTAssertTrue(try lookup(nil, role: .owner).isOwner)
        XCTAssertThrowsError(try lookup("partner", role: .publicUser)) {
            XCTAssertEqual($0 as? InvitationProblem, .invalidParticipant)
        }
    }

    func testOnlyAnIdentifiedPrivateReadWriteGuestCanReceiveTheLink() throws {
        func verify(role: CKShare.ParticipantRole = .privateUser,
                    permission: CKShare.ParticipantPermission = .readWrite,
                    status: CKShare.ParticipantAcceptanceStatus = .pending, matches: Bool = true) throws {
            try SharingValidation.recipient(role: role, permission: permission, status: status, matches: matches)
        }
        try verify()
        try verify(status: .accepted)
        XCTAssertThrowsError(try verify(role: .publicUser))
        XCTAssertThrowsError(try verify(role: .owner))
        XCTAssertThrowsError(try verify(permission: .none))
        XCTAssertThrowsError(try verify(permission: .readOnly))
        XCTAssertThrowsError(try verify(status: .removed)) {
            XCTAssertEqual($0 as? InvitationProblem, .invalidParticipant)
        }
        XCTAssertThrowsError(try verify(matches: false)) {
            XCTAssertEqual($0 as? InvitationProblem, .existing)
        }
        // Incomplete projections can be read again, but never presented.
        XCTAssertThrowsError(try verify(role: .unknown)) { XCTAssertEqual($0 as? InvitationProblem, .notReady) }
        XCTAssertThrowsError(try verify(permission: .unknown)) { XCTAssertEqual($0 as? InvitationProblem, .notReady) }
        XCTAssertThrowsError(try verify(status: .unknown)) { XCTAssertEqual($0 as? InvitationProblem, .notReady) }
    }

    func testShareSaveUsesReturnedZoneShareAndDistinguishesMissingFromFailedOrMalformedResults() throws {
        let request = CloudKitZone.makeInvitation(zone: zone, lab: false)
        let response = CloudKitZone.makeInvitation(zone: zone, lab: false)
        let key = request.recordID
        XCTAssertEqual(key.zoneID, zone)
        XCTAssertEqual(key.recordName, CKRecordNameZoneWideShare)
        XCTAssertEqual(request.publicPermission, .none)
        XCTAssertEqual(request[CKShare.SystemFieldKey.title] as? String, "Milk Tap")
        if #available(iOS 26.0, *) { XCTAssertFalse(request.allowsAccessRequests) }
        let returned = try CloudWrites.savedShare([key: .success(response)], for: request)
        XCTAssertTrue(returned === response)
        XCTAssertNil(try CloudWrites.savedShare([:], for: request))
        XCTAssertThrowsError(try CloudWrites.savedShare([key: .failure(cloud(.invalidArguments))], for: request)) {
            XCTAssertEqual(($0 as? CKError)?.code, .invalidArguments)
        }
        let lab = CKRecordZone.ID(zoneName: CloudConfiguration.labZone, ownerName: CKCurrentUserDefaultName)
        let other = CloudKitZone.makeInvitation(zone: lab, lab: true)
        XCTAssertThrowsError(try CloudWrites.savedShare([key: .success(other)], for: request))
        XCTAssertThrowsError(try CloudWrites.savedShare([other.recordID: .success(other)], for: request))
        let unrelated = CKRecord(recordType: CloudKitZone.headType, recordID: .init(recordName: "current", zoneID: zone))
        XCTAssertThrowsError(try CloudWrites.savedShare([key: .success(unrelated)], for: request))
    }

    private func record(_ type: String, name: String) -> CKRecord {
        CKRecord(recordType: type, recordID: CKRecord.ID(recordName: name, zoneID: zone))
    }

    func testFeedAcknowledgementsRequireExactlyOneMatchingResultForEveryRecord() throws {
        let head = record(CloudKitZone.headType, name: "current")
        let feed = record(CloudKitZone.recordType, name: "session")
        let results: CloudWrites.Results = [head.recordID: .success(head), feed.recordID: .success(feed)]
        try CloudWrites.checked(results, for: [feed, head])
        XCTAssertThrowsError(try CloudWrites.checked(results, for: [head]))
        XCTAssertThrowsError(try CloudWrites.checked(results, for: [head, feed, feed]))
        XCTAssertThrowsError(try CloudWrites.checked([head.recordID: .success(head)], for: [head, feed]))
        let wrongType = record(CloudKitZone.headType, name: "session")
        XCTAssertThrowsError(try CloudWrites.checked([feed.recordID: .success(wrongType)], for: [feed]))
    }

    func testAtomicRollbackCannotHidePermissionFailureOrTriggerRetries() {
        let head = record(CloudKitZone.headType, name: "current")
        let feed = record(CloudKitZone.recordType, name: "private-test-session")
        let results: CloudWrites.Results = [head.recordID: .failure(cloud(.batchRequestFailed)),
                                            feed.recordID: .failure(cloud(.permissionFailure))]
        for order in [[head, feed], [feed, head]] {
            let type = CloudWrites.recordType(in: order, results: results)
            XCTAssertEqual(type, .session)
            XCTAssertThrowsError(try CloudWrites.checked(results, for: order)) { error in
                XCTAssertEqual((error as? CKError)?.code, .partialFailure)
                XCTAssertFalse(ZoneExchange.isCollision(ZoneWriteFailure(cause: error, record: type)))
                let failure = InvitationFailure(error, stage: .sync, configuration: .productionPersonal,
                                                scope: .sharedDatabase, record: type)
                XCTAssertTrue(failure.details.contains("MilkTapSession"))
                XCTAssertTrue(failure.details.contains("permissionFailure"))
                XCTAssertTrue(failure.details.contains("batchRequestFailed"))
                XCTAssertFalse(failure.details.contains(feed.recordID.recordName))
            }
        }
    }

    func testOnlyConfirmedWriteCollisionsAreRetried() {
        func partial(_ codes: [CKError.Code]) -> Error {
            let failures = Dictionary(uniqueKeysWithValues: codes.enumerated().map { (String($0.offset), cloud($0.element)) })
            return NSError(domain: CKErrorDomain, code: CKError.Code.partialFailure.rawValue,
                           userInfo: [CKPartialErrorsByItemIDKey: failures])
        }
        XCTAssertTrue(ZoneExchange.isCollision(CloudFailure.conflict))
        let conflict = partial([.serverRecordChanged, .batchRequestFailed])
        XCTAssertTrue(ZoneExchange.isCollision(ZoneWriteFailure(cause: conflict, record: .head)))
        XCTAssertFalse(ZoneExchange.isCollision(cloud(.batchRequestFailed)))
        XCTAssertFalse(ZoneExchange.isCollision(partial([.batchRequestFailed, .batchRequestFailed])))
        XCTAssertFalse(ZoneExchange.isCollision(partial([.serverRecordChanged, .invalidArguments])))
        XCTAssertFalse(ZoneExchange.isCollision(partial([.batchRequestFailed, .permissionFailure])))
    }
}
