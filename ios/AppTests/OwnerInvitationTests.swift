import CloudKit
import XCTest
@testable import MilkTap

/// Only exercise the invitation operation. No CKContainer, Apple Account,
/// real contact, system sharing sheet or actual retry delay is involved.
final class OwnerInvitationTests: XCTestCase {
    private let pending = PartnerInfo(shareTag: "one", name: nil, accepted: false,
                                      url: URL(string: "https://www.icloud.com/share/fixture"))
    private let partial = PartnerInfo(shareTag: "one", name: nil, accepted: false, url: nil)

    func testActivityCompletionIsScopedToTheCurrentPendingShare() throws {
        var state = InvitationState()
        state.finish(pending, present: true)
        let first = try XCTUnwrap(state.delivery)
        XCTAssertFalse(state.waitingForPartner)
        state.completeDelivery(id: first.id, completed: false)
        XCTAssertFalse(state.waitingForPartner)
        XCTAssertEqual(state.partner, pending)
        state.send()
        let retry = try XCTUnwrap(state.delivery)
        state.completeDelivery(id: first.id, completed: true)
        XCTAssertEqual(state.delivery?.id, retry.id)
        XCTAssertFalse(state.waitingForPartner)
        state.completeDelivery(id: retry.id, completed: true)
        state.observe(pending)
        XCTAssertTrue(state.waitingForPartner)
        XCTAssertEqual(state.status, .pending)
        XCTAssertNil(state.delivery)
        state.send()
        let previous = try XCTUnwrap(state.delivery)
        state.observe(PartnerInfo(shareTag: "different", name: nil, accepted: false, url: pending.url))
        state.completeDelivery(id: previous.id, completed: true)
        XCTAssertFalse(state.waitingForPartner)
        state.observe(PartnerInfo(shareTag: "accepted", name: nil, accepted: true, url: nil))
        XCTAssertEqual(state.status, .connected)
        XCTAssertNil(state.delivery)
    }

    @MainActor
    func testFinalAccountRecheckCannotBeReportedAsShareSave() async throws {
        let service = InvitationService()
        service.recheckError = NSError(domain: CKErrorDomain, code: CKError.Code.invalidArguments.rawValue)
        do {
            _ = try await service.create()
            XCTFail("A failed account check must prevent submission")
        } catch {
            XCTAssertEqual((error as? CKError)?.code, .invalidArguments)
            XCTAssertEqual(service.stages.last, .account)
            XCTAssertFalse(service.stages.contains(.save))
            XCTAssertEqual(service.writes, 0)
        }
    }

    @MainActor
    func testUsableSavedShareIsReturnedWithoutRefetchAndCanBeSentAgain() async throws {
        let service = InvitationService()
        service.saved = .success(pending)
        let result = try await service.create()
        XCTAssertEqual(result, pending)
        XCTAssertEqual(service.events, [.verify, .read, .lookup, .verify, .save])
        XCTAssertEqual(service.observations, [pending])
        XCTAssertEqual(service.stages.suffix(3), [.lookup, .save, .prepare])

        var state = InvitationState()
        state.finish(result, present: true)
        let first = try XCTUnwrap(state.delivery)
        XCTAssertEqual(first.url, pending.url)
        state.delivery = nil
        XCTAssertEqual(state.status, .pending)
        state.send()
        let second = try XCTUnwrap(state.delivery)
        XCTAssertEqual(second.url, first.url)
        XCTAssertNotEqual(second.id, first.id)
        XCTAssertEqual(service.writes, 1)
    }

    @MainActor
    func testMissingSavedShareThenDelayedParticipantAndLinkOnlyRetryReads() async throws {
        let service = InvitationService()
        service.reads = [.success(nil), .failure(InvitationProblem.notReady), .success(partial), .success(pending)]
        let result = try await service.create("+1 202 555 0100")
        XCTAssertEqual(result, pending)
        XCTAssertEqual(service.observations, [partial])
        XCTAssertEqual(service.writes, 1)
        XCTAssertEqual(service.events.suffix(7), [.save, .wait, .read, .wait, .read, .wait, .read])
    }

