import CloudKit
import UIKit

/// Values are taken from Apple's metadata, never from query parameters.
struct InvitationPolicy {
    let containerID: String
    let shareID: CKRecord.ID
    let publicPermission: CKShare.ParticipantPermission
    let role: CKShare.ParticipantRole
    let permission: CKShare.ParticipantPermission
    let status: CKShare.ParticipantAcceptanceStatus
    let owner: String?

    func verify(expectedContainer: String?, expectedZone: String = CloudKitZone.family) throws -> String {
        guard containerID == expectedContainer, !containerID.isEmpty,
              shareID.recordName == CKRecordNameZoneWideShare,
              shareID.zoneID.zoneName == expectedZone, !expectedZone.isEmpty, publicPermission == .none,
              role == .privateUser, permission == .readWrite,
              status == .pending || status == .accepted,
              let owner, !owner.isEmpty, owner != CKCurrentUserDefaultName,
              shareID.zoneID.ownerName == CKCurrentUserDefaultName || shareID.zoneID.ownerName == owner
        else { throw CloudFailure.invalidInvitation }
        return owner
    }

    /// Use only metadata returned by Apple. Accepted invitations are safe to
    /// reopen without replaying the acceptance request.
    @MainActor
    func acceptIfNeeded(expectedContainer: String?, expectedZone: String,
                        using accept: () async throws -> Void) async throws -> String {
        let identity = try verify(expectedContainer: expectedContainer, expectedZone: expectedZone)
        if status == .pending {
            try Task.checkCancellation()
            try await accept()
        }
        return identity
    }

    static func privateURL(_ value: String) -> URL? {
        guard let url = URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, url.port == nil,
              host == "icloud.com" || host.hasSuffix(".icloud.com") else { return nil }
        return url
    }
}

/// Acceptance and downloading the shared zone are separate operations.
/// If the latter fails, retrying this same review need only repeat the reads.
/// A fresh invitation or account must establish authorisation independently.
@MainActor
final class AcceptanceReceipt<Metadata: AnyObject> {
    private weak var accepted: Metadata?
    private var account: String?

    func submit(_ metadata: Metadata, account: String, accept: () async throws -> Void) async throws {
        guard metadata !== accepted || account != self.account else { return }
        try await accept()
        try Task.checkCancellation()
        accepted = metadata
        self.account = account
    }

    func clear() {
        accepted = nil
        account = nil
    }
}

/// This adapter lives for one serial operation. It never persists an address,
/// participant, CKShare or link alongside the user's feeding records.
@MainActor
final class CloudKitInvitation: OwnerInvitationTransport {
    private let channel: CloudKitZone
    private var existing: CKShare?
    private var recipient: CKShare.Participant?
    private var inspectedZone: CKRecordZone?
    private var explicitCheck = false

    init(_ channel: CloudKitZone) {
        self.channel = channel
    }

    func verify() async throws {
        guard !channel.binding.shared else { throw InvitationProblem.existing }
        try await channel.verifyAccount()
        try channel.configuration.requireConsent(channel.store, binding: channel.binding)
        explicitCheck = true
    }

    func read() async throws -> PartnerInfo? {
        guard !channel.binding.shared else { throw CloudFailure.ineligible }
        let zone: CKRecordZone
        do { zone = try await channel.ensurePrivateZone(allowCreation: false) }
        catch CloudFailure.privateZoneMissing { throw CloudFailure.privateZoneMissing }
        catch {
            // Preserve retry hints on the ordinary sync path.
            guard explicitCheck else { throw error }
            throw InvitationFailure(error, stage: .zone, configuration: channel.configuration)
        }
        let share = try await channel.readShare()
        try Task.checkCancellation()
        if zone.share != nil && share == nil { throw InvitationProblem.notReady }
        existing = share
        inspectedZone = zone
        guard let share else { return nil }
        if let info = try channel.partnerInfo(share, matching: recipient) { return info }
        guard let tag = share.recordChangeTag, !tag.isEmpty else { throw InvitationProblem.notReady }
        throw InvitationReadIssue.ownerOnly(tag)
    }

