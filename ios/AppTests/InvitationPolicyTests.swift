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

    func testPastedLinksAreConfinedToICloudAndNeverBecomeProofOfAccess() {
        XCTAssertNotNil(InvitationPolicy.privateURL(" https://www.icloud.com/share/fictional \n"))
        for input in ["", "https://malicious.example", "http://www.icloud.com/abc", "https://noticloud.com/abc",
                      "https://icloud.com.example", "https://icloud.com@invalid.example", "file:///tmp/test"] {
            XCTAssertNil(InvitationPolicy.privateURL(input))
        }
    }
}
#endif
