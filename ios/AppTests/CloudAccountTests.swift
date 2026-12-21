import XCTest
@testable import MilkTap

final class CloudAccountTests: XCTestCase {
    private func makeStore() throws -> TrackerStore {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let store = TrackerStore(fileURL: folder.appendingPathComponent("history"))
        let start = Date(timeIntervalSince1970: 1_735_689_600)
        let feed = Feed(segments: [Segment(side: .right, start: start, end: start.addingTimeInterval(300))])
        try store.update { try $0.apply(.save(feed)) }
        return store
    }

    private func credentials(_ account: String) -> AppleLogin {
        AppleLogin(identityToken: account, authorizationCode: "fixture", nonce: "fixture")
    }

    @MainActor
    func testLoginLeftBehindByUninstallCannotClaimNewHistory() throws {
        let store = try makeStore()
        let api = AccountServiceStub()
        let vault = MemoryVault()
        vault.saved = CloudSession(server: api.server, accountID: "A", appleUser: "A", token: "fixture")
        let cloud = CloudAccount(store: store, api: api, vault: vault)
        XCTAssertFalse(cloud.signedIn)
        XCTAssertNil(vault.saved)
        XCTAssertNil(try store.read().accountID)
        XCTAssertEqual(try store.read().feeds.count, 1)
    }

    @MainActor
    func testOfflineSignOutPreservesHistoryAndRequiresExplicitEraseToSwitchAccounts() async throws {
        let store = try makeStore()
        let vault = MemoryVault()
        let cloud = CloudAccount(store: store, api: AccountServiceStub(), vault: vault)
        await cloud.signIn(credentials("A"), appleUser: "A")
        XCTAssertTrue(cloud.signedIn)
        XCTAssertEqual(vault.saved?.accountID, "A")
        cloud.signOut()
        XCTAssertNil(vault.saved)
        XCTAssertFalse(cloud.signedIn)
        await cloud.signIn(credentials("B"), appleUser: "B")
        XCTAssertFalse(cloud.signedIn)
        XCTAssertNil(vault.saved)
        XCTAssertEqual(try store.read().accountID, "A")
        XCTAssertEqual(try store.read().feeds.count, 1)
        cloud.eraseLocalCopy()
        XCTAssertEqual(try store.read(), TrackerState())
        await cloud.signIn(credentials("B"), appleUser: "B")
        XCTAssertEqual(try store.read().accountID, "B")
        XCTAssertTrue(try store.read().feeds.isEmpty)
        cloud.signOut()
    }

    @MainActor
    func testCannotReplaceSessionUntilKeychainCleanupSucceeds() async throws {
        let store = try makeStore()
        let vault = MemoryVault()
        let cloud = CloudAccount(store: store, api: AccountServiceStub(), vault: vault)
        await cloud.signIn(credentials("A"), appleUser: "A")
        vault.failRemoval = true
        cloud.signOut()
        XCTAssertTrue(cloud.needsSignOutRetry)
        await cloud.signIn(credentials("A"), appleUser: "A")
        XCTAssertFalse(cloud.signedIn)
        vault.failRemoval = false
        cloud.signOut()
        XCTAssertFalse(cloud.needsSignOutRetry)
        XCTAssertNil(vault.saved)
    }

    @MainActor
    func testAccountDeletionClearsLocalCopyOnlyAfterSuccess() async throws {
        let store = try makeStore()
        let vault = MemoryVault()
        let unavailable = AccountServiceStub { throw ServiceError.unavailable }
        let cloud = CloudAccount(store: store, api: unavailable, vault: vault)
        await cloud.signIn(credentials("A"), appleUser: "A")
        await cloud.deleteAccount()
        XCTAssertTrue(cloud.signedIn)
        XCTAssertEqual(try store.read().feeds.count, 1)
        cloud.signOut()

        let retry = CloudAccount(store: store, api: AccountServiceStub(), vault: vault)
        await retry.signIn(credentials("A"), appleUser: "A")
        await retry.deleteAccount()
        XCTAssertFalse(retry.signedIn)
        XCTAssertNil(vault.saved)
        XCTAssertEqual(try store.read(), TrackerState())
    }

    @MainActor
    func testDeletionPreservesNewWidgetFeedStartedDuringRequest() async throws {
        let store = try makeStore()
        let vault = MemoryVault()
        let api = AccountServiceStub { try store.update { try $0.apply(.start(.left)) } }
        let cloud = CloudAccount(store: store, api: api, vault: vault)
        await cloud.signIn(credentials("A"), appleUser: "A")
        await cloud.deleteAccount()
        XCTAssertFalse(cloud.signedIn)
        XCTAssertNil(vault.saved)
        XCTAssertEqual(try store.read().active?.side, .left)
        cloud.eraseLocalCopy()
        XCTAssertEqual(try store.read().active?.side, .left)
    }
}

private final class MemoryVault: SessionVault {
    var saved: CloudSession?
    func read() throws -> CloudSession? { saved }
    func save(_ session: CloudSession) throws { saved = session }
    var failRemoval = false
    func remove() throws {
        if failRemoval { throw KeychainVault.VaultError() }
        saved = nil
    }
}

private struct AccountServiceStub: CloudService {
    let server = URL(string: "https://example.invalid")!
    var onDelete: @Sendable () throws -> Void = {}

    func challenge() async throws -> String { "fixture" }
    func login(_ credentials: AppleLogin) async throws -> LoginResponse {
        LoginResponse(accountID: credentials.identityToken, token: "fixture")
    }
    func sync(_ changes: [FeedChange], token: String) async throws -> [RemoteFeed] {
        throw ServiceError.unavailable
    }
    func signOut(token: String) async throws { throw ServiceError.unavailable }
    func deleteAccount(token: String) async throws { try onDelete() }
}