    func lookup(_ contact: InvitationContact) async throws -> InvitationIdentity {
        guard let inspectedZone else { throw InvitationProblem.invalidZone }
        do { try SharingValidation.writable(inspectedZone.capabilities) }
        catch { throw InvitationFailure(error, stage: .zone, configuration: channel.configuration) }
        let person: CKShare.Participant
        switch contact {
        case .email(let email): person = try await channel.container.shareParticipant(forEmailAddress: email)
        case .phone(let phone): person = try await channel.container.shareParticipant(forPhoneNumber: phone)
        }
        let identity = try SharingValidation.identity(
            hasAccount: person.userIdentity.hasiCloudAccount, user: person.userIdentity.userRecordID?.recordName,
            owner: channel.binding.accountID, matchesOwner: existing.map { person.isEqual($0.owner) } == true,
            role: person.role
        )
        recipient = identity.hasAccount && !identity.isOwner ? person : nil
        return identity
    }

    func save() async throws -> PartnerInfo? {
        guard let inspectedZone, !channel.binding.shared, let recipient else { throw InvitationProblem.invalidShare }
        try SharingValidation.writable(inspectedZone.capabilities)
        let share = existing ?? CloudKitZone.makeInvitation(zone: channel.zone,
                                                           lab: channel.configuration == .developmentLab)
        guard share.recordID == channel.shareID, share.publicPermission == .none else {
            throw InvitationProblem.invalidConfiguration
        }
        guard share.participants.allSatisfy({ $0.role == .owner || $0.acceptanceStatus == .removed })
        else { throw InvitationProblem.existing }
        // A reused private share already has the correct public permission.
        // Changing publicPermission can remove pending participants.
        if recipient.role == .unknown { recipient.role = .privateUser }
        recipient.permission = .readWrite
        share.addParticipant(recipient)
        let guests = share.participants.filter { $0.role != .owner && $0.acceptanceStatus != .removed }
        guard guests.count == 1, let guest = guests.first, guest.isEqual(recipient),
              guest.role == .privateUser, guest.permission == .readWrite else {
            throw InvitationProblem.invalidParticipant
        }
        try channel.configuration.requireConsent(channel.store, binding: channel.binding)
        try Task.checkCancellation()
        let saved = try await channel.db.modifyRecords(saving: [share], deleting: [],
                                                       savePolicy: .ifServerRecordUnchanged, atomically: true)
        // A successful operation can contain a failed item. The server's
        // returned record carries its change tag, participants and URL.
        guard let confirmed = try CloudWrites.savedShare(saved.saveResults, for: share) else { return nil }
        try Task.checkCancellation()
        try channel.configuration.requireConsent(channel.store, binding: channel.binding)
        do { return try channel.partnerInfo(confirmed, matching: recipient) }
        catch InvitationProblem.notReady { return nil }
        catch { throw InvitationFailure(error, stage: .prepare, configuration: channel.configuration) }
    }

    func cancel(expectedTag: String) async throws {
        try await channel.verifyAccount()
        try await channel.endSharing(expectedTag: expectedTag)
    }
}

extension CloudKitZone {
    /// Apple documents an existing hierarchy as one cause of invalidArguments
    /// on a zone share. On explicit Check only, look for positive evidence
    /// without fetching payloads, persisting a token or touching the outbox.
    func hasSharedHierarchy() async throws -> Bool {
        guard !binding.shared else { throw CloudFailure.ineligible }
        var token: CKServerChangeToken?
        for _ in 0..<4 {
            try await verifyAccount()
            try configuration.requireConsent(store, binding: binding)
            let page = try await db.recordZoneChanges(inZoneWith: zone, since: token,
                                                      desiredKeys: [], resultsLimit: 200)
            var candidates = Set<CKRecord.ID>()
            for result in page.modificationResultsByID.values {
                let record = try result.get().record
                let candidate = record is CKShare ? record.recordID : record.share?.recordID
                guard let candidate, SharingValidation.hierarchy(candidate, zone: zone) else { continue }
                candidates.insert(candidate)
            }
            if !candidates.isEmpty {
                try await verifyAccount()
                try configuration.requireConsent(store, binding: binding)
                let current = try await db.records(for: Array(candidates), desiredKeys: [])
                let found = try SharingValidation.confirmHierarchy(candidates, results: current)
                try await verifyAccount()
                try configuration.requireConsent(store, binding: binding)
                if found { return true }
            }
            if !page.moreComing { break }
            token = page.changeToken
        }
        return false
    }

