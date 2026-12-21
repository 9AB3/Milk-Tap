import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import MilkCore

final class CloudTests: XCTestCase {
    func testTransportUsesHTTPSAndNeverEmbedsCredentials() {
        XCTAssertNil(CloudAPI(baseURL: ""))
        XCTAssertNil(CloudAPI(baseURL: "http://example.invalid"))
        XCTAssertNil(CloudAPI(baseURL: "https://user@example.invalid"))
        XCTAssertNil(CloudAPI(baseURL: "https://example.invalid?debug"))
        XCTAssertNotNil(CloudAPI(baseURL: "https://example.invalid"))
    }

    func testWireFormatAndSessionLifecycle() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ServerStub.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let api = try XCTUnwrap(CloudAPI(baseURL: "https://example.invalid", session: session))
        let nonce = try await api.challenge()
        let credentials = AppleLogin(identityToken: "fixture", authorizationCode: "test-code", nonce: nonce, expectedAccountID: "account-one")
        let login = try await api.login(credentials)
        XCTAssertEqual(login.accountID, "account-one")
        let feed = Self.fixture()
        let create = FeedChange(id: feed.id, mutationID: UUID(), baseVersion: 0, segments: feed.segments)
        let deletion = FeedChange(id: UUID(), mutationID: UUID(), baseVersion: 3, segments: nil)
        let records = try await api.sync([create, deletion], token: login.token)
        XCTAssertEqual(records.map(\.version), [1, 4])
        XCTAssertEqual(records.map(\.mutationID), [create.mutationID, deletion.mutationID])
        XCTAssertEqual(records.first?.segments?.first?.start, Date(timeIntervalSince1970: 1_735_689_600.123))
        XCTAssertNil(records.last?.segments)
        do {
            try await api.deleteAccount(token: login.token)
            XCTFail("A fresh sign-in is required")
        } catch ServiceError.reauthenticate {}
        try await api.signOut(token: login.token)
    }

    func testAResponseMustAcknowledgeEveryWrite() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ServerStub.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let api = try XCTUnwrap(CloudAPI(baseURL: "https://example.invalid", session: session))
        let change = FeedChange(id: UUID(), mutationID: UUID(), baseVersion: 0, segments: nil)
        do {
            _ = try await api.sync([change], token: "missing-records")
            XCTFail("Missing acknowledgements must stop the upload loop")
        } catch ServiceError.invalidResponse {}
    }

    func testLargeBacklogDrainsInBoundedBatches() async throws {
        let store = try makeStore()
        try store.update {
            for _ in 1...103 { try $0.apply(.save(Self.fixture())) }
        }
        let api = EchoService { changes in XCTAssertLessThanOrEqual(changes.count, 100) }
        let worker = HistoryTransfer(store: store, api: api)
        let first = try await worker.exchange(accountID: "A", token: "fixture")
        XCTAssertTrue(first.more)
        XCTAssertEqual(try store.read().pendingChanges.count, 3)
        let next = try await worker.exchange(accountID: "A", token: "fixture")
        XCTAssertFalse(next.more)
        XCTAssertEqual(try store.read().feeds.count, 103)
    }

    func testDoesNotUploadOrMergeAcrossAccountChanges() async throws {
        let store = try makeStore()
        try store.update { try $0.apply(.save(Self.fixture())) }
        let neverSend = EchoService { _ in XCTFail("Another account must not see this history") }
        do {
            _ = try await HistoryTransfer(store: store, api: neverSend).exchange(accountID: "B", token: "fixture")
            XCTFail("The store belongs to A")
        } catch HistoryTransfer.Failure.differentAccount {}

        let changeDuringRequest = EchoService { _ in
            try store.update {
                $0.clearAccount()
                $0.accountID = "B"
            }
        }
        do {
            let worker = HistoryTransfer(store: store, api: changeDuringRequest)
            _ = try await worker.exchange(accountID: "A", token: "fixture")
            XCTFail("The stale response belongs to A")
        } catch HistoryTransfer.Failure.differentAccount {}
        XCTAssertEqual(try store.read().accountID, "B")
        XCTAssertTrue(try store.read().feeds.isEmpty)
    }

    func testWidgetCanStartWhileSyncIsInFlight() async throws {
        let store = try makeStore()
        try store.update { try $0.apply(.save(Self.fixture())) }
        let api = EchoService { _ in try store.update { try $0.apply(.start(.right)) } }
        let result = try await HistoryTransfer(store: store, api: api).exchange(accountID: "A", token: "fixture")
        XCTAssertFalse(result.conflict)
        XCTAssertEqual(try store.read().active?.side, .right)
        XCTAssertEqual(try store.read().feeds.count, 1)
    }

    private func makeStore() throws -> TrackerStore {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = TrackerStore(fileURL: directory.appendingPathComponent("history"))
        try store.update { $0.accountID = "A" }
        return store
    }

    private static func fixture() -> Feed {
        let start = Date(timeIntervalSince1970: 1_735_689_600.1234)
        return Feed(segments: [Segment(side: .left, start: start, end: start.addingTimeInterval(480))])
    }
}

