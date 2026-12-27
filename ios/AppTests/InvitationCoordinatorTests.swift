import CloudKit
import XCTest
@testable import MilkTap

/// Exercise the coordinator's real queue, interruption and delivery state.
/// The temporary store uses an offline filename, so refresh only drains scheduled work.
final class InvitationCoordinatorTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let contact = " partner@example.org "
    private let pending = PartnerInfo(shareTag: "saved", name: nil, accepted: false,
                                      url: URL(string: "https://www.icloud.com/share/fixture"))

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    @MainActor
    private func coordinator() -> CloudCoordinator {
        let store = TrackerStore(fileURL: directory.appendingPathComponent("invitation-test.json"))
        return CloudCoordinator(store: store)
    }

    @MainActor
    private func connectedGuest() throws -> CloudCoordinator {
        let cloud = coordinator()
        let binding = SyncBinding(accountID: "guest", zoneName: SyncBinding.personalZone,
                                  ownerName: "owner", shared: true)
        try cloud.store.update {
            try $0.joinSharedHistory(binding, includeLocal: false)
            $0.choosePrivacy(true)
            try $0.apply(.start(.left))
        }
        return cloud
    }

    @MainActor
    func testAccountStatusChangesPreservePendingTimerAndNeverReplayStaleWork() async throws {
        let cloud = try connectedGuest()
        let before = try cloud.store.read()
        var checks = 0
        cloud.scheduleSync { XCTFail("Superseded sync ran") }
        cloud.accountChanged {
            checks += 1
            throw CloudFailure.unavailable
        }
        await cloud.refresh()
        XCTAssertEqual(checks, 1)
        XCTAssertEqual(try cloud.store.read(), before)
        XCTAssertTrue(cloud.issue?.contains("Waiting for iCloud") == true)
        cloud.accountChanged { checks += 1 }
        await cloud.refresh()
        XCTAssertEqual(checks, 2)
        XCTAssertNil(cloud.issue)
        XCTAssertNil(cloud.invitation.failure)
        XCTAssertNil(cloud.syncFailure)
        XCTAssertEqual(try coordinator().store.read(), before)
    }

    @MainActor
    func testAccountNotificationLeavesPausedOwnerPausedAndRecoversPartnerStatus() async throws {
        let cloud = coordinator()
        let binding = SyncBinding(accountID: "owner", zoneName: SyncBinding.personalZone,
                                  ownerName: CKCurrentUserDefaultName, shared: false)
        try cloud.store.update { try $0.connect(binding, includeLocal: true) }
        cloud.pause()
        let service = InvitationService()
        let partner = PartnerInfo(shareTag: "saved", name: nil, accepted: true, url: nil)
        service.reads = [.success(partner), .success(partner)]
        for _ in 0..<2 {
            cloud.accountChanged { try await cloud.recoverOwner(service.operation) }
            XCTAssertFalse(cloud.ownerShareChecked)
            await cloud.refresh()
            XCTAssertTrue(cloud.ownerShareChecked)
            XCTAssertEqual(cloud.partner, partner)
            XCTAssertNil(cloud.invitation.failure)
            XCTAssertEqual(try cloud.store.read().binding, binding)
            XCTAssertFalse(try cloud.store.read().syncEnabled)
        }
        XCTAssertEqual(service.writes, 0)
    }

    @MainActor
    func testTemporaryAuthenticationFailureDoesNotRevokePartnerMembership() async throws {
        let cloud = try connectedGuest()
        let before = try cloud.store.read()
        for code in [CKError.Code.notAuthenticated, .accountTemporarilyUnavailable] {
            let nested = NSError(domain: CKErrorDomain, code: CKError.Code.partialFailure.rawValue, userInfo: [
                CKPartialErrorsByItemIDKey: ["session": NSError(domain: CKErrorDomain, code: code.rawValue)]
            ])
            cloud.scheduleSync { throw ZoneWriteFailure(cause: nested, record: .session) }
            await cloud.refresh()
            let failure = try XCTUnwrap(cloud.syncFailure)
            XCTAssertFalse(failure.participantAccessDenied)
            XCTAssertEqual(failure.needsAccountCheck, code == .notAuthenticated)
            XCTAssertEqual(try cloud.store.read(), before)
        }
    }

    @MainActor
    func testConfirmedAccountLossOrRevocationStillHidesSharedTimer() async throws {
        for reason in [CloudFailure.signedOut, .wrongAccount, .removed] {
            let cloud = try connectedGuest()
            cloud.accountChanged { throw reason }
            await cloud.refresh()
            let state = try cloud.store.read()
            XCTAssertNil(state.binding)
            XCTAssertNil(state.active)
            XCTAssertEqual(state.quarantinedChangeCount, 1)
            try FileManager.default.removeItem(at: directory)
        }
    }

    @MainActor
    func testNestedDenialDetachesOnlyTheSharedLogAndPreservesItsPendingWork() async throws {
        let cloud = try connectedGuest()
        let combined = NSError(domain: CKErrorDomain, code: CKError.Code.partialFailure.rawValue, userInfo: [
            CKPartialErrorsByItemIDKey: [
                "head": NSError(domain: CKErrorDomain, code: CKError.Code.batchRequestFailed.rawValue),
                "account": NSError(domain: CKErrorDomain, code: CKError.Code.notAuthenticated.rawValue),
                "session": NSError(domain: CKErrorDomain, code: CKError.Code.permissionFailure.rawValue)
            ]
        ])
        cloud.scheduleSync { throw ZoneWriteFailure(cause: combined, record: .session) }
        await cloud.refresh()
        let after = try cloud.store.read()
        XCTAssertNil(after.binding)
        XCTAssertNil(after.active)
        XCTAssertEqual(after.quarantinedChangeCount, 1)
        let failure = try XCTUnwrap(cloud.syncFailure)
        XCTAssertTrue(failure.participantAccessDenied)
        XCTAssertTrue(failure.details.contains("permissionFailure"))
        XCTAssertTrue(failure.details.contains("Database · Shared"))
        XCTAssertTrue(failure.details.contains("MilkTapSession"))
    }

    @MainActor
    func testCheckingAmbiguousCode12PreservesEvidenceAndDoesNotRetryTheWrite() async throws {
        for conflict in [false, true] {
            let cloud = coordinator()
            let service = InvitationService()
            service.saved = .failure(NSError(domain: CKErrorDomain, code: CKError.Code.invalidArguments.rawValue))
            cloud.submitInvitation(contact) { service.operation }
            await cloud.refresh()
            let original = try XCTUnwrap(cloud.invitation.failure)
            XCTAssertTrue(original.isUnexplainedInvalidArguments)
            service.reads = Array(repeating: .success(nil), count: 4)
            var checks = 0
            cloud.checkInvitation(using: { service.operation }) {
                checks += 1
                return conflict
            }
            await cloud.refresh()
            XCTAssertEqual(checks, 1)
            XCTAssertNotNil(cloud.invitation.checkResult)
            XCTAssertEqual(cloud.invitation.failure, conflict ? original.withHierarchyConflict() : original)
            XCTAssertEqual(cloud.invitationContact, contact)
            XCTAssertEqual(service.writes, 1)
            XCTAssertNil(cloud.invitation.delivery)
        }
    }

    @MainActor
    func testCheckingAfterFailedSaveRecoversExistingLinkWithoutReissuingOrSending() async throws {
        let cloud = coordinator()
        let service = InvitationService()
        service.saved = .failure(NSError(domain: CKErrorDomain, code: CKError.Code.invalidArguments.rawValue))
        cloud.submitInvitation(contact) { service.operation }
        await cloud.refresh()
        let original = try XCTUnwrap(cloud.invitation.failure)
        service.reads = [.failure(NSError(domain: CKErrorDomain, code: CKError.Code.networkFailure.rawValue))]
        cloud.checkInvitation(using: { service.operation }) { XCTFail("No successful read"); return false }
        await cloud.refresh()
        XCTAssertEqual(cloud.invitation.failure, original)
        XCTAssertNotNil(cloud.invitation.checkResult)
        service.reads = [.success(nil), .success(pending)]
        cloud.checkInvitation(using: { service.operation }) { XCTFail("Share recovered"); return false }
        await cloud.refresh()
        XCTAssertEqual(cloud.partner, pending)
        XCTAssertNil(cloud.invitation.delivery)
        XCTAssertNil(cloud.invitation.failure)
        XCTAssertNil(cloud.invitation.checkResult)
        XCTAssertEqual(service.writes, 1)
        cloud.sendInvitation()
        let sheet = try XCTUnwrap(cloud.invitation.delivery)
        cloud.completeDelivery(id: sheet.id, completed: true)
        XCTAssertTrue(cloud.invitation.waitingForPartner)
        XCTAssertNil(cloud.invitation.delivery)
    }

    @MainActor
    func testConfirmedInvitationRunsBetweenRefreshesAndDuplicateTapCannotReplaceIt() async {
        let cloud = coordinator()
        let service = InvitationService()
        service.saved = .success(pending)
        service.reads = [.success(nil), .success(pending)]
        var order: [String] = []
        cloud.scheduleSync {
            await Task.yield()
            order.append("sync")
        }
        cloud.submitInvitation(contact) {
            order.append("invite")
            return service.operation
        }
        cloud.submitInvitation("other@example.org") {
            XCTFail("Repeated confirmation must not enqueue another invitation")
            return service.operation
        }
        XCTAssertEqual(cloud.invitation.stage, .queued)
        XCTAssertEqual(cloud.invitationContact, contact)
        cloud.scheduleSync { XCTFail("Superseded refresh should be coalesced") }
        cloud.scheduleSync {
            order.append("refresh")
            XCTAssertEqual(service.writes, 1)
            try await cloud.recoverOwner(service.operation)
        }
        await cloud.refresh()

        XCTAssertEqual(order, ["sync", "invite", "refresh"])
        XCTAssertEqual(cloud.invitation.status, .pending)
        XCTAssertEqual(cloud.invitation.delivery?.url, pending.url)
        XCTAssertTrue(cloud.invitationContact.isEmpty)
        XCTAssertFalse(cloud.busy)
        XCTAssertEqual(service.writes, 1)
    }

    @MainActor
    func testImmediateBackgroundRecoveryCannotHideFailedSaveOrClearContact() async {
        let cloud = coordinator()
        let service = InvitationService()
        let error = NSError(domain: CKErrorDomain, code: CKError.Code.networkFailure.rawValue)
        service.saved = .failure(error)
        service.reads = [.success(nil), .success(nil)]
        cloud.submitInvitation(contact) { service.operation }
        cloud.scheduleSync { try await cloud.recoverOwner(service.operation) }
        await cloud.refresh()

        XCTAssertEqual(service.events.suffix(2), [.save, .read])
        XCTAssertEqual(cloud.invitation.status, .failed)
        XCTAssertEqual(cloud.invitation.failure, InvitationFailure(error, stage: .save))
        XCTAssertEqual(cloud.invitationContact, contact)
        XCTAssertNil(cloud.invitation.delivery)

        // Only a confirmed retry can clear the failed attempt.
        service.reads = [.success(nil)]
        service.saved = .success(pending)
        cloud.submitInvitation(cloud.invitationContact) { service.operation }
        await cloud.refresh()
        XCTAssertNil(cloud.invitation.failure)
        XCTAssertEqual(cloud.invitation.delivery?.url, pending.url)
        XCTAssertTrue(cloud.invitationContact.isEmpty)
    }

    @MainActor
    func testRestartRecoversDelayedPendingShareWithoutResendingOrCreatingAnother() async {
        let service = InvitationService()
        service.saved = .success(pending)
        let original = coordinator()
        original.submitInvitation(contact) { service.operation }
        await original.refresh()
        original.dismissDelivery()
        XCTAssertEqual(original.invitation.status, .pending)
        XCTAssertNil(original.invitation.delivery)

        let reopened = coordinator()
        let partial = PartnerInfo(shareTag: pending.shareTag, name: nil, accepted: false, url: nil)
        service.reads = [.failure(InvitationProblem.notReady), .success(partial), .success(pending)]
        reopened.scheduleSync { try await reopened.recoverOwner(service.operation) }
        await reopened.refresh()
        XCTAssertEqual(reopened.invitation.status, .pending)
        XCTAssertEqual(reopened.partner, pending)
        XCTAssertNil(reopened.invitation.delivery)
        reopened.sendInvitation()
        XCTAssertEqual(reopened.invitation.delivery?.url, pending.url)
        reopened.dismissDelivery()

        var cancelled: [String] = []
        service.onCancel = { cancelled.append($0) }
        reopened.cancelOwner { service.operation }
        await reopened.refresh()
        XCTAssertEqual(cancelled, [pending.shareTag])
        XCTAssertEqual(reopened.invitation.status, .ready)
        XCTAssertNil(reopened.invitation.delivery)
        XCTAssertNil(reopened.partner)
        XCTAssertEqual(service.writes, 1)
    }

    @MainActor
    func testExpiredRecoveryShowsFailureUntilAValidLinkIsRecovered() async {
        let cloud = coordinator()
        let service = InvitationService()
        let partial = PartnerInfo(shareTag: pending.shareTag, name: nil, accepted: false, url: nil)
        service.reads = [.success(partial), .success(nil), .success(nil), .success(nil)]
        cloud.scheduleSync { try await cloud.recoverOwner(service.operation) }
        await cloud.refresh()
        XCTAssertEqual(cloud.invitation.failure, InvitationFailure(InvitationProblem.missingURL, stage: .recover))
        XCTAssertEqual(cloud.partner, partial)

        service.reads = [.success(pending)]
        cloud.scheduleSync { try await cloud.recoverOwner(service.operation) }
        await cloud.refresh()
        XCTAssertEqual(cloud.invitation.status, .pending)
        XCTAssertEqual(cloud.partner, pending)
        XCTAssertNil(cloud.invitation.delivery)
        XCTAssertEqual(service.writes, 0)
    }

    @MainActor
    func testQueuedCancellationCannotRemoveAChangedShare() async {
        let cloud = coordinator()
        let service = InvitationService()
        let connected = PartnerInfo(shareTag: "new", name: nil, accepted: true, url: nil)
        service.reads = [.success(pending), .success(connected)]
        cloud.scheduleSync { try await cloud.recoverOwner(service.operation) }
        await cloud.refresh()
        cloud.scheduleSync { try await cloud.recoverOwner(service.operation) }
        cloud.cancelOwner { service.operation } // The fake fails any unexpected deletion.
        await cloud.refresh()
        XCTAssertEqual(cloud.invitation.failure?.stage, .cancel)
        XCTAssertEqual(cloud.partner, connected)
        XCTAssertNil(cloud.invitation.delivery)
    }

    @MainActor
    func testPausingWhileQueuedExplainsInterruptionAndRetainsContact() async throws {
        let cloud = coordinator()
        let service = InvitationService()
        cloud.scheduleSync { await Task.yield() }
        cloud.submitInvitation(contact) { service.operation }
        cloud.pause()
        await cloud.refresh()
        XCTAssertEqual(cloud.invitation.failure, InvitationFailure(InvitationProblem.paused, stage: .queued))
        XCTAssertEqual(cloud.invitationContact, contact)
        XCTAssertTrue(service.events.isEmpty)
        XCTAssertFalse(try cloud.store.read().syncEnabled)
        XCTAssertFalse(cloud.busy)
    }

    @MainActor
    func testUnconfiguredInvitationFailsVisiblyBeforeAccessingAnAccount() async {
        let cloud = coordinator()
        XCTAssertFalse(cloud.configured)
        cloud.invite(contact)
        await cloud.refresh()
        XCTAssertEqual(cloud.invitation.status, .failed)
        XCTAssertEqual(cloud.invitation.failure, InvitationFailure(InvitationProblem.configuration, stage: .account))
        XCTAssertEqual(cloud.invitationContact, contact)
        XCTAssertNil(cloud.invitation.delivery)
    }

    @MainActor
    func testSyncCannotTurnDuplicateWarningIntoApparentSuccessForADifferentAccount() async {
        let cloud = coordinator()
        let service = InvitationService()
        service.reads = [.success(pending), .success(pending)]
        cloud.submitInvitation(contact) { service.operation }
        cloud.scheduleSync { try await cloud.recoverOwner(service.operation) }
        await cloud.refresh()
        XCTAssertEqual(cloud.partner, pending)
        XCTAssertEqual(cloud.invitation.failure, InvitationFailure(InvitationProblem.existing, stage: .recover))
        XCTAssertEqual(cloud.invitationContact, contact)
        XCTAssertNil(cloud.invitation.delivery)
        XCTAssertEqual(service.writes, 0)
    }
}