    fileprivate func readShare() async throws -> CKShare? {
        do {
            guard let share = try await db.record(for: shareID) as? CKShare else { throw CloudFailure.invalidRecord }
            return share
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
    }

    func partner() async throws -> PartnerInfo? {
        guard let share = try await readShare() else {
            if binding.shared { throw CloudFailure.removed }
            return nil
        }
        return try partnerInfo(share)
    }

    // Acceptance may be confirmed before the membership record is visible.
    // This grace period is only for initial setup, never a revocation check.
    func acceptedPartner() async throws -> PartnerInfo {
        for delay in [0, 400, 1200] {
            if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
            try await verifyAccount()
            do {
                if let info = try await partner() { return info }
            } catch CloudFailure.removed { continue }
            catch InvitationProblem.notReady { continue }
        }
        throw CloudFailure.invalidInvitation
    }

    /// The same privacy checks apply to both save results and recovered shares.
    /// No URL may be presented from a public, different or ambiguous share.
    func partnerInfo(_ share: CKShare, matching expected: CKShare.Participant? = nil) throws -> PartnerInfo? {
        let guests = share.participants.filter { $0.role != .owner && $0.acceptanceStatus != .removed }
        guard share.recordID == shareID, share.publicPermission == .none, guests.count <= 1
        else {
            if binding.shared { throw CloudFailure.removed }
            throw InvitationProblem.invalidShare
        }
        let other: CKShare.Participant
        if binding.shared {
            guard let me = share.currentUserParticipant, let guest = guests.first, guest.isEqual(me),
                  guest.role == .privateUser, guest.permission == .readWrite, guest.acceptanceStatus == .accepted,
                  me.role == .privateUser,
                  me.permission == .readWrite, me.acceptanceStatus == .accepted
            else { throw CloudFailure.removed }
            if let name = share.owner.userIdentity.userRecordID?.recordName,
               name != binding.ownerName { throw CloudFailure.removed }
            other = share.owner
        } else {
            guard let person = guests.first else {
                if expected != nil || share.participants.isEmpty { throw InvitationProblem.notReady }
                return nil
            }
            try SharingValidation.recipient(role: person.role, permission: person.permission,
                                            status: person.acceptanceStatus,
                                            matches: expected.map { person.isEqual($0) } ?? true)
            other = person
        }
        let name = other.userIdentity.nameComponents.flatMap {
            let value = PersonNameComponentsFormatter.localizedString(from: $0, style: .short)
            return value.isEmpty ? nil : value
        }
        guard let tag = share.recordChangeTag, !tag.isEmpty else { throw InvitationProblem.notReady }
        let accepted = binding.shared || other.acceptanceStatus == .accepted
        let link = !binding.shared && !accepted ? share.url : nil
        if let link, InvitationPolicy.privateURL(link.absoluteString) == nil { throw InvitationProblem.invalidShare }
        return PartnerInfo(shareTag: tag, name: name, accepted: accepted, url: link)
    }

    static func makeInvitation(zone: CKRecordZone.ID, lab: Bool) -> CKShare {
        let share = CKShare(recordZoneID: zone)
        share[CKShare.SystemFieldKey.title] = (lab ? "Milk Tap · Development" : "Milk Tap") as NSString
        share.publicPermission = .none
        return share
    }

    func endSharing(expectedTag: String?) async throws {
        guard let current = try await partner() else { throw CloudFailure.removed }
        guard binding.shared || current.shareTag == expectedTag else { throw TrackerError.historyChanged }
        try await verifyAccount()
        // CloudKit removes only the calling participant when they delete a
        // share in their shared database. Never delete the zone or its feeds.
        _ = try await db.deleteRecord(withID: shareID)
    }

    static func policy(for metadata: CKShare.Metadata) -> InvitationPolicy {
        let id = metadata.share.recordID
        return InvitationPolicy(containerID: metadata.containerIdentifier, shareID: id,
                                      publicPermission: metadata.share.publicPermission,
                                      role: metadata.participantRole, permission: metadata.participantPermission,
                                      status: metadata.participantStatus,
                                      owner: metadata.ownerIdentity.userRecordID?.recordName ?? id.zoneID.ownerName)
    }

    static func validate(_ metadata: CKShare.Metadata, container: CKContainer) throws -> String {
        try policy(for: metadata).verify(expectedContainer: container.containerIdentifier,
                                         expectedZone: CloudConfiguration.current.zoneName)
    }

    static func acceptedZone(in container: CKContainer, owner: String?) async throws -> CKRecordZone.ID {
        try await InvitationZoneLookup.resolve(owner: owner, zoneName: CloudConfiguration.current.zoneName) {
            try await container.sharedCloudDatabase.allRecordZones().map(\.zoneID)
        }
    }
}

/// A just-accepted zone may appear in the shared database a little later.
/// Only retry reads for that exact owner. Never repeat the acceptance request
/// or substitute an unrelated person's zone while waiting.
enum InvitationZoneLookup {
    static func resolve(owner: String?, zoneName: String,
                        wait: (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
                        read: () async throws -> [CKRecordZone.ID]) async throws -> CKRecordZone.ID {
        guard !zoneName.isEmpty else { throw CloudFailure.invalidInvitation }
        for delay in [0, 400, 1200] {
            try Task.checkCancellation()
            if delay > 0 { try await wait(.milliseconds(delay)) }
            let zones = try await read().filter {
                $0.zoneName == zoneName && !$0.ownerName.isEmpty && $0.ownerName != CKCurrentUserDefaultName
                    && (owner == nil || owner == $0.ownerName)
            }
            try Task.checkCancellation()
            if zones.count == 1, let zone = zones.first { return zone }
            guard zones.isEmpty, owner != nil else { throw CloudFailure.invalidInvitation }
        }
        throw CloudFailure.invalidInvitation
    }
}

enum InvitationSource { case coldLaunch, runningScene, application, pastedLink }

/// Keep a cold-launch invitation until SwiftUI has a model. Receiving an
/// invitation never grants access. Review and acceptance are separate steps.
@MainActor
final class CloudInbox<Metadata>: ObservableObject {
    @Published var pending: Metadata?
    private(set) var source: InvitationSource?
    private let configuration: CloudConfiguration