    func testRefreshRetainsLinkOnlyForSamePendingRevision() {
        var state = InvitationState()
        state.finish(pending, present: true)
        state.observe(partial)
        XCTAssertEqual(state.partner?.invitationURL, pending.url)
        XCTAssertEqual(state.delivery?.url, pending.url)

        state.observe(PartnerInfo(shareTag: "two", name: nil, accepted: false, url: nil))
        XCTAssertNil(state.delivery)
        XCTAssertNil(state.partner?.invitationURL)
        state.send()
        XCTAssertEqual(state.status, .failed)
        XCTAssertNil(state.delivery)

        state.finish(pending, present: true)
        state.observe(PartnerInfo(shareTag: "two", name: nil, accepted: true, url: nil))
        XCTAssertEqual(state.status, .connected)
        XCTAssertNil(state.delivery)
        XCTAssertNil(state.partner?.invitationURL)
    }

    @MainActor
    func testPartialSaveSurvivesMissingReadAndRecoversOnSecondRetry() async throws {
        let service = InvitationService()
        service.saved = .success(partial)
        service.reads = [.success(nil), .success(nil), .success(pending)]
        let result = try await service.create()
        XCTAssertEqual(result.invitationURL, pending.url)
        XCTAssertEqual(service.observations, [partial])
        XCTAssertEqual(service.events.suffix(5), [.save, .wait, .read, .wait, .read])
        XCTAssertEqual(service.writes, 1)
    }

    @MainActor
    func testExhaustedPreparationRetainsPartialForCancellationAndExplainsFailure() async throws {
        for saved in [partial, nil] {
            let service = InvitationService()
            service.saved = .success(saved)
            service.reads = Array(repeating: .success(nil), count: 4)
            do {
                _ = try await service.create()
                XCTFail("No usable invitation was returned")
            } catch let problem as InvitationProblem {
                XCTAssertEqual(problem, saved == nil ? .notReady : .missingURL)
                XCTAssertEqual(service.stages.last, .prepare)
                XCTAssertEqual(service.observations, [saved].compactMap { $0 })
                XCTAssertEqual(service.events.filter { $0 == .wait }.count, 3)
                XCTAssertEqual(service.events.filter { $0 == .read }.count, 4)
                XCTAssertEqual(service.writes, 1)
            }
        }
    }

    @MainActor
    func testInvalidContactMissingAccountAndSelfNeverReachSave() async throws {
        let invalid = InvitationService()
        do {
            _ = try await invalid.create("bad@")
            XCTFail("Invalid input should fail locally")
        } catch InvitationProblem.invalidContact {}
        XCTAssertTrue(invalid.events.isEmpty)

        for isOwner in [true, false] {
            let service = InvitationService()
            service.identity = InvitationIdentity(hasAccount: isOwner, isOwner: isOwner)
            do {
                _ = try await service.create()
                XCTFail("An eligible second account is required")
            } catch let problem as InvitationProblem {
                XCTAssertEqual(problem, isOwner ? .myself : .notFound)
                XCTAssertEqual(service.stages.last, .lookup)
                XCTAssertEqual(service.events, [.verify, .read, .lookup])
            }
        }
    }

    @MainActor
    func testRestartRecoversPendingOrConnectedShareAndBlocksDuplicateCreation() async throws {
        let connected = PartnerInfo(shareTag: "two", name: nil, accepted: true, url: nil)
        for existing in [pending, connected] {
            let service = InvitationService()
            service.reads = [.success(existing), .success(existing)]
            let recovered = try await service.operation.recover()
            XCTAssertEqual(recovered, existing)
            do {
                _ = try await service.create("different@example.org")
                XCTFail("The existing share must be reviewed before inviting someone else")
            } catch InvitationProblem.existing {}
            XCTAssertEqual(service.observations, [existing])
            XCTAssertEqual(service.events, [.read, .verify, .read])
        }
    }

    @MainActor
    func testProvisionalShareReferenceFollowedByEmptyReadCannotTriggerAnotherSave() async throws {
        let service = InvitationService()
        service.reads = [.failure(InvitationProblem.notReady), .success(nil), .success(pending)]
        do {
            _ = try await service.create()
            XCTFail("An existing share should have been recovered")
        } catch InvitationProblem.existing {}
        XCTAssertEqual(service.observations, [pending])
        XCTAssertFalse(service.events.contains(.lookup))
        XCTAssertEqual(service.writes, 0)
    }

