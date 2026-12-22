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

    func testPastedLinksAreConfinedToICloudAndNeverBecomeProofOfAccess() {
        XCTAssertNotNil(InvitationPolicy.privateURL(" https://www.icloud.com/share/fictional \n"))
        for input in ["", "https://malicious.example", "http://www.icloud.com/abc", "https://noticloud.com/abc",
                      "https://icloud.com.example", "https://icloud.com@invalid.example", "file:///tmp/test"] {
            XCTAssertNil(InvitationPolicy.privateURL(input))
        }
    }
}
#endif