    init(configuration: CloudConfiguration) { self.configuration = configuration }

    func receive(_ metadata: Metadata, via source: InvitationSource) {
        guard configuration.transport != .none else { return }
        self.source = source
        pending = metadata
    }
}

typealias InvitationInbox = CloudInbox<CKShare.Metadata>
@MainActor private let appInbox = InvitationInbox(configuration: .current)
extension CloudInbox where Metadata == CKShare.Metadata {
    static var shared: InvitationInbox { appInbox }

    // New scenes can deliver the same connection options at configuration
    // and willConnect. Reattached scenes may deliver only the latter.
    func receiveConnection(_ options: UIScene.ConnectionOptions) {
        guard let incoming = options.cloudKitShareMetadata else { return }
        if let pending, pending.containerIdentifier == incoming.containerIdentifier,
           pending.share.recordID == incoming.share.recordID,
           pending.participantStatus == incoming.participantStatus { return }
        receive(incoming, via: .coldLaunch)
    }
}

final class InvitationScene: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        InvitationInbox.shared.receiveConnection(connectionOptions)
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        InvitationInbox.shared.receive(metadata, via: .runningScene)
    }
}

extension NotificationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        if CloudConfiguration.current.transport != .none {
            config.delegateClass = InvitationScene.self
            InvitationInbox.shared.receiveConnection(options)
        }
        return config
    }

    func application(_ application: UIApplication, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        InvitationInbox.shared.receive(metadata, via: .application)
    }

    // Consume UIKit's untyped dictionary synchronously. Only the validated
    // signal crosses into async work. The account and zone are checked afresh.
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        guard CloudConfiguration.current.transport != .none,
              let change = CKNotification(fromRemoteNotificationDictionary: userInfo),
              change.containerIdentifier == CloudConfiguration.containerID,
              let model = try? TrackerModel.sharingTarget(), model.state.binding != nil
        else {
            completionHandler(.noData)
            return
        }
        let delivery = BackgroundDelivery(completionHandler)
        let revision = model.state.contentRevision
        let dayMinutes = model.state.feedingDayMinutes
        let zone = model.state.reportingTimeZone
        Task { @MainActor in
            await model.cloud.refresh()
            if model.state.contentRevision != revision || model.state.feedingDayMinutes != dayMinutes ||
                model.state.reportingTimeZone != zone {
                delivery.finish(.newData)
            } else {
                delivery.finish(model.cloud.issue == nil ? .noData : .failed)
            }
        }
    }
}

/// Leave time for iOS to suspend the app even when CloudKit is unresponsive.
/// A late response may still commit to the outbox but cannot complete twice.
@MainActor
final class BackgroundDelivery {
    private var callback: ((UIBackgroundFetchResult) -> Void)?
    private var deadline: Task<Void, Never>?

    init(_ callback: @escaping (UIBackgroundFetchResult) -> Void, timeout: Duration = .seconds(23)) {
        self.callback = callback
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: timeout) } catch { return }
            self?.finish(.failed)
        }
    }

    func finish(_ result: UIBackgroundFetchResult) {
        guard let callback else { return }
        self.callback = nil
        deadline?.cancel()
        callback(result)
    }
}
