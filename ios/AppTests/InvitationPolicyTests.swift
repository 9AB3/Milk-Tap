#if DEBUG
import CloudKit
import XCTest
@testable import MilkTap

final class InvitationPolicyTests: XCTestCase {
    private let container = "iCloud.example.FictionalTests"

    func testOnlyAnActivePrivateReadWriteInvitationForThisContainerAndZoneQualifies() throws {
        func link(name: String = CKRecordNameZoneWideShare, family: String = CloudKitZone.family,
                  access: CKShare.ParticipantPermission = .none, role: CKShare.ParticipantRole = .privateUser,
                  permission: CKShare.ParticipantPermission = .readWrite,
                  status: CKShare.ParticipantAcceptanceStatus = .pending, owner: String? = "owner") -> InvitationPolicy {
            let zone = CKRecordZone.ID(zoneName: family, ownerName: "owner")
            return InvitationPolicy(containerID: container, shareID: CKRecord.ID(recordName: name, zoneID: zone),
                                    publicPermission: access, role: role, permission: permission, status: status,
                                    owner: owner)
        }
        XCTAssertEqual(try link().verify(expectedContainer: container), "owner")
        XCTAssertEqual(try link(status: .accepted).verify(expectedContainer: container), "owner")
        XCTAssertThrowsError(try link().verify(expectedContainer: "iCloud.another"))
        for invalid in [link(name: "foreign"), link(family: "unrelated"), link(access: .readWrite),
                        link(access: .readOnly), link(role: .publicUser), link(role: .owner),
                        link(permission: .readOnly), link(status: .removed), link(status: .unknown),
                        link(owner: nil), link(owner: CKCurrentUserDefaultName)] {
            XCTAssertThrowsError(try invalid.verify(expectedContainer: container))
        }
    }

    func testPersonalInvitationIsPrivateAndRejectsTheLabAndSampleZones() throws {
        let scope = CloudConfiguration.productionPersonal
        let zone = CKRecordZone.ID(zoneName: scope.zoneName, ownerName: CKCurrentUserDefaultName)
        let share = CloudKitZone.makeInvitation(zone: zone, lab: false)
        XCTAssertEqual(share.publicPermission, .none)
        XCTAssertEqual(share.recordID.recordName, CKRecordNameZoneWideShare)
        let policy = InvitationPolicy(containerID: CloudConfiguration.containerID, shareID: share.recordID,
                                      publicPermission: share.publicPermission, role: .privateUser,
                                      permission: .readWrite, status: .pending, owner: "fictionalOwner")
        XCTAssertEqual(try policy.verify(expectedContainer: CloudConfiguration.containerID,
                                         expectedZone: scope.zoneName), "fictionalOwner")
        XCTAssertThrowsError(try policy.verify(expectedContainer: CloudConfiguration.containerID,
                                                expectedZone: CloudConfiguration.labZone))
        XCTAssertThrowsError(try policy.verify(expectedContainer: CloudConfiguration.containerID,
                                                expectedZone: SampleClock.zoneName))
    }

