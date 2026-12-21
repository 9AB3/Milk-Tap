import AuthenticationServices
import Combine
import Foundation

@MainActor
final class CloudAccount: ObservableObject {
    private let store: TrackerStore
    private let vault: any SessionVault
    private let api: (any CloudService)?
    private var revocationObserver: AnyCancellable?
    private var transfer: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var retryDelay = 5
    private var anotherPass = false
    private var needsUnlock = false

    @Published private var session: CloudSession?
    @Published private(set) var hasLocalBinding = false
    @Published private(set) var isSyncing = false
    @Published private(set) var isBusy = false
    @Published private(set) var needsSignOutRetry = false
    @Published private(set) var lastSync: Date?
    @Published private(set) var message: String?
    @Published var hasConflict = false

    var onChange: (() -> Void)?
    var signedIn: Bool { session != nil }
    var configured: Bool { api != nil }

    init(store: TrackerStore, api: (any CloudService)? = CloudAPI(), vault: any SessionVault = KeychainVault()) {
        self.store = store
        self.vault = vault
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["MILK_TAP_UI_TEST"] != nil {
            // A temporary UI-test store must not clear a simulator login.
            self.api = nil
            return
        }
        #endif
        self.api = api
        restore()
        revocationObserver = NotificationCenter.default.publisher(
            for: ASAuthorizationAppleIDProvider.credentialRevokedNotification
        ).receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self, signedIn else { return }
            disconnect("Apple sign-in was revoked. Your history is still on this iPhone.")
        }
    }

    private func restore() {
        do {
            let boundID = try store.read().accountID
            hasLocalBinding = boundID != nil
            needsUnlock = false
            guard api != nil, let saved = try vault.read() else { return }
            // Keychain items can survive app deletion. Never attach a fresh
            // local history to an old login or send a token to another server.
            guard saved.accountID == boundID, saved.server == api?.server else {
                try vault.remove()
                return
            }
            session = saved
            ASAuthorizationAppleIDProvider().getCredentialState(forUserID: saved.appleUser) { [weak self] state, error in
                guard error == nil, state == .revoked || state == .notFound else { return }
                Task { @MainActor in
                    guard self?.session == saved else { return }
                    self?.disconnect("Sign in with Apple again to continue syncing.")
                }
            }
        } catch {
            needsUnlock = true
            message = "Couldn’t open your saved sign-in. Unlock your iPhone and try again."
        }
    }

    func challenge() async throws -> String {
        guard let api else { throw ServiceError.unavailable }
        return try await api.challenge()
    }

    func signIn(_ credentials: AppleLogin, appleUser: String) async {
        guard let api, !signedIn, !isBusy, !needsSignOutRetry else { return }
        isBusy = true
        defer { isBusy = false }
        message = nil
        do {
            var login = credentials
            login.expectedAccountID = try store.read().accountID
            let response = try await api.login(login)
            let saved = CloudSession(server: api.server, accountID: response.accountID,
                                     appleUser: appleUser, token: response.token)
            do {
                try store.update { state in
                    guard state.accountID == nil || state.accountID == saved.accountID else {
                        throw HistoryTransfer.Failure.differentAccount
                    }
                    state.accountID = saved.accountID
                }
                hasLocalBinding = true
                try vault.save(saved)
            } catch {
                // No feeds have been uploaded. Discard the unused session.
                Task { try? await api.signOut(token: saved.token) }
                throw error
            }
            session = saved
            needsUnlock = false
            isBusy = false
            onChange?()
            sync()
        } catch HistoryTransfer.Failure.differentAccount, ServiceError.accountMismatch {
            message = "This history is linked to another or deleted account. Use the original Apple Account. Erase this iPhone’s copy only if you no longer need it."
        } catch is KeychainVault.VaultError {
            message = "Couldn’t save your sign-in securely. Unlock this iPhone and try again."
        } catch {
            message = "Couldn’t complete sign-in. Check your connection and try again. Your history is still on this iPhone."
        }
    }

    /// Called on launch, foreground, reconnect, local changes and manual refresh.
    /// Coalesce overlapping triggers, including edits during an upload.
    func sync() {
        guard !isBusy else { return }
        if needsSignOutRetry {
            signOut()
            return
        }
        if needsUnlock { restore() }
        guard let session, let api else { return }
        if transfer != nil {
            anotherPass = true
            return
        }
        retry?.cancel()
        retry = nil
        isSyncing = true
        let worker = HistoryTransfer(store: store, api: api)
        transfer = Task { [weak self] in
            do {
                repeat {
                    self?.anotherPass = false
                    let result = try await worker.exchange(accountID: session.accountID, token: session.token)
                    guard let self, self.session == session, !Task.isCancelled else { return }
                    if result.conflict { hasConflict = true }
                    if result.changed { onChange?() }
                    if result.more { anotherPass = true }
                } while self?.anotherPass == true
                self?.lastSync = Date()
                self?.retryDelay = 5
                self?.message = nil
            } catch {
                guard let self, self.session == session, !Task.isCancelled else { return }
                handleSyncFailure(error)
            }
            self?.isSyncing = false
            self?.transfer = nil
        }
    }

    private func handleSyncFailure(_ error: Error) {
        switch error {
        case ServiceError.unauthorized, ServiceError.reauthenticate, HistoryTransfer.Failure.differentAccount:
            disconnect("Sign in again to continue syncing. Your local history is unchanged.")
        case ServiceError.unavailable, is URLError:
            message = "Couldn’t reach the backup service. Changes are saved on this iPhone and will retry automatically."
            let delay = retryDelay
            retryDelay = min(300, delay * 2)
            retry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                self?.sync()
            }
        default:
            message = "Couldn’t sync this history. Your local data is safe. Try syncing again."
        }
    }

    private func stopSync() {
        transfer?.cancel()
        transfer = nil
        retry?.cancel()
        retry = nil
        retryDelay = 5
        isSyncing = false
    }

    func signOut() {
        guard !isBusy else { return }
        disconnect("Signed out. Your history stays on this iPhone.")
    }

    private func disconnect(_ notice: String) {
        stopSync()
        if let session, let api {
            // Local sign-out must also work without a network.
            Task { try? await api.signOut(token: session.token) }
        }
        session = nil
        needsUnlock = false
        lastSync = nil
        hasConflict = false
        message = notice
        do {
            try vault.remove()
            needsSignOutRetry = false
        } catch {
            needsSignOutRetry = true
            message = "Couldn’t remove the saved sign-in. Unlock this iPhone and retry before closing Milk Tap."
        }
    }

    func deleteAccount() async {
        guard let session, let api, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        stopSync()
        do {
            let before = try store.read()
            guard before.accountID == session.accountID, before.active == nil else {
                message = "Finish the current feed before deleting your account."
                return
            }
            try await api.deleteAccount(token: session.token)
            disconnect("Your account and this iPhone’s copy were deleted.")
            do {
                try store.update { state in
                    // Preserve a feed started in the widget during deletion.
                    guard state == before else { throw TrackerError.staleTimer }
                    state.clearAccount()
                }
                hasLocalBinding = false
                onChange?()
            } catch {
                message = "Cloud account deleted. Your local copy remains on this iPhone. Use Erase local copy when ready."
            }
        } catch ServiceError.reauthenticate {
            disconnect("For security, sign in with Apple again, then choose Delete account within 15 minutes.")
        } catch ServiceError.unauthorized {
            disconnect("The session expired or this account was already deleted. Your local copy remains on this iPhone.")
        } catch {
            message = "Couldn’t confirm account deletion. Check your connection and try again."
        }
    }

    func eraseLocalCopy() {
        guard !signedIn, hasLocalBinding, !isBusy else { return }
        do {
            try vault.remove()
            try store.update { state in
                guard state.active == nil else { throw TrackerError.alreadyRunning }
                state.clearAccount()
            }
            hasLocalBinding = false
            message = "Local copy erased. Your cloud account hasn’t changed."
            onChange?()
        } catch TrackerError.alreadyRunning {
            message = "Finish the current feed before erasing your local copy."
        } catch {
            message = "Couldn’t erase the local copy. Unlock this iPhone and try again."
        }
    }
}
