import Combine
import UIKit
import CloudKit

@MainActor
final class CloudCoordinator: ObservableObject {
    var onChange: (() -> Void)?
    @Published private(set) var issue: String?
    @Published private(set) var busy = false
    @Published private(set) var confirmedSync: Date?
    @Published private(set) var backgroundIssue: String?
    @Published private(set) var feedingDayIssue: String?
    @Published private(set) var syncFailure: InvitationFailure?
    let store: TrackerStore

    let configuration: CloudConfiguration
    var configured: Bool { configuration != .offline }

    init(store: TrackerStore) {
        self.store = store
        let config = CloudConfiguration.current
        self.configuration = config.permits(store) ? config : .offline
        guard configured else {
            if SharedTracker.isCloudLab {
                issue = "iCloud is unavailable in this build. You can still record locally."
            }
            return
        }
        accountObservation = NotificationCenter.default.publisher(for: .CKAccountChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.accountChanged() }
    }

    // Do not create a container before consent, explicit invitation lookup
    // or an existing connection. Offline users never need an account.
    private lazy var container: CKContainer? = configured
        ? CKContainer(identifier: CloudConfiguration.containerID) : nil

    func request() {
        guard configured, (try? store.read().binding) != nil else { return }
        scheduleSync { try await self.synchronize() }
    }

    @Published private(set) var invitation = InvitationState()
    @Published private(set) var acceptanceFailure: InvitationFailure?
    @Published private(set) var accepting = false
    private let receipt = AcceptanceReceipt<CKShare.Metadata>()
    @Published var invitationContact = ""
    var partner: PartnerInfo? { invitation.partner }
    @Published private(set) var ownerShareChecked = false
    @Published private(set) var missingZone = false
    struct ExistingShare: Identifiable {
        let id = UUID()
        let account: String
        let shareTag: String
        let name: String?
        let snapshot: TrackerState
    }
    @Published var existingShare: ExistingShare?
    private var accountObservation: AnyCancellable?
    private var flight: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var retries = 0
    private var registered = Set<SyncBinding>()
    private var backgroundID = UIBackgroundTaskIdentifier.invalid
    private var lastAccountEvent = UUID()

    typealias Work = @MainActor () async throws -> Void
    private enum Operation { case normal, invitation(UUID), acceptance }
    private var waiting: [(Operation, Work)] = []
    private var nextSync: Work?
    private var invitationID: UUID?
    private var deadline: Task<Void, Never>?

    // Foregrounding, path changes and silent pushes can all arrive while
    // a confirmation is on screen. Coalesce refreshes, never user actions.
    func scheduleSync(_ work: @escaping Work) {
        if flight != nil { nextSync = work }
        else { run(.normal, work) }
    }

    private func run(_ operation: Operation = .normal, _ work: @escaping Work) {
        if flight != nil {
            waiting.append((operation, work))
            return
        }
        retry?.cancel()
        busy = true
        if case .normal = operation { issue = nil }
        if case .acceptance = operation { acceptanceFailure = nil }
        backgroundID = UIApplication.shared.beginBackgroundTask(withName: "Refresh Milk Tap") { [weak self] in
            self?.interrupt(InvitationProblem.interrupted)
            self?.endBackgroundTask()
        }
        flight = Task {
            defer {
                self.endBackgroundTask()
                self.flight = nil
                if !self.waiting.isEmpty {
                    let next = self.waiting.removeFirst()
                    self.run(next.0, next.1)
                } else if let sync = self.nextSync {
                    self.nextSync = nil
                    self.run(.normal, sync)
                } else {
                    self.busy = false
                }
            }
            if case .invitation(let id) = operation, id != self.invitationID { return }
            do {
                try Task.checkCancellation()
                try await work()
                self.retries = 0
            } catch {
                switch operation {
                case .invitation(let id):
                    if self.invitationID == id {
                        let stage = self.invitation.stage ?? .account
                        let leaving = stage == .cancel && (try? self.store.read().binding?.shared) == true
                        let failure = InvitationFailure(error, stage: stage, configuration: self.configuration,
                                                        scope: leaving ? .sharedDatabase : nil)
                        self.invitation.fail(failure, at: stage)
                        await self.handleIdentityError(error)
                    }
                case .acceptance:
                    if !Task.isCancelled {
                        self.acceptanceFailure = InvitationFailure(error, stage: .accept)
                        await self.handleIdentityError(error)
                    }
                case .normal:
                    if !Task.isCancelled { await self.handle(error) }
                }
            }
            if case .invitation(let id) = operation, self.invitationID == id {
                self.deadline?.cancel()
                self.invitationID = nil
                if let unfinished = self.invitation.stage {
                    self.invitation.fail(InvitationProblem.interrupted, at: unfinished)
                }
            }
            self.onChange?()
        }
    }

