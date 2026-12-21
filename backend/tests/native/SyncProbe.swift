import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Exercise production Codable, CloudAPI and HistoryTransfer with two independent
// stores. Only the network is replaced. Pytest routes JSON to the FastAPI app.
private final class TestBridge: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.path == "/v1/sync", request.httpMethod == "POST",
              let body = request.httpBody else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        FileHandle.standardOutput.write(body + Data([10]))
        guard let line = readLine(),
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotParseResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(line.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main
struct SyncProbe {
    static func main() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [TestBridge.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let api = CloudAPI(baseURL: "https://example.invalid", session: session)!
        func phone(_ name: String) throws -> HistoryTransfer {
            let store = TrackerStore(fileURL: URL(fileURLWithPath: name))
            try store.update { $0.accountID = "test" }
            return HistoryTransfer(store: store, api: api)
        }
        let first = try phone("first.json")
        let second = try phone("second.json")
        let start = Date(timeIntervalSince1970: 1_735_697_400)
        try first.store.update { state in
            try state.apply(.start(.left), now: start)
            try state.apply(.switchSide(state.active!.revision), now: start.addingTimeInterval(480))
            try state.apply(.stop(state.active!.revision), now: start.addingTimeInterval(900))
        }
        _ = try await first.exchange(accountID: "test", token: "fixture")
        _ = try await second.exchange(accountID: "test", token: "fixture")
        let feeds = try second.store.read().feeds
        precondition(feeds.count == 1 && feeds[0].duration(on: .left) == 480)
        precondition(feeds[0].lastSide == .right && feeds[0].duration(on: .right) == 420)
        try second.store.update { try $0.apply(.delete(feeds[0].id)) }
        _ = try await second.exchange(accountID: "test", token: "fixture")
        _ = try await first.exchange(accountID: "test", token: "fixture")
        let restored = try first.store.read()
        precondition(restored.feeds.isEmpty && restored.pendingChanges.isEmpty)
    }
}