private struct EchoService: CloudService {
    let server = URL(string: "https://example.invalid")!
    let duringRequest: @Sendable ([FeedChange]) throws -> Void

    func challenge() async throws -> String { throw ServiceError.unavailable }
    func login(_ credentials: AppleLogin) async throws -> LoginResponse { throw ServiceError.unavailable }
    func signOut(token: String) async throws {}
    func deleteAccount(token: String) async throws {}

    func sync(_ changes: [FeedChange], token: String) async throws -> [RemoteFeed] {
        try duringRequest(changes)
        return changes.map {
            RemoteFeed(id: $0.id, mutationID: $0.mutationID, version: $0.baseVersion + 1, segments: $0.segments)
        }
    }
}

private final class ServerStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            let url = try XCTUnwrap(request.url)
            let (status, object) = try respond(url)
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if let object { client?.urlProtocol(self, didLoad: try JSONSerialization.data(withJSONObject: object)) }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    private func respond(_ url: URL) throws -> (Int, [String: Any]?) {
        let auth = request.value(forHTTPHeaderField: "Authorization")
        switch (request.httpMethod, url.path) {
        case ("GET", "/v1/auth/challenge"):
            XCTAssertNil(auth)
            return (200, ["nonce": "server-challenge"])
        case ("POST", "/v1/auth/apple"):
            XCTAssertNil(auth)
            let fields = try body()
            XCTAssertEqual(fields["expectedAccountID"] as? String, "account-one")
            XCTAssertEqual(fields["nonce"] as? String, "server-challenge")
            XCTAssertEqual(fields["authorizationCode"] as? String, "test-code")
            XCTAssertEqual(fields["identityToken"] as? String, "fixture")
            return (200, ["accountID": "account-one", "token": "session-fixture"])
        case ("POST", "/v1/sync"):
            if auth == "Bearer missing-records" { return (200, ["records": []]) }
            XCTAssertEqual(auth, "Bearer session-fixture")
            let changes = try XCTUnwrap(body()["changes"] as? [[String: Any]])
            let segment = try XCTUnwrap((changes.first?["segments"] as? [[String: Any]])?.first)
            XCTAssertEqual(segment["start"] as? Int64, 1_735_689_600_123)
            XCTAssertEqual(segment["end"] as? Int64, 1_735_690_080_123)
            XCTAssertEqual(segment["side"] as? String, "left")
            XCTAssertTrue(changes.last?["segments"] is NSNull)
            let records = try changes.map { change in
                var record = change
                record["version"] = try XCTUnwrap(record.removeValue(forKey: "baseVersion") as? Int) + 1
                return record
            }
            return (200, ["records": records])
        case ("DELETE", "/v1/account"):
            XCTAssertEqual(auth, "Bearer session-fixture")
            return (403, nil)
        case ("DELETE", "/v1/session"):
            XCTAssertEqual(auth, "Bearer session-fixture")
            return (204, nil)
        default:
            XCTFail("Unexpected route")
            return (404, nil)
        }
    }

    private func body() throws -> [String: Any] {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var bytes = [UInt8](repeating: 0, count: 1_024)
            while stream.hasBytesAvailable {
                let count = stream.read(&bytes, maxLength: 1_024)
                if count <= 0 { break }
                data.append(contentsOf: bytes.prefix(count))
            }
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
