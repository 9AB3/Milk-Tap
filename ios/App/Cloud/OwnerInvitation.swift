import Foundation

/// One instance per attempt. The live implementation retains the inspected
/// share and the participant only for the duration of this operation.
@MainActor
protocol OwnerInvitationTransport {
    func verify() async throws
    func read() async throws -> PartnerInfo?
    func lookup(_ contact: InvitationContact) async throws -> InvitationIdentity
    func save() async throws -> PartnerInfo?
    func cancel(expectedTag: String) async throws
}

// A zone-wide share with no visible guest might be a partial projection.
// Reuse an empty share only after seeing the same revision on every read.
enum InvitationReadIssue: Error { case ownerOnly(String) }

struct InvitationIdentity {
    let hasAccount: Bool
    let isOwner: Bool
}

struct InvitationDelivery: Identifiable {
    let id = UUID()
    let url: URL
}

extension PartnerInfo {
    var invitationURL: URL? {
        guard !accepted, let url else { return nil }
        return InvitationPolicy.privateURL(url.absoluteString)
    }

    var usable: Bool { accepted || invitationURL != nil }
}

/// Membership, invitation delivery and feed sync have distinct lifetimes.
/// Only a validated success or explicit user action ends an invitation error.
struct InvitationState {
    enum Status { case ready, creating, pending, connected, failed }

    private(set) var partner: PartnerInfo?
    private(set) var stage: InvitationStage?
    private(set) var failure: InvitationFailure?
    private(set) var waitingForPartner = false
    private(set) var checkResult: String?
    private var passiveWarning = false
    var delivery: InvitationDelivery?

    var status: Status {
        if stage != nil { return .creating }
        if failure != nil { return .failed }
        if let partner { return partner.accepted ? .connected : .pending }
        return .ready
    }

    mutating func begin(_ step: InvitationStage) {
        stage = step
        checkResult = nil
        passiveWarning = false
        delivery = nil
        failure = nil
    }

    mutating func fail(_ error: Error, at step: InvitationStage, passive: Bool = false) {
        stage = nil
        passiveWarning = passive
        failure = InvitationFailure(error, stage: step)
    }

    mutating func failedCheck(original: InvitationFailure, result: String) {
        fail(original, at: original.stage)
        checkResult = result
    }

    mutating func observe(_ info: PartnerInfo) {
        // A URL-less projection of the same revision cannot invalidate a
        // validated link. Never transfer a link across share revisions.
        if let prior = partner, prior.shareTag == info.shareTag, prior.usable, !info.usable { return }
        if passiveWarning && info.usable {
            failure = nil
            passiveWarning = false
        }
        if info.accepted || partner?.shareTag != info.shareTag {
            delivery = nil
            waitingForPartner = false
            checkResult = nil
        }
        partner = info
    }

    mutating func finish(_ info: PartnerInfo, present: Bool) {
        observe(info)
        stage = nil
        failure = nil
        checkResult = nil
        if present { send() }
    }

    mutating func clearAccess() {
        partner = nil
        delivery = nil
        waitingForPartner = false
        checkResult = nil
    }

    // iOS reports completion of an activity, never receipt by the partner.
    // A callback from an old sheet cannot update a replacement invitation.
    mutating func completeDelivery(id: UUID, completed: Bool) {
        guard delivery?.id == id else { return }
        delivery = nil
        if completed && partner?.invitationURL != nil { waitingForPartner = true }
    }

    mutating func send() {
        guard let url = partner?.invitationURL else {
            fail(InvitationProblem.missingURL, at: .prepare)
            return
        }
        delivery = InvitationDelivery(url: url)
    }
}

/// Never retry a write. Read back only if CloudKit's successful response
/// is incomplete or a competing writer may have already created the share.
@MainActor
struct OwnerInvitation {
    let transport: any OwnerInvitationTransport
    var wait: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    func create(_ address: String, progress: (InvitationStage) -> Void,
                observed: (PartnerInfo) -> Void) async throws -> PartnerInfo {
        let contact: InvitationContact
        do { contact = try InvitationContact(address) }
        catch {
            progress(.lookup)
            throw error
        }
        progress(.account)
        try await transport.verify()
        progress(.recover)
        if let existing = try await recover(observed: observed) {
            // Even if the entered address looks familiar, never present an
            // existing link as a new invitation for the typed recipient.
            observed(existing)
            throw InvitationProblem.existing
        }
        try Task.checkCancellation()
        progress(.lookup)
        let identity = try await transport.lookup(contact)
        guard !identity.isOwner else { throw InvitationProblem.myself }
        guard identity.hasAccount else { throw InvitationProblem.notFound }
        try Task.checkCancellation()
        do { try await transport.verify() }
        catch {
            progress(.account)
            throw error
        }
        try Task.checkCancellation()
        progress(.save)
        let saved: PartnerInfo?
        do {
            saved = try await transport.save()
        } catch where InvitationFailure.isExistingShare(error) {
            progress(.recover)
            if let existing = try await recover(expectShare: true) { observed(existing) }
            progress(.save)
            throw error
        }
        try Task.checkCancellation()
        progress(.prepare)
        if let saved {
            observed(saved)
            if saved.usable { return saved }
        }
        guard let ready = try await recover(expectShare: true, afterSave: true,
                                            incomplete: saved, observed: observed)
        else { throw InvitationProblem.notReady }
        return ready
    }

    // At most four reads, and no immediate fetch after a save. Only missing
    // data is retried. Permissions and validation failures stop immediately.
    func recover(expectShare: Bool = false, afterSave: Bool = false, confirmAbsence: Bool = false,
                 incomplete: PartnerInfo? = nil, observed: (PartnerInfo) -> Void = { _ in }) async throws -> PartnerInfo? {
        var latest = incomplete
        var waiting = expectShare
        var sawReference = false
        var ownerOnly: [String] = []
        let delays = afterSave ? [300, 800, 1600] : [0, 300, 800, 1600]
        for delay in delays {
            if delay > 0 { try await wait(.milliseconds(delay)) }
            try Task.checkCancellation()
            do {
                let value = try await transport.read()
                try Task.checkCancellation()
                if let value {
                    if value.usable { return value }
                    latest = value
                    observed(value)
                } else if !waiting && latest == nil {
                    return nil
                }
            } catch InvitationReadIssue.ownerOnly(let tag) {
                ownerOnly.append(tag)
                sawReference = true
                waiting = true
            } catch InvitationProblem.notReady {
                // A zone reference or partial share arrived before its fields.
                sawReference = true
                waiting = true
                continue
            }
        }
        if latest != nil { throw InvitationProblem.missingURL }
        if confirmAbsence && !sawReference { return nil }
        if (!expectShare || confirmAbsence) && ownerOnly.count == delays.count && Set(ownerOnly).count == 1 {
            return nil
        }
        throw InvitationProblem.notReady
    }
}
