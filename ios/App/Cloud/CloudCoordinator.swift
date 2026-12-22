import Combine
import UIKit
#if DEBUG
import CloudKit
#endif

@MainActor
final class CloudCoordinator: ObservableObject {
    var onChange: (() -> Void)?
    @Published private(set) var issue: String?
    @Published private(set) var busy = false
    let store: TrackerStore

    init(store: TrackerStore) {
        self.store = store
        #if DEBUG
        guard SharedTracker.isCloudLab else { return }
        guard let identifier = Bundle.main.object(forInfoDictionaryKey: "MilkTapCloudContainer") as? String,
              Self.permitsLab(file: store.fileURL, identifier: identifier, lab: true)
        else {
            issue = "CloudKit isn’t configured for this fictional test build."
            return
        }
        container = CKContainer(identifier: identifier)
        accountObservation = NotificationCenter.default.publisher(for: .CKAccountChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.accountChanged() }
        #endif
    }

    func request() {
        #if DEBUG
        guard container != nil, (try? store.read().binding) != nil else { return }
        if flight != nil { requested = true; return }
        run { try await self.synchronize() }
        #endif
    }

    #if DEBUG
    static func permitsLab(file: URL, identifier: String, lab: Bool) -> Bool {
        lab && file.lastPathComponent == "fictional-lab.json" && identifier.hasPrefix("iCloud.") &&
            identifier.count > 7 && !identifier.contains("$")
    }