    @MainActor
    func testPersonalInvitationOnlyCallsAcceptanceOnceForPendingPrivateReadWritePermission() async throws {
        let config = CloudConfiguration.productionPersonal
        let zone = CKRecordZone.ID(zoneName: config.zoneName, ownerName: "owner")
        let share = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zone)
        var accepts = 0
        for status in [CKShare.ParticipantAcceptanceStatus.pending, .accepted, .removed] {
            let link = InvitationPolicy(containerID: CloudConfiguration.containerID, shareID: share,
                                        publicPermission: .none, role: .privateUser, permission: .readWrite,
                                        status: status, owner: "owner")
            do {
                let owner = try await link.acceptIfNeeded(expectedContainer: CloudConfiguration.containerID,
                                                          expectedZone: config.zoneName) { accepts += 1 }
                XCTAssertNotEqual(status, .removed)
                XCTAssertEqual(owner, "owner")
            } catch CloudFailure.invalidInvitation {
                XCTAssertEqual(status, .removed)
            }
            XCTAssertEqual(accepts, 1)
        }
    }

    @MainActor
    func testColdLaunchWarmSceneApplicationAndPastedInvitationWaitForReview() async {
        let inbox = CloudInbox<String>(configuration: .productionPersonal)
        let offline = CloudInbox<String>(configuration: .offline)
        for route in [InvitationSource.coldLaunch, .runningScene, .application, .pastedLink] {
            inbox.receive("invitation", via: route)
            offline.receive("invitation", via: route)
            XCTAssertNil(offline.pending)
            XCTAssertEqual(inbox.source, route)
            XCTAssertEqual(inbox.pending, "invitation")
            inbox.pending = nil
            XCTAssertNil(inbox.pending)
        }
    }

    @MainActor
    func testColdAndWarmReviewWaitForTheInvitedOwnerWithoutReaccepting() async throws {
        let config = CloudConfiguration.productionPersonal
        let invited = CKRecordZone.ID(zoneName: config.zoneName, ownerName: "owner")
        let unrelated = CKRecordZone.ID(zoneName: config.zoneName, ownerName: "other")
        let inbox = CloudInbox<InvitationPolicy>(configuration: config)
        var accepts = 0
        for source in [InvitationSource.coldLaunch, .runningScene] {
            let invitation = InvitationPolicy(
                containerID: CloudConfiguration.containerID,
                shareID: CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: invited),
                publicPermission: .none, role: .privateUser, permission: .readWrite,
                status: source == .coldLaunch ? .pending : .accepted, owner: invited.ownerName
            )
            inbox.receive(invitation, via: source)
            await Task.yield() // The UI can attach after cold-launch delivery.
            XCTAssertEqual(inbox.source, source)
            let reviewed = try XCTUnwrap(inbox.pending)
            let owner = try await reviewed.acceptIfNeeded(
                expectedContainer: CloudConfiguration.containerID, expectedZone: config.zoneName
            ) { accepts += 1 }
            var reads = 0
            var waits = 0
            let selected = try await InvitationZoneLookup.resolve(
                owner: owner, zoneName: config.zoneName, wait: { _ in waits += 1 }
            ) {
                reads += 1
                return reads < 3 ? [unrelated] : [unrelated, invited]
            }
            XCTAssertEqual(selected, invited)
            XCTAssertEqual(reads, 3)
            XCTAssertEqual(waits, 2)
            XCTAssertEqual(accepts, 1)
            inbox.pending = nil
        }
    }

    @MainActor
    func testRetryAfterAcceptanceOnlyReusesTheExactSuccessfulReviewAndAccount() async throws {
        let receipt = AcceptanceReceipt<NSObject>()
        let first = NSObject()
        let other = NSObject()
        var writes = 0
        do {
            try await receipt.submit(first, account: "A") {
                writes += 1
                throw CloudFailure.unavailable
            }
            XCTFail("A failed accept cannot count as a receipt")
        } catch CloudFailure.unavailable {}
        try await receipt.submit(first, account: "A") { writes += 1 }
        try await receipt.submit(first, account: "A") { XCTFail("Do not replay a successful accept") }
        try await receipt.submit(first, account: "B") { writes += 1 }
        try await receipt.submit(other, account: "B") { writes += 1 }
        receipt.clear()
        try await receipt.submit(other, account: "B") { writes += 1 }
        XCTAssertEqual(writes, 5)
    }

    func testMissingAndAmbiguousSharedZonesNeverSelectAnotherOwner() async throws {
        let name = CloudConfiguration.productionPersonal.zoneName
        let a = CKRecordZone.ID(zoneName: name, ownerName: "a")
        let b = CKRecordZone.ID(zoneName: name, ownerName: "b")
        let sample = CKRecordZone.ID(zoneName: SampleClock.zoneName, ownerName: "owner")
        for owner in ["owner", nil] {
            var reads = 0
            do {
                _ = try await InvitationZoneLookup.resolve(owner: owner, zoneName: name, wait: { _ in }) {
                    reads += 1
                    return [a, b, sample]
                }
                XCTFail("Cannot infer consent to use another history")
            } catch CloudFailure.invalidInvitation {}
            XCTAssertEqual(reads, owner == nil ? 1 : 3)
        }
        let reconnected = try await InvitationZoneLookup.resolve(owner: nil, zoneName: name) { [sample, b] }
        XCTAssertEqual(reconnected, b)
    }

    @MainActor
    func testDeniedAcceptancePropagatesWithoutRetryOrGrantingAccess() async throws {
        let name = CloudConfiguration.productionPersonal.zoneName
        let zone = CKRecordZone.ID(zoneName: name, ownerName: "owner")
        let id = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zone)
        var accepts = 0
        for permission in [CKShare.ParticipantPermission.readOnly, .readWrite] {
            let invitation = InvitationPolicy(containerID: container, shareID: id, publicPermission: .none,
                                              role: .privateUser, permission: permission, status: .pending,
                                              owner: zone.ownerName)
            do {
                _ = try await invitation.acceptIfNeeded(expectedContainer: container, expectedZone: name) {
                    accepts += 1
                    throw NSError(domain: CKErrorDomain, code: CKError.Code.permissionFailure.rawValue)
                }
                XCTFail("Refused and read-only invitations must never grant access")
            } catch CloudFailure.invalidInvitation {
                XCTAssertEqual(permission, .readOnly)
                XCTAssertEqual(accepts, 0)
            } catch {
                XCTAssertEqual(permission, .readWrite)
                XCTAssertEqual((error as NSError).domain, CKErrorDomain)
                XCTAssertEqual((error as NSError).code, CKError.Code.permissionFailure.rawValue)
            }
        }
        XCTAssertEqual(accepts, 1)
    }

    func testPastedLinksAreConfinedToICloudAndNeverBecomeProofOfAccess() {
        XCTAssertNotNil(InvitationPolicy.privateURL(" https://www.icloud.com/share/fictional \n"))
        for input in ["", "https://malicious.example", "http://www.icloud.com/abc", "https://noticloud.com/abc",
                      "https://icloud.com.example", "https://icloud.com@invalid.example", "file:///tmp/test"] {
            XCTAssertNil(InvitationPolicy.privateURL(input))
        }
    }
}
#endif
