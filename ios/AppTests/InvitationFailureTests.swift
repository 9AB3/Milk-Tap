import CloudKit
import XCTest
@testable import MilkTap

final class InvitationFailureTests: XCTestCase {
    private func cloud(_ code: CKError.Code, info: [String: Any] = [:]) -> NSError {
        NSError(domain: CKErrorDomain, code: code.rawValue, userInfo: info)
    }

    func testContactValidationKeepsAccountAliasesAndInternationalPrefix() throws {
        XCTAssertEqual(try InvitationContact("  Parent+alias@example.org\n"), .email("Parent+alias@example.org"))
        XCTAssertEqual(try InvitationContact("+61 400 000 000"), .phone("+61400000000"))
        XCTAssertEqual(try InvitationContact(" (02) 0000-0000 "), .phone("0200000000"))
        XCTAssertEqual(try InvitationContact("+1\u{00A0}555\u{202F}010\u{2011}1234"), .phone("+15550101234"))
        for input in ["", " ", "@example.org", "bad@", "bad@address", ".start@example.org", "end.@example.org",
                      "a..b@example.org", "bad @example.org", "bad@example..org", "bad@-example.org",
                      "bad@@example.org", "bad@example.org\nother", "123", "++61000000000", "+00123456789",
                      "1234567890123456", "+1 555 010 1234 ext.12", "abc0123456789"] {
            XCTAssertThrowsError(try InvitationContact(input)) { error in
                XCTAssertEqual(error as? InvitationProblem, .invalidContact)
            }
        }
    }

    func testEveryStageHasAnActionableSafeFallbackAndKeepsItsStage() {
        let error = NSError(domain: "untrusted", code: 864209)
        for stage in [InvitationStage.queued, .account, .lookup, .save, .prepare, .recover, .cancel, .accept] {
            let failure = InvitationFailure(error, stage: stage)
            XCTAssertFalse(failure.message.isEmpty)
            XCTAssertEqual(failure.stage, stage)
            XCTAssertTrue(failure.details.contains(stage.title))
            XCTAssertFalse(failure.details.contains("864209"))
            XCTAssertEqual(InvitationFailure(failure, stage: .queued), failure)
        }
        XCTAssertEqual(InvitationStage.lookup.progress, "Finding Apple Account…")
        XCTAssertEqual(InvitationStage.save.progress, "Creating private invitation…")
        XCTAssertEqual(InvitationStage.prepare.progress, "Preparing invitation…")
    }

    func testCloudFailuresPointToTheRightRecoveryAndNeverIncludeServerText() {
        let cases: [(CKError.Code, InvitationStage, String)] = [
            (.unknownItem, .lookup, "Apple Account not found"),
            (.unknownItem, .accept, "invited Apple Account"),
            (.invalidArguments, .lookup, "valid Apple Account"),
            (.permissionFailure, .save, "permission"),
            (.networkUnavailable, .save, "connection"),
            (.zoneNotFound, .account, "iCloud history"),
            (.userDeletedZone, .save, "iCloud history"),
            (.notAuthenticated, .lookup, "Apple Account in Settings"),
            (.missingEntitlement, .account, "TestFlight"),
            (.badContainer, .account, "TestFlight"),
            (.badDatabase, .account, "TestFlight"),
            (.alreadyShared, .save, "already exists"),
            (.serverRejectedRequest, .save, "couldn’t confirm")
        ]
        for (code, stage, advice) in cases {
            let error = cloud(code, info: [NSLocalizedDescriptionKey: "never-display"])
            let failure = InvitationFailure(error, stage: stage)
            XCTAssertTrue(failure.message.localizedCaseInsensitiveContains(advice), "Unexpected advice for \(code)")
            XCTAssertTrue(failure.details.contains("CKError \(code.rawValue)"))
            XCTAssertFalse(String(reflecting: failure).contains("never-display"))
        }
    }

    func testNestedPartialFailuresExposeOnlyTheUnderlyingCode() {
        let secrets = ["someone@example.org", "+15550101234", "https://icloud.com/share/test-secret",
                       "PRIVATE-ACCOUNT-ID", "PRIVATE-TOKEN", "feed-record-content"]
        let collision = cloud(.serverRecordChanged, info: [NSLocalizedDescriptionKey: secrets.joined()])
        let child = cloud(.partialFailure, info: [CKPartialErrorsByItemIDKey: [secrets[0]: collision]])
        let parent = cloud(.partialFailure, info: [
            CKPartialErrorsByItemIDKey: [secrets[3]: child, secrets[2]: cloud(.batchRequestFailed)],
            NSLocalizedFailureReasonErrorKey: secrets.joined()
        ])
        let failure = InvitationFailure(parent, stage: .save)
        XCTAssertTrue(InvitationFailure.isExistingShare(parent))
        XCTAssertFalse(InvitationFailure.isExistingShare(cloud(.networkFailure)))
        XCTAssertTrue(failure.details.contains("CKError \(CKError.Code.serverRecordChanged.rawValue)"))
        for secret in secrets { XCTAssertFalse(String(reflecting: failure).contains(secret)) }
    }

    func testLocalInvitationProblemsDoNotCollapseIntoOneUnknownError() {
        let failures: [(Error, InvitationStage, String)] = [
            (InvitationProblem.myself, .lookup, "invite yourself"),
            (InvitationProblem.missingURL, .prepare, "invitation link"),
            (InvitationProblem.notReady, .recover, "verify the invitation"),
            (InvitationProblem.invalidShare, .prepare, "private access"),
            (InvitationProblem.paused, .account, "Enable iCloud sync"),
            (InvitationProblem.timedOut, .save, "too long"),
            (CloudFailure.wrongAccount, .account, "original account"),
            (CloudFailure.privateZoneMissing, .save, "iCloud history"),
            (CancellationError(), .queued, "interrupted")
        ]
        for (error, stage, advice) in failures {
            let failure = InvitationFailure(error, stage: stage)
            XCTAssertTrue(failure.message.contains(advice))
            XCTAssertFalse(failure.details.contains("CKError"))
        }
    }
}
