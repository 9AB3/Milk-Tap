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
        for stage in [InvitationStage.queued, .account, .zone, .lookup, .save, .prepare, .recover, .cancel, .accept, .sync] {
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
            (.missingEntitlement, .account, "contact support"),
            (.badContainer, .account, "contact support"),
            (.badDatabase, .account, "contact support"),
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

    func testProductionInvalidArgumentsWithoutEvidenceRemainsUnexplained() {
        let error = cloud(.invalidArguments, info: [
            NSLocalizedDescriptionKey: "Rejected cloudkit.share, no reason supplied",
            "Unverified": "Did not find record type: cloudkit.share"
        ])
        let failure = InvitationFailure(error, stage: .save, configuration: .productionPersonal)
        for item in ["Stage · Create invitation", "Environment · Production", "Database · Private",
                     "Record type · cloudkit.share", "CKError 12 (invalidArguments)", "Unknown CloudKit rejection"] {
            XCTAssertTrue(failure.details.contains(item))
        }
        XCTAssertTrue(failure.isUnexplainedInvalidArguments)
        XCTAssertFalse(failure.details.contains("Missing"))
        XCTAssertFalse(failure.details.contains("hierarchy"))
        XCTAssertFalse(InvitationFailure(error, stage: .lookup).isUnexplainedInvalidArguments)
        XCTAssertFalse(InvitationFailure(error, stage: .sync, record: .head).isUnexplainedInvalidArguments)

        let verified = failure.withHierarchyConflict()
        XCTAssertTrue(verified.details.hasPrefix(failure.details))
        XCTAssertTrue(verified.details.contains("Existing shared hierarchy"))
        XCTAssertFalse(verified.isUnexplainedInvalidArguments)
        XCTAssertEqual(verified.withHierarchyConflict(), verified)

        let explicit = cloud(.invalidArguments, info: [
            NSLocalizedFailureReasonErrorKey: "Record zone contains one or more shared hierarchies."
        ])
        let conflict = InvitationFailure(explicit, stage: .save, configuration: .productionPersonal)
        XCTAssertTrue(conflict.details.contains("Existing shared hierarchy"))
        XCTAssertFalse(conflict.isUnexplainedInvalidArguments)
    }

    func testNestedProductionShareTypeFailureRetainsCodesOnly() {
        let secret = "person@example.org https://icloud.com/share/link.private 000111222 private-feed"
        for signature in ["Did not find record type: cloudkit.share",
                          "Cannot create new type 'cloudkit.share' in production schema"] {
            let internalError = NSError(domain: "CKInternalErrorDomain", code: 2006, userInfo: [
                NSLocalizedFailureReasonErrorKey: signature, NSDebugDescriptionErrorKey: secret
            ])
            let invalid = cloud(.invalidArguments, info: [NSUnderlyingErrorKey: internalError])
            let partial = cloud(.partialFailure, info: [
                CKPartialErrorsByItemIDKey: [secret: invalid, "another": cloud(.batchRequestFailed)],
                NSLocalizedDescriptionKey: secret
            ])
            let root = cloud(.serverRejectedRequest, info: [NSMultipleUnderlyingErrorsKey: [partial]])
            let failure = InvitationFailure(root, stage: .save, configuration: .productionPersonal)
            for item in ["serverRejectedRequest", "partialFailure", "invalidArguments",
                         "CKInternalError 2006", "Missing cloudkit.share record type"] {
                XCTAssertTrue(failure.details.contains(item))
            }
            XCTAssertFalse(failure.isUnexplainedInvalidArguments)
            XCTAssertEqual(failure.withHierarchyConflict(), failure)
            for raw in secret.split(separator: " ") {
                XCTAssertFalse(String(reflecting: failure).contains(raw))
            }
        }
    }

    func testUnexpectedSourcesAndUnrelatedTypesDoNotDiagnoseSharingSchema() {
        let nonCloud = NSError(domain: "sender-address", code: 2006, userInfo: [
            NSLocalizedDescriptionKey: "Did not find record type: cloudkit.share"
        ])
        let cases = [nonCloud, cloud(.invalidArguments, info: [NSUnderlyingErrorKey: nonCloud]),
                     cloud(.invalidArguments, info: [NSLocalizedDescriptionKey: "cloudkit.share not found"]),
                     cloud(.invalidArguments, info: [NSLocalizedDescriptionKey: "Did not find record type: personal.contact"]),
                     cloud(.invalidArguments, info: [NSLocalizedDescriptionKey: "Did not find record type: cloudkit.share@example.org"])]
        for error in cases {
            let failure = InvitationFailure(error, stage: .save, configuration: .productionPersonal)
            for text in ["Missing", "personal.contact", "example.org", "sender-address", "2006"] {
                XCTAssertFalse(failure.details.contains(text))
            }
        }
    }

    func testSyncDiagnosisUsesActualEnvironmentDatabaseAndRecordType() {
        let error = cloud(.serverRejectedRequest, info: [
            NSLocalizedDescriptionKey: "Did not find record type: MilkTapFeedingDay"
        ])
        let failure = InvitationFailure(error, stage: .sync, configuration: .productionPersonal,
                                        scope: .sharedDatabase, record: .feedingDay)
        for item in ["Missing production schema", "Database · Shared", "Record type · MilkTapFeedingDay"] {
            XCTAssertTrue(failure.details.contains(item))
        }
        XCTAssertFalse(failure.details.contains("cloudkit.share"))
        let lab = InvitationFailure(error, stage: .sync, configuration: .developmentLab,
                                    scope: .privateDatabase, record: .feedingDay)
        XCTAssertTrue(lab.details.contains("Development"))
        XCTAssertFalse(lab.details.localizedCaseInsensitiveContains("production"))
        let offline = InvitationFailure(InvitationProblem.configuration, stage: .account, configuration: .offline)
        XCTAssertTrue(offline.details.contains("Offline"))
        XCTAssertFalse(offline.details.contains("Record type"))
        let accepted = InvitationFailure(cloud(.permissionFailure), stage: .accept)
        XCTAssertTrue(accepted.details.contains("Database · Shared"))
        XCTAssertTrue(accepted.details.contains("Permission failure"))
    }

    func testConnectionAndAccountDiagnosticsDoNotExposeUnderlyingURLs() {
        let urlError = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut,
                               userInfo: [NSURLErrorFailingURLStringErrorKey: "https://icloud.com/share/private-token"])
        let network = cloud(.serverRejectedRequest, info: [NSUnderlyingErrorKey: urlError])
        let interrupted = InvitationFailure(network, stage: .save)
        XCTAssertTrue(interrupted.details.contains("URLError -1001"))
        XCTAssertTrue(interrupted.details.contains("Network failure"))
        XCTAssertFalse(String(reflecting: interrupted).contains("private-token"))
        for (code, reason) in [(CKError.Code.missingEntitlement, "Missing CloudKit entitlement"),
                               (.badContainer, "Unknown or unauthorised container"),
                               (.notAuthenticated, "iCloud account unavailable"),
                               (.serverRecordChanged, "Existing share conflict"),
                               (.participantMayNeedVerification, "Participant verification required")] {
            XCTAssertTrue(InvitationFailure(cloud(code), stage: .save).details.contains(reason))
        }
    }

    func testZoneAndShareValidationAreDistinctFromCloudKitRejections() {
        for (problem, reason) in [(InvitationProblem.incorrectOwner, "Incorrect record owner"),
                                  (.invalidZone, "Invalid record zone"),
                                  (.sharingUnsupported, "Zone-wide sharing unavailable"),
                                  (.invalidParticipant, "Invalid participant"),
                                  (.invalidConfiguration, "Invalid share configuration"),
                                  (.hierarchyConflict, "Existing shared hierarchy")] {
            let failure = InvitationFailure(problem, stage: .zone)
            XCTAssertTrue(failure.details.contains(reason))
            XCTAssertFalse(failure.details.contains("CKError"))
        }
    }

    func testFullSessionBatchHasStableSafeDiagnosticsAndBoundedDepth() {
        var records = [String: NSError]()
        for index in 0..<80 { records["secret-\(index)"] = cloud(.batchRequestFailed) }
        records["secret-head"] = cloud(.permissionFailure)
        func read(_ records: [String: NSError]) -> InvitationFailure {
            let root = cloud(.partialFailure, info: [CKPartialErrorsByItemIDKey: records])
            return InvitationFailure(root, stage: .sync)
        }
        let failure = read(records)
        XCTAssertEqual(failure, read(Dictionary(uniqueKeysWithValues: records.reversed())))
        XCTAssertTrue(failure.details.contains("Permission failure"))
        XCTAssertFalse(failure.details.contains("secret-"))
        var deep = cloud(.permissionFailure)
        for _ in 0..<50 { deep = cloud(.partialFailure, info: [NSUnderlyingErrorKey: deep]) }
        let bounded = InvitationFailure(deep, stage: .save)
        XCTAssertTrue(bounded.details.contains("Additional errors omitted"))
        XCTAssertFalse(bounded.details.contains("Permission failure"))
    }
}