    @Published private(set) var partner: PartnerInfo?
    @Published private(set) var missingZone = false
    struct ExistingShare: Identifiable {
        let id = UUID()
        let account: String
        let shareTag: String
        let name: String?
        let snapshot: TrackerState
    }
    @Published var existingShare: ExistingShare?
    private var container: CKContainer?
    private var accountObservation: AnyCancellable?
    private var requested = false
    private var flight: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var retries = 0
    private var registered = Set<SyncBinding>()
    private var backgroundID = UIBackgroundTaskIdentifier.invalid
    private var lastAccountEvent = UUID()
    var configured: Bool { container != nil }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard flight == nil, container != nil else { return }
        retry?.cancel()
        busy = true
        issue = nil
        backgroundID = UIApplication.shared.beginBackgroundTask(withName: "Sync fictional feeds") { [weak self] in
            self?.flight?.cancel()
            self?.endBackgroundTask()
        }
        flight = Task {
            defer {
                self.endBackgroundTask()
                self.busy = false
                self.flight = nil
                if self.requested {
                    self.requested = false
                    self.request()
                }
            }
            do {
                try await work()
                self.retries = 0
            } catch is CancellationError {
                // The durable outbox remains available to the next launch.
            } catch {
                self.handle(error)
            }
            self.onChange?()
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

    private func accountChanged() {
        lastAccountEvent = UUID()
        existingShare = nil
        flight?.cancel()
        registered.removeAll()
        partner = nil
        InvitationInbox.shared.pending = nil
        // Remove participant content from normal access while the new identity
        // is unknown. Resuming requires another explicit connection.
        disconnect("Your Apple Account changed. Reconnect with the original account to resume.")
    }

    private func disconnect(_ reason: String) {
        retry?.cancel()
        do {
            try store.update { $0.disconnect() }
            partner = nil
            missingZone = false
            issue = reason
        } catch { issue = error.localizedDescription }
        onChange?()
    }

    private func channel() throws -> CloudKitZone {
        guard let container, let binding = try store.read().binding else { throw CloudFailure.interrupted }
        return CloudKitZone(container: container, binding: binding, store: store)
    }

    private func synchronize() async throws {
        let zone = try channel()
        try await zone.verifyAccount()
        if !zone.binding.shared { try await zone.ensurePrivateZone(allowCreation: false) }
        let other = try await zone.partner()
        try Task.checkCancellation()
        partner = other
        missingZone = false
        let current = try store.read()
        guard current.binding == zone.binding, current.syncEnabled else { return }
        UIApplication.shared.registerForRemoteNotifications()
        if !registered.contains(zone.binding) {
            do {
                try await zone.subscribe()
                registered.insert(zone.binding)
            } catch {
                issue = "Background updates are unavailable. Open Milk Tap or tap Sync Now to refresh."
            }
        }
        let exchange = ZoneExchange(store: store, binding: zone.binding, transport: zone)
        try await exchange.exchange { [weak self] in self?.onChange?() }
    }

    func pause() {
        flight?.cancel()
        retry?.cancel()
        requested = false
        do {
            try store.update { $0.syncEnabled = false }
            issue = nil
            onChange?()
        } catch { issue = error.localizedDescription }
    }

    func enable(snapshot: TrackerState, recreate: Bool = false, approved: ExistingShare? = nil) {
        guard let container else { return }
        run {
            let id = try await CloudKitZone.account(container)
            guard snapshot.ownerAccountID == nil || id == snapshot.ownerAccountID else {
                throw CloudFailure.wrongAccount
            }
            let binding = snapshot.binding ?? SyncBinding(accountID: id, zoneName: CloudKitZone.family,
                                                          ownerName: CKCurrentUserDefaultName, shared: false)
            let zone = CloudKitZone(container: container, binding: binding, store: self.store)
            if !binding.shared {
                try await zone.ensurePrivateZone(allowCreation: snapshot.binding == nil || recreate)
            }
            let other = try await zone.partner()
            try await zone.verifyAccount()
            // A replacement phone might already have an unrelated local log.
            // Obtain explicit consent before uploading it into an existing share.
            if let other, snapshot.binding == nil, snapshot.active != nil || !snapshot.feeds.isEmpty,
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

    func invite(_ address: String) {
        run {
            let channel = try self.channel()
            guard try self.store.read().syncEnabled else { throw CloudFailure.interrupted }
            try await channel.verifyAccount()
            let info = try await channel.invite(address.trimmingCharacters(in: .whitespacesAndNewlines))
            try Task.checkCancellation()
            self.partner = info
        }
    }

    func openLink(_ value: String) {
        guard let container, let url = InvitationPolicy.privateURL(value) else {
            issue = Self.message(CloudFailure.invalidInvitation)
            return
        }
        run {
            _ = try await CloudKitZone.account(container)
            let metadata = try await container.shareMetadata(for: url)
            _ = try CloudKitZone.validate(metadata, container: container)
            try Task.checkCancellation()
            InvitationInbox.shared.receive(metadata)
        }
    }

    // A nil invitation is an explicit request to reconnect on a replacement
    // device. Never guess between multiple shared zones.
    func join(_ invitation: CKShare.Metadata?, snapshot: TrackerState, includeLocal: Bool) {
        guard let container else { return }
        let event = lastAccountEvent
        run {
            let account = try await CloudKitZone.account(container)
            guard snapshot.ownerAccountID == nil || snapshot.ownerAccountID == account else {
                throw CloudFailure.wrongAccount
            }
            let owner = try invitation.map { try CloudKitZone.validate($0, container: container) }
            if snapshot.binding?.shared == true {
                guard owner == snapshot.binding?.ownerName else { throw CloudFailure.alreadySharing }
                try await self.synchronize()
                return
            }
            guard snapshot.active == nil else { throw TrackerError.alreadyRunning }
            if snapshot.binding != nil {
                guard try await self.channel().partner() == nil else { throw CloudFailure.alreadySharing }
            }
            if let invitation, invitation.participantStatus == .pending {
                try Task.checkCancellation()
                _ = try await container.accept(invitation)
            }
            let zone = try await CloudKitZone.acceptedZone(in: container, owner: owner)
            let binding = SyncBinding(accountID: account, zoneName: zone.zoneName, ownerName: zone.ownerName, shared: true)
            let channel = CloudKitZone(container: container, binding: binding, store: self.store)
            _ = try await channel.partner()
            try await channel.verifyAccount()
            guard event == self.lastAccountEvent else { throw CloudFailure.interrupted }
            try self.store.update { current in
                guard current.contentRevision == snapshot.contentRevision, current.binding == snapshot.binding
                else { throw TrackerError.historyChanged }
                current.disconnect()
                try current.connect(binding, includeLocal: includeLocal)
            }
            self.onChange?()
            try await self.synchronize()
        }
    }

    func stopSharing() {
        run {
            let zone = try self.channel()
            try await zone.verifyAccount()
            try await zone.endSharing()
            try Task.checkCancellation()
            self.partner = nil
            if zone.binding.shared { self.disconnect("You left sharing. This iPhone’s own history is available again.") }
        }
    }

    static func message(_ error: Error) -> String {
        if let local = error as? TrackerError { return local.localizedDescription }
        if let ck = error as? CKError {
            switch ck.code {
            case .quotaExceeded:
                return "iCloud storage is full. Your changes are saved here. Free space and tap Sync Now."
            case .networkFailure, .networkUnavailable, .serviceUnavailable, .requestRateLimited, .zoneBusy:
                return "Waiting for connection. Changes are saved on this iPhone."
            case .notAuthenticated:
                return "Sign in to the original Apple Account in Settings to use iCloud."
            case .permissionFailure, .unknownItem, .zoneNotFound, .userDeletedZone:
                return "Sharing unavailable. Check access or ask for a new private invitation."
            default: break
            }
        }
        switch error {
        case CloudFailure.removed: return "Sharing has ended. This iPhone’s own history is available again."
        case CloudFailure.signedOut, CloudFailure.wrongAccount:
            return "iCloud disconnected. Use the original Apple Account to reconnect."
        case CloudFailure.privateZoneMissing:
            return "The private iCloud history is missing. Local feeds are safe. Choose whether to upload them again."
        case CloudFailure.alreadySharing: return "Finish your existing sharing arrangement first."
        case CloudFailure.invalidInvitation:
            return "No matching private invitation. Check the Apple Account or ask your partner for a new link."
        case CloudFailure.invalidRecord: return "An iCloud record couldn’t be validated. Your history is safe here."
        default: return "iCloud unavailable. Your changes are saved here. Try again later."
        }
    }

    private func handle(_ error: Error) {
        let code = (error as? CKError)?.code
        let reason = Self.message(error)
        let participant = (try? store.read().binding?.shared) == true
        switch error {
        case CloudFailure.signedOut, CloudFailure.wrongAccount:
            disconnect(reason)
            return
        case CloudFailure.privateZoneMissing: missingZone = true
        case CloudFailure.removed:
            if participant { disconnect(reason); return }
            partner = nil
        default: break
        }
        if participant && (code == .userDeletedZone || code == .zoneNotFound || code == .permissionFailure ||
                           code == .notAuthenticated) {
            disconnect(reason)
            return
        }
        issue = reason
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
    #endif
}