    @MainActor
    func testAnOwnerOnlyShareMustBeStableBeforeItCanBeReused() async throws {
        let empty = InvitationReadIssue.ownerOnly("same")
        let hidden = InvitationService()
        hidden.reads = [.failure(empty), .failure(empty), .success(pending)]
        do {
            _ = try await hidden.create()
            XCTFail("A temporarily missing guest cannot authorise another invitation")
        } catch InvitationProblem.existing {}
        XCTAssertEqual(hidden.observations, [pending])
        XCTAssertEqual(hidden.writes, 0)

        let changed = InvitationService()
        changed.reads = [.failure(empty), .failure(empty), .failure(empty), .failure(InvitationReadIssue.ownerOnly("other"))]
        do {
            _ = try await changed.create()
            XCTFail("A changing empty share must not be modified")
        } catch InvitationProblem.notReady {}
        XCTAssertEqual(changed.writes, 0)

        let vacant = InvitationService()
        vacant.reads = Array(repeating: .failure(empty), count: 4)
        vacant.saved = .success(pending)
        let created = try await vacant.create()
        XCTAssertEqual(created, pending)
        XCTAssertEqual(vacant.writes, 1)
    }

    @MainActor
    func testServerCollisionRecoversCompetingShareAndNetworkLossNeverRepeatsWrite() async throws {
        for code in [CKError.Code.serverRecordChanged, .networkFailure] {
            let service = InvitationService()
            service.reads = [.success(nil), .success(pending)]
            service.saved = .failure(NSError(domain: CKErrorDomain, code: code.rawValue))
            do {
                _ = try await service.create()
                XCTFail("An unconfirmed save cannot be presented as a new invitation")
            } catch {
                XCTAssertEqual((error as NSError).domain, CKErrorDomain)
                XCTAssertEqual((error as NSError).code, code.rawValue)
            }
            XCTAssertEqual(service.writes, 1)
            XCTAssertEqual(service.observations, code == .serverRecordChanged ? [pending] : [])
        }
    }

    @MainActor
    func testPrivateShareValidationFailureImmediatelyStopsRecovery() async throws {
        let service = InvitationService()
        service.reads = [.success(nil), .failure(InvitationProblem.invalidShare), .success(pending)]
        do {
            _ = try await service.create()
            XCTFail("Invalid sharing permissions must never be retried as missing information")
        } catch InvitationProblem.invalidShare {}
        XCTAssertEqual(service.events.suffix(3), [.save, .wait, .read])
        XCTAssertTrue(service.observations.isEmpty)
        XCTAssertNil(PartnerInfo(shareTag: "one", name: nil, accepted: false,
                                 url: URL(string: "https://example.org/unsafe")).invitationURL)
    }
}

@MainActor
final class InvitationService: OwnerInvitationTransport {
    enum Event { case verify, read, lookup, save, wait }

    var reads: [Result<PartnerInfo?, Error>] = [.success(nil)]
    var saved: Result<PartnerInfo?, Error> = .success(nil)
    var identity = InvitationIdentity(hasAccount: true, isOwner: false)
    var recheckError: Error?
    var onCancel: ((String) throws -> Void)?
    private(set) var events: [Event] = []
    private(set) var observations: [PartnerInfo] = []
    private(set) var stages: [InvitationStage] = []
    var writes: Int { events.filter { $0 == .save }.count }

    var operation: OwnerInvitation {
        OwnerInvitation(transport: self, wait: { delay in
            XCTAssertGreaterThan(delay, .zero)
            self.events.append(.wait)
        })
    }

    func create(_ address: String = "partner@example.org") async throws -> PartnerInfo {
        try await operation.create(address, progress: { self.stages.append($0) },
                                   observed: { self.observations.append($0) })
    }

    func verify() async throws {
        events.append(.verify)
        if events.contains(.lookup), let recheckError { throw recheckError }
    }

    func read() async throws -> PartnerInfo? {
        events.append(.read)
        guard !reads.isEmpty else {
            XCTFail("Unexpected extra share fetch")
            throw InvitationProblem.invalidShare
        }
        return try reads.removeFirst().get()
    }

    func lookup(_ contact: InvitationContact) async throws -> InvitationIdentity {
        events.append(.lookup)
        return identity
    }

    func save() async throws -> PartnerInfo? {
        events.append(.save)
        return try saved.get()
    }

    func cancel(expectedTag: String) async throws {
        guard let onCancel else { return XCTFail("Unexpected attempt to cancel a share") }
        try onCancel(expectedTag)
    }
}
