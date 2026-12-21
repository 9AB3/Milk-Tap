import AuthenticationServices
import SwiftUI

struct AccountView: View {
    @ObservedObject var cloud: CloudAccount
    @State private var confirmation: Action?

    private enum Action: String, Identifiable {
        case signOut = "Sign out"
        case erase = "Erase local copy"
        case delete = "Delete account"

        var id: Self { self }

        var explanation: String {
            switch self {
            case .signOut:
                return "Your history stays visible on this iPhone. Backups pause until you sign in to the same account."
            case .erase:
                return "This removes every feed and reminder setting on this iPhone. Changes that haven’t synced will be lost. Your cloud backup stays intact."
            case .delete:
                return "Permanently delete your account, cloud history and this iPhone’s copy, including unsynced feeds. Other devices may still have local copies. This can’t be undone."
            }
        }
    }

    var body: some View {
        Form {
            Section {
                Label(cloud.signedIn ? "Signed in with Apple" : "Private by default",
                      systemImage: cloud.signedIn ? "checkmark.icloud" : "lock.shield")
                    .font(.headline)
                    .foregroundStyle(Color.milkSage)
                if let message = cloud.message {
                    Text(message)
                }
                if cloud.hasConflict {
                    Text("Another device changed a feed first. We kept that version. Review your history and make any corrections.")
                    Button("Dismiss notice") { cloud.hasConflict = false }
                }
                if cloud.isBusy { ProgressView("Updating account…") }
            }
            .listRowBackground(Color.milkSurface)

            if cloud.needsSignOutRetry {
                Button("Retry sign out") { cloud.signOut() }
                    .listRowBackground(Color.milkSurface)
            } else if cloud.signedIn {
                Section {
                    if cloud.isSyncing {
                        ProgressView("Syncing history…")
                    } else if let date = cloud.lastSync {
                        LabeledContent("Last synced", value: date.formatted(date: .abbreviated, time: .shortened))
                    }
                    Button("Sync now") { cloud.sync() }
                        .disabled(cloud.isSyncing)
                } footer: {
                    Text("Open Milk Tap on each iPhone to sync completed feeds. The running timer and reminder preferences stay on each device.")
                }
                .listRowBackground(Color.milkSurface)

                Section {
                    Button(Action.signOut.rawValue) { confirmation = .signOut }
                    Button(Action.delete.rawValue, role: .destructive) { confirmation = .delete }
                } footer: {
                    Text("Account deletion requires a recent sign-in. Erase any remaining local copies on other devices separately.")
                }
                .listRowBackground(Color.milkSurface)
            } else {
                Section {
                    if cloud.configured {
                        Text("Sign in to create or recover an account. Milk Tap will send completed feed times, sides and durations to its backup service on Render and merge them with this account’s history.")
                        AppleSignIn(cloud: cloud)
                    } else {
                        Text("Cloud backup isn’t configured for this build. You can still track and edit feeds on this iPhone.")
                    }
                } footer: {
                    Text("Without a backup, deleting the app can permanently remove your history.")
                }
                .listRowBackground(Color.milkSurface)

                if cloud.hasLocalBinding {
                    Section {
                        Button(Action.erase.rawValue, role: .destructive) { confirmation = .erase }
                    } footer: {
                        Text("This history is linked to an account. To use a different Apple Account, first confirm your backup, then erase this iPhone’s copy.")
                    }
                    .listRowBackground(Color.milkSurface)
                }
            }
        }
        .disabled(cloud.isBusy)
        .scrollContentBackground(.hidden)
        .background(Color.milkBackground)
        .tint(.milkSage)
        .navigationTitle("Account & backup")
        .navigationBarTitleDisplayMode(.inline)
        .alert(item: $confirmation) { action in
            Alert(
                title: Text(action.rawValue + "?"),
                message: Text(action.explanation),
                primaryButton: .destructive(Text(action.rawValue)) {
                    switch action {
                    case .signOut: cloud.signOut()
                    case .erase: cloud.eraseLocalCopy()
                    case .delete: Task { await cloud.deleteAccount() }
                    }
                },
                secondaryButton: .cancel()
            )
        }
    }
}

private struct AppleSignIn: View {
    @ObservedObject var cloud: CloudAccount
    @Environment(\.colorScheme) private var scheme
    @State private var nonce: String?
    @State private var requestState: String?
    @State private var fetchID = UUID()
    @State private var failed = false
    @State private var signInError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let signInError {
                Text(signInError).foregroundStyle(Color.milkRose)
            }
            if failed {
                Text("Couldn’t reach the sign-in service.")
                Button("Try again") { fetchID = UUID() }
            } else if let nonce {
                SignInWithAppleButton(.signIn) { request in
                    // The backend consumes this challenge once, and verifies
                    // the same literal nonce in Apple's signed identity token.
                    let state = UUID().uuidString
                    requestState = state
                    request.state = state
                    request.nonce = nonce
                } onCompletion: { result in
                    complete(result, nonce: nonce)
                }
                .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
                .frame(height: 50)
            } else {
                ProgressView("Preparing sign-in…")
            }
        }
        .task(id: fetchID) {
            failed = false
            do {
                // Refresh before expiry while this screen is open. Never
                // replace a nonce in the middle of an Apple sign-in sheet.
                while !Task.isCancelled, requestState == nil {
                    let next = try await cloud.challenge()
                    guard !Task.isCancelled, requestState == nil else { return }
                    nonce = next
                    try await Task.sleep(for: .seconds(480))
                }
            } catch {
                if !Task.isCancelled, requestState == nil { failed = true }
            }
        }
    }

    private func complete(_ result: Result<ASAuthorization, Error>, nonce: String) {
        defer {
            requestState = nil
            self.nonce = nil
            fetchID = UUID()
        }
        signInError = nil
        switch result {
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code != .canceled {
                signInError = "Apple couldn’t complete sign-in. Please try again."
            }
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let requestState, credential.state == requestState,
                  let identity = credential.identityToken, let token = String(data: identity, encoding: .utf8),
                  let code = credential.authorizationCode, let authorizationCode = String(data: code, encoding: .utf8)
            else {
                signInError = "Couldn’t verify the Apple response. Please try again."
                return
            }
            let login = AppleLogin(identityToken: token, authorizationCode: authorizationCode, nonce: nonce)
            let user = credential.user
            Task { await cloud.signIn(login, appleUser: user) }
        }
    }
}