    private func handleIdentityError(_ error: Error) async {
        switch error {
        case CloudFailure.wrongAccount, CloudFailure.signedOut, CloudFailure.removed,
             CloudFailure.privateZoneMissing:
            await handle(error)
        default: break
        }
    }

    private func interrupt(_ reason: InvitationProblem) {
        if let stage = invitation.stage { invitation.fail(reason, at: stage) }
        if accepting {
            acceptanceFailure = InvitationFailure(reason, stage: .accept)
            accepting = false
        }
        invitationID = nil
        deadline?.cancel()
        waiting.removeAll()
        nextSync = nil
        flight?.cancel()
    }

    private func submit(_ step: InvitationStage, _ work: @escaping Work) {
        // A repeated tap observes the same operation and its visible result.
        guard invitationID == nil else { return }
        let id = UUID()
        invitationID = id
        let checkedFailure = step == .recover ? invitation.failure : nil
        invitation.begin(flight == nil ? step : .queued)
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(45)) } catch { return }
            guard let self, self.invitationID == id else { return }
            let stage = self.invitation.stage ?? .queued
            if let checkedFailure, checkedFailure.stage == .save {
                self.invitation.failedCheck(original: checkedFailure,
                                             result: "Check timed out. Check your connection and try again.")
            } else {
                self.invitation.fail(InvitationProblem.timedOut, at: stage)
            }
            self.invitationID = nil
            if stage != .queued { self.flight?.cancel() }
        }
        run(.invitation(id)) {
            self.invitation.begin(step)
            try await work()
        }
    }

    private func endBackgroundTask() {
        if backgroundID != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundID)
            backgroundID = .invalid
        }
    }

    func refresh() async {
        request()
        while let flight { await flight.value }
    }

    // CKAccountChanged also fires when the same account becomes available
    // again. Cancel work tied to the old status, then verify the existing
    // binding through the normal account -> membership -> consent checks.
    func accountChanged(recheck: Work? = nil) {
        lastAccountEvent = UUID()
        existingShare = nil
        retry?.cancel()
        confirmedSync = nil
        syncFailure = nil
        ownerShareChecked = false
        let interruptedStage = invitation.stage
        let interruptedJoin = accepting
        interrupt(.interrupted)
        receipt.clear()
        invitation = InvitationState()
        if let interruptedStage { invitation.fail(InvitationProblem.interrupted, at: interruptedStage) }
        if !interruptedJoin { acceptanceFailure = nil }
        invitationContact = ""
        registered.removeAll()
        InvitationInbox.shared.pending = nil
        guard (try? store.read().binding) != nil else { return }
        // Keep the offline log, pending edits and paused state intact. A
        // confirmed sign-out, mismatch or revocation still detaches below.
        run(.normal, recheck ?? { try await self.synchronize() })
    }

    private func disconnect(_ reason: String) {
        retry?.cancel()
        do {
            try store.update { $0.disconnect() }
            invitation.clearAccess()
            ownerShareChecked = false
            confirmedSync = nil
            missingZone = false
            feedingDayIssue = nil
            syncFailure = nil
            issue = reason
        } catch { issue = error.localizedDescription }
        onChange?()
    }

    private func channel() throws -> CloudKitZone {
        guard let container, let binding = try store.read().binding else { throw CloudFailure.interrupted }
        return try CloudKitZone(container: container, binding: binding, store: store)
    }

    private func synchronize(afterAccepting accepted: SyncBinding? = nil) async throws {
        let zone = try channel()
        guard accepted == nil || accepted == zone.binding else { throw CloudFailure.interrupted }
        try await zone.verifyAccount()
        if zone.binding.shared {
            // The first pull immediately follows acceptedPartner() on this
            // exact binding. Do not repeat the just-confirmed membership read.
            if accepted == nil {
                guard let other = try await zone.partner() else { throw CloudFailure.removed }
                try Task.checkCancellation()
                invitation.observe(other)
            }
        } else {
            try await recoverOwner(OwnerInvitation(transport: CloudKitInvitation(zone)))
        }
        try Task.checkCancellation()
        missingZone = false
        let current = try store.read()
        guard current.binding == zone.binding, current.syncEnabled else {
            if accepted != nil { throw CloudFailure.interrupted }
            return
        }
        UIApplication.shared.registerForRemoteNotifications()
        await subscribeIfNeeded(zone.binding) { try await zone.subscribe() }
        let exchange = ZoneExchange(store: store, binding: zone.binding, transport: zone)
        try await exchange.exchange { [weak self] in self?.onChange?() }
        try Task.checkCancellation()
        syncFailure = nil
        if acceptanceFailure?.stage == .sync { acceptanceFailure = nil }
        // Complete the feed exchange first. A missing preference schema or
        // an older owner must never roll back feeds or invitation delivery.
        var result = try store.read()
        if result.needsFeedingDayRefresh {
            if invitationID == nil {
                try await syncFeedingDay(FeedingDayExchange(store: store, binding: zone.binding, transport: zone))
                result = try store.read()
            } else {
                // Give an already confirmed invitation priority over extra reads.
                request()
            }
        }
        if result.binding == zone.binding && result.syncEnabled && result.pendingChanges.isEmpty &&
            !result.needsFeedingDayRefresh && feedingDayIssue == nil {
            confirmedSync = result.lastSync
        } else {
            confirmedSync = nil
        }
    }

    func syncFeedingDay(_ exchange: FeedingDayExchange) async throws {
        do {
            try await exchange.exchange()
            feedingDayIssue = nil
        } catch {
            try Task.checkCancellation()
            switch error {
            case CloudFailure.wrongAccount, CloudFailure.signedOut, CloudFailure.removed, CloudFailure.interrupted:
                throw error
            case FeedingDaySyncError.awaitingOwner:
                feedingDayIssue = "Waiting for the owner’s feeding day. Ask them to update and open Milk Tap, then sync again."
            default:
                let failure = syncDiagnostic(error, shared: exchange.binding.shared, record: .feedingDay)
                if exchange.binding.shared && (failure.participantAccessDenied || failure.needsAccountCheck) {
                    throw failure
                }
                feedingDayIssue = "The feeding day couldn’t sync. Your local setting is safe. Check iCloud and try Sync now."
                syncFailure = failure
            }
        }
    }

    // Subscription failure must not stop pulls, uploads or manual retries.
    func subscribeIfNeeded(_ binding: SyncBinding, operation: () async throws -> Void) async {
        guard !registered.contains(binding) else { return }
        do {
            try await operation()
            registered.insert(binding)
            backgroundIssue = nil
        } catch {
            backgroundIssue = "Background updates are unavailable. Open Milk Tap or tap Sync now to refresh."
        }
    }

    func pause() {
        interrupt(.paused)
        retry?.cancel()
        confirmedSync = nil
        do {
            try store.update { $0.syncEnabled = false }
            issue = nil
            syncFailure = nil
            onChange?()
        } catch { issue = error.localizedDescription }
    }

    func enable(snapshot: TrackerState, recreate: Bool = false, approved: ExistingShare? = nil) {
        guard let container, snapshot.isSample == store.samples else { return }
        run {
            let id = try await CloudKitZone.account(container)
            guard snapshot.ownerAccountID == nil || id == snapshot.ownerAccountID else {
                throw CloudFailure.wrongAccount
            }
            let binding = snapshot.binding ?? SyncBinding(accountID: id, zoneName: self.configuration.zoneName,
                                                          ownerName: CKCurrentUserDefaultName, shared: false)
            let zone = try CloudKitZone(container: container, binding: binding, store: self.store)
            let other: PartnerInfo?
            if !binding.shared {
                try await zone.ensurePrivateZone(allowCreation: snapshot.binding == nil || recreate)
                other = try await OwnerInvitation(transport: CloudKitInvitation(zone)).recover()
            } else {
                other = try await zone.partner()
            }
            try await zone.verifyAccount()
            // A replacement phone might already have an unrelated local log.
            // Obtain explicit consent before uploading it into an existing share.
            if let other, !binding.shared,
               approved?.account != id || approved?.shareTag != other.shareTag {
                self.existingShare = ExistingShare(account: id, shareTag: other.shareTag,
                                                   name: other.name, snapshot: snapshot)
                return
            }
            try self.store.update { current in
                guard current.contentRevision == snapshot.contentRevision, current.binding == snapshot.binding
                else { throw TrackerError.historyChanged }
                try current.connect(binding, includeLocal: true)
                if recreate { current.requeueAll() }
            }
            self.onChange?()
            try await self.synchronize()
        }
    }

    private func ownerInvitation() throws -> OwnerInvitation {
        let channel = try channel()
        guard !channel.binding.shared else { throw InvitationProblem.existing }
        return OwnerInvitation(transport: CloudKitInvitation(channel))
    }

    func invite(_ address: String) {
        let original = try? store.read().binding
        submitInvitation(address) {
            guard self.configured else { throw InvitationProblem.configuration }
            let state = try self.store.read()
            guard state.binding == original else { throw InvitationProblem.accountChanged }
            guard state.syncEnabled else { throw InvitationProblem.paused }
            return try self.ownerInvitation()
        }
    }

    func submitInvitation(_ address: String,
                          using service: @escaping @MainActor () throws -> OwnerInvitation) {
        guard invitationID == nil else { return }
        acceptanceFailure = nil
        invitationContact = address
        submit(.account) {
            guard self.partner == nil else { throw InvitationProblem.existing }
            let client = try service()
            let info = try await client.create(address, progress: { stage in
                if !Task.isCancelled { self.invitation.begin(stage) }
            }, observed: { info in
                if !Task.isCancelled { self.invitation.observe(info) }
            })
            try Task.checkCancellation()
            self.invitationContact = ""
            self.invitation.finish(info, present: !info.accepted)
        }
    }

    func checkInvitation() {
        checkInvitation(using: { try self.ownerInvitation() }, hasHierarchy: {
            try await self.channel().hasSharedHierarchy()
        })
    }

    func checkInvitation(using service: @escaping @MainActor () throws -> OwnerInvitation,
                         hasHierarchy: @escaping @MainActor () async throws -> Bool) {
        let original = invitation.failure
        submit(.recover) {
            do {
                let client = try service()
                try await client.transport.verify()
                let info = try await client.recover(expectShare: true, confirmAbsence: true) {
                    if !Task.isCancelled { self.invitation.observe($0) }
                }
                try Task.checkCancellation()
                if let info {
                    self.invitation.finish(info, present: false)
                } else if let original, original.stage == .save, self.partner == nil {
                    var failure = original
                    if original.isUnexplainedInvalidArguments, try await hasHierarchy() {
                        failure = original.withHierarchyConflict()
                    }
                    try Task.checkCancellation()
                    self.invitation.failedCheck(original: failure, result: "No current invitation was found in iCloud.")
                } else {
                    self.invitation = InvitationState()
                    self.invitation.fail(InvitationProblem.noInvitation, at: .recover)
                }
            } catch {
                try Task.checkCancellation()
                guard let original, original.stage == .save else { throw error }
                let check = InvitationFailure(error, stage: .recover, configuration: self.configuration)
                self.invitation.failedCheck(original: original, result: "Check incomplete. " + check.message)
                await self.handleIdentityError(error)
            }
        }
    }

    func dismissInvitationWarning() {
        guard invitation.stage == nil, let partner, partner.usable else { return }
        invitation.finish(partner, present: false)
    }

    func sendInvitation() { invitation.send() }
    func dismissDelivery() { invitation.delivery = nil }
    func completeDelivery(id: UUID, completed: Bool) {
        invitation.completeDelivery(id: id, completed: completed)
    }

    // Refresh is read-only. A partial view or short-lived absence cannot
    // erase a just-confirmed invitation or overwrite a failed attempt.
    func recoverOwner(_ client: OwnerInvitation) async throws {
        do {
            let info = try await client.recover(expectShare: partner != nil, confirmAbsence: partner?.accepted == true) { value in
                if !Task.isCancelled { self.invitation.observe(value) }
            }
            try Task.checkCancellation()
            ownerShareChecked = true
            if let info {
                invitation.observe(info)
            } else if partner?.accepted == true {
                invitation.clearAccess()
                issue = "Sharing has ended. Your history remains in iCloud."
            }
        } catch let problem as InvitationProblem where problem == .notReady || problem == .missingURL {
            if invitation.stage == nil && invitation.failure == nil {
                invitation.fail(problem, at: .recover, passive: true)
            }
        }
    }

    func openLink(_ value: String) {
        guard let container, let url = InvitationPolicy.privateURL(value) else {
            acceptanceFailure = InvitationFailure(CloudFailure.invalidInvitation, stage: .accept)
            return
        }
        run(.acceptance) {
            _ = try await CloudKitZone.account(container)
            let metadata = try await container.shareMetadata(for: url)
            _ = try CloudKitZone.validate(metadata, container: container)
            try Task.checkCancellation()
            InvitationInbox.shared.receive(metadata, via: .pastedLink)
        }
    }

    // A nil invitation is an explicit request to reconnect on a replacement
    // device. Never guess between multiple shared zones.
    func join(_ invitation: CKShare.Metadata?, snapshot: TrackerState, includeLocal: Bool,
              joined: @escaping @MainActor () -> Void) {
        guard let container, snapshot.isSample == store.samples else {
            acceptanceFailure = InvitationFailure(InvitationProblem.configuration, stage: .accept)
            return
        }
        guard !accepting else { return }
        accepting = true
        let event = lastAccountEvent
        run(.acceptance) {
            defer { self.accepting = false }
            let account = try await CloudKitZone.account(container)
            guard snapshot.ownerAccountID == nil || snapshot.ownerAccountID == account else {
                throw CloudFailure.wrongAccount
            }
            let owner = try invitation.map { try CloudKitZone.validate($0, container: container) }
            if snapshot.binding?.shared == true {
                guard owner == nil || owner == snapshot.binding?.ownerName else { throw CloudFailure.alreadySharing }
                guard snapshot.syncEnabled else { throw InvitationProblem.paused }
                try await self.syncAfterJoining()
                joined()
                return
            }
            guard snapshot.active == nil else { throw TrackerError.alreadyRunning }
            if snapshot.binding != nil {
                let ownerShare = try self.ownerInvitation()
                guard try await ownerShare.recover() == nil else { throw CloudFailure.alreadySharing }
            }
            if let invitation {
                _ = try await CloudKitZone.policy(for: invitation).acceptIfNeeded(
                    expectedContainer: container.containerIdentifier, expectedZone: self.configuration.zoneName
                ) {
                    guard try await CloudKitZone.account(container) == account else {
                        throw CloudFailure.wrongAccount
                    }
                    try await self.receipt.submit(invitation, account: account) {
                        _ = try await container.accept(invitation)
                    }
                }
            }
            let zone = try await CloudKitZone.acceptedZone(in: container, owner: owner)
            let binding = SyncBinding(accountID: account, zoneName: zone.zoneName, ownerName: zone.ownerName, shared: true)
            let channel = try CloudKitZone(container: container, binding: binding, store: self.store)
            let other = try await channel.acceptedPartner()
            try await channel.verifyAccount()
            guard event == self.lastAccountEvent else { throw CloudFailure.interrupted }
            try self.store.update { current in
                guard current.contentRevision == snapshot.contentRevision, current.binding == snapshot.binding
                else { throw TrackerError.historyChanged }
                // Preserve both the original log and its day setting, even
                // when the participant explicitly chooses to merge copies.
                try current.joinSharedHistory(binding, includeLocal: includeLocal)
            }
            self.receipt.clear()
            self.invitation.finish(other, present: false)
            self.feedingDayIssue = nil
            self.invitationContact = ""
            self.onChange?()
            try await self.syncAfterJoining(accepted: binding)
            joined()
        }
    }

    // Acceptance is durable before the first pull. Keep review open if that
    // pull fails. Retry just the exchange for the already connected owner.
    private func syncAfterJoining(accepted: SyncBinding? = nil) async throws {
        issue = nil
        do {
            try await synchronize(afterAccepting: accepted)
            try Task.checkCancellation()
        } catch {
            try Task.checkCancellation()
            await handle(error)
            throw syncDiagnostic(error, shared: true)
        }
    }

    func stopSharing() {
        let participant = (try? store.read().binding?.shared) == true
        if participant {
            let original = try? store.read().binding
            submit(.cancel) {
                let zone = try self.channel()
                guard zone.binding == original else { throw InvitationProblem.accountChanged }
                try await zone.verifyAccount()
                try await zone.endSharing(expectedTag: nil)
                try Task.checkCancellation()
                self.invitation = InvitationState()
                self.disconnect("You left sharing. This iPhone’s own history is available again.")
            }
        } else {
            cancelOwner { try self.ownerInvitation() }
        }
    }

    func cancelOwner(using service: @escaping @MainActor () throws -> OwnerInvitation) {
        let tag = partner?.shareTag
        submit(.cancel) {
            guard let tag, tag == self.partner?.shareTag else { throw TrackerError.historyChanged }
            try await service().transport.cancel(expectedTag: tag)
            try Task.checkCancellation()
            self.invitation = InvitationState()
            self.invitationContact = ""
            self.ownerShareChecked = true
            self.issue = "Sharing stopped. Your history is still available to you."
        }
    }

    static func message(_ error: Error) -> String {
        if let local = error as? TrackerError { return local.localizedDescription }
        if let ck = error as? CKError {
            switch ck.code {
            case .quotaExceeded:
                return "iCloud storage is full. Your changes are saved here. Free space and tap Sync now."
            case .networkFailure, .networkUnavailable, .serviceUnavailable, .requestRateLimited, .zoneBusy:
                return "Waiting for connection. Changes are saved on this iPhone."
            case .accountTemporarilyUnavailable:
                return "Waiting for iCloud. Your changes are saved on this iPhone."
            case .notAuthenticated:
                return "Sign in to the original Apple Account in Settings to use iCloud."
            case .permissionFailure, .unknownItem, .zoneNotFound, .userDeletedZone:
                return "Sharing unavailable. Check access or ask for a new private invitation."
            default: break
            }
        }
        switch error {
        case CloudFailure.unavailable: return "Waiting for iCloud. Your changes are saved on this iPhone."
        case CloudFailure.ineligible: return "This history can’t sync with that account or invitation. Check your iCloud settings."
        case CloudFailure.removed: return "Sharing has ended. This iPhone’s own history is available again."
        case CloudFailure.signedOut, CloudFailure.wrongAccount:
            return "iCloud disconnected. Use the original Apple Account to reconnect."
        case CloudFailure.privateZoneMissing:
            return "The private iCloud history is missing. Local feeds are safe. Choose whether to upload them again."
        case CloudFailure.alreadySharing: return "Finish your existing sharing arrangement first."
        case CloudFailure.invalidInvitation:
            return "No matching private invitation. Check the Apple Account or ask your partner for a new link."
        case CloudFailure.invalidRecord: return "Sync failed. A record couldn’t be verified. Your changes are saved here. Try Sync now."
        default: return "iCloud unavailable. Your changes are saved here. Try again later."
        }
    }

    private func syncDiagnostic(_ error: Error, shared: Bool,
                                record: InvitationFailure.Record? = nil) -> InvitationFailure {
        let write = error as? ZoneWriteFailure
        return InvitationFailure(write?.cause ?? error, stage: .sync, configuration: configuration,
                                 scope: shared ? .sharedDatabase : .privateDatabase, record: record ?? write?.record)
    }

    private func handle(_ operationError: Error) async {
        guard !Task.isCancelled else { return }
        confirmedSync = nil
        let error = (operationError as? ZoneWriteFailure)?.cause ?? operationError
        let reason = Self.message(error)
        let binding = try? store.read().binding
        let participant = binding?.shared == true
        switch error {
        case CloudFailure.signedOut, CloudFailure.wrongAccount:
            disconnect(reason)
            return
        case CloudFailure.privateZoneMissing: missingZone = true
        case CloudFailure.removed:
            if participant { disconnect(reason); return }
            invitation.clearAccess()
        default: break
        }
        let failure = syncDiagnostic(operationError, shared: participant)
        if participant && failure.participantAccessDenied {
            disconnect("Shared history is unavailable. Check your Apple Account and access before reconnecting.")
            syncFailure = failure
            return
        }
        if participant && failure.needsAccountCheck {
            // A failed authentication doesn't establish that membership
            // ended. Verify once without replaying the failed write.
            var identityError: CloudFailure?
            do { try await channel().verifyAccount() }
            catch let problem as CloudFailure { identityError = problem }
            catch { /* An inconclusive check leaves the offline queue intact. */ }
            guard !Task.isCancelled, (try? store.read().binding) == binding else { return }
            if let problem = identityError, problem == .signedOut || problem == .wrongAccount {
                disconnect(Self.message(problem))
                return
            }
            issue = "Waiting for iCloud to verify your Apple Account. Your changes are saved here. Try Sync now."
            syncFailure = failure
            return
        }
        issue = reason
        syncFailure = failure
        guard retries < 3, (try? store.read().syncEnabled) == true,
              let ck = error as? CKError, [.networkFailure, .networkUnavailable, .requestRateLimited,
                .serviceUnavailable, .zoneBusy, .serverRecordChanged].contains(ck.code) else { return }
        retries += 1
        let delay = max(ck.retryAfterSeconds ?? 0, pow(2.0, Double(retries)))
        retry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            self?.request()
        }
    }
}
