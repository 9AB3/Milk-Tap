#if DEBUG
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

    func verify(expectedContainer: String?) throws -> String {
        guard containerID == expectedContainer, !containerID.isEmpty,
              shareID.recordName == CKRecordNameZoneWideShare,
              shareID.zoneID.zoneName == CloudKitZone.family, publicPermission == .none,
              role == .privateUser, permission == .readWrite,
              status == .pending || status == .accepted,
              let owner, !owner.isEmpty, owner != CKCurrentUserDefaultName
        else { throw CloudFailure.invalidInvitation }
        return owner
    }

    static func privateURL(_ value: String) -> URL? {
        guard let url = URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, url.port == nil,
              host == "icloud.com" || host.hasSuffix(".icloud.com") else { return nil }
        return url
    }
}

extension CloudKitZone {
    private func readShare() async throws -> CKShare? {
        do {
            guard let share = try await db.record(for: shareID) as? CKShare else { throw CloudFailure.invalidRecord }
            guard share.publicPermission == .none,
                  share.participants.filter({ $0.role != .owner && $0.acceptanceStatus != .removed }).count <= 1
            else { throw binding.shared ? CloudFailure.removed : CloudFailure.invalidInvitation }
            return share
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
    }

    func partner() async throws -> PartnerInfo? {
        let share = try await readShare()
        let other: CKShare.Participant
        if binding.shared {
            guard let share, let me = share.currentUserParticipant, me.role == .privateUser,
                  me.permission == .readWrite, me.acceptanceStatus == .accepted
            else { throw CloudFailure.removed }
            other = share.owner
        } else {
            guard let person = share?.participants.first(where: {
                $0.role == .privateUser && $0.acceptanceStatus != .removed
            }) else { return nil }
            other = person
        }
        let name = other.userIdentity.nameComponents.flatMap {
            let value = PersonNameComponentsFormatter.localizedString(from: $0, style: .short)
            return value.isEmpty ? nil : value
        }
        guard let shareTag = share?.recordChangeTag else { throw CloudFailure.invalidRecord }
        return PartnerInfo(shareTag: shareTag, name: name, accepted: other.acceptanceStatus == .accepted,
                           url: binding.shared ? nil : share?.url)
    }

    // Resolve a single Apple Account privately. The address is never stored
    // in local history, an app record or an invitation URL created by us.
    func invite(_ address: String) async throws -> PartnerInfo {
        guard !binding.shared, try await partner() == nil else { throw CloudFailure.alreadySharing }
        let person: CKShare.Participant
        if address.contains("@") {
            person = try await container.shareParticipant(forEmailAddress: address)
        } else {
            person = try await container.shareParticipant(forPhoneNumber: address)
        }
        guard person.userIdentity.userRecordID?.recordName != binding.accountID else {
            throw CloudFailure.invalidInvitation
        }
        let share = try await readShare() ?? CKShare(recordZoneID: zone)
        guard share.participants.allSatisfy({ $0.role == .owner || $0.acceptanceStatus == .removed })
        else { throw CloudFailure.alreadySharing }
        share[CKShare.SystemFieldKey.title] = "Milk Tap" as NSString
        share.publicPermission = .none
        person.permission = .readWrite
        share.addParticipant(person)
        try await verifyAccount()
        guard try store.read().binding == binding else { throw CloudFailure.interrupted }
        let saved = try await db.modifyRecords(saving: [share], deleting: [],
                                               savePolicy: .ifServerRecordUnchanged, atomically: true)
        guard let result = saved.saveResults[shareID] else { throw CloudFailure.invalidInvitation }
        _ = try result.get()
        guard let info = try await partner() else { throw CloudFailure.invalidInvitation }
        return info
    }

    func endSharing() async throws {
        guard try await partner() != nil else { throw CloudFailure.removed }
        try await verifyAccount()
        // CloudKit removes only the calling participant when they delete a
        // share in their shared database. Never delete the zone or its feeds.
        _ = try await db.deleteRecord(withID: shareID)
    }

    static func validate(_ metadata: CKShare.Metadata, container: CKContainer) throws -> String {
        let id = metadata.share.recordID
        let policy = InvitationPolicy(containerID: metadata.containerIdentifier, shareID: id,
                                      publicPermission: metadata.share.publicPermission,
                                      role: metadata.participantRole, permission: metadata.participantPermission,
                                      status: metadata.participantStatus,
                                      owner: metadata.ownerIdentity.userRecordID?.recordName ?? id.zoneID.ownerName)
        return try policy.verify(expectedContainer: container.containerIdentifier)
    }

    static func acceptedZone(in container: CKContainer, owner: String?) async throws -> CKRecordZone.ID {
        let zones = try await container.sharedCloudDatabase.allRecordZones().map(\.zoneID).filter {
            $0.zoneName == family && (owner == nil || owner == $0.ownerName)
        }
        guard zones.count == 1, let zone = zones.first else { throw CloudFailure.invalidInvitation }
        return zone
    }
}

@MainActor
final class InvitationInbox: ObservableObject {
    static let shared = InvitationInbox()
    @Published var pending: CKShare.Metadata?

    func receive(_ metadata: CKShare.Metadata) {
        guard SharedTracker.isCloudLab else { return }
        pending = metadata
    }
}

final class InvitationScene: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        InvitationInbox.shared.receive(metadata)
    }
}

extension NotificationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        if SharedTracker.isCloudLab {
            config.delegateClass = InvitationScene.self
            if let metadata = options.cloudKitShareMetadata { InvitationInbox.shared.receive(metadata) }
        }
        return config
    }

    func application(_ application: UIApplication, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        InvitationInbox.shared.receive(metadata)
    }

    // Consume UIKit's untyped dictionary synchronously. Only the validated
    // signal crosses into async work. The account and zone are checked afresh.
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        guard SharedTracker.isCloudLab, CKNotification(fromRemoteNotificationDictionary: userInfo) != nil,
              let store = try? SharedTracker.open(), let model = try? TrackerModel.shared(store)
        else {
            completionHandler(.noData)
            return
        }
        let delivery = BackgroundDelivery(completionHandler)
        let revision = model.state.contentRevision
        Task { @MainActor in
            await model.cloud.refresh()
            if model.state.contentRevision != revision {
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
#endif
