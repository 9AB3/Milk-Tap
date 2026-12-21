import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct AppleLogin: Encodable, Sendable {
    let identityToken: String
    let authorizationCode: String
    let nonce: String
    var expectedAccountID: String? = nil
}

struct LoginResponse: Decodable, Sendable {
    let accountID: String
    let token: String
}

protocol CloudService: Sendable {
    var server: URL { get }
    func challenge() async throws -> String
    func login(_ credentials: AppleLogin) async throws -> LoginResponse
    func sync(_ changes: [FeedChange], token: String) async throws -> [RemoteFeed]
    func signOut(token: String) async throws
    func deleteAccount(token: String) async throws
}

enum ServiceError: Error {
    case unauthorized
    case accountMismatch
    case reauthenticate
    case unavailable
    case invalidResponse
    case rejected
}

/// Never follow redirects with a bearer token, Apple authorization code or feed data.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

struct CloudAPI: CloudService {
    let server: URL
    private let session: URLSession

    private static let transport: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 90
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }()

    init?(baseURL: String? = Bundle.main.object(forInfoDictionaryKey: "MilkTapAPIBaseURL") as? String,
          session: URLSession? = nil) {
        guard let baseURL, let url = URL(string: baseURL),
              url.scheme?.lowercased() == "https", url.host?.isEmpty == false,
              url.query == nil, url.fragment == nil, url.user == nil, url.password == nil
        else { return nil }
        self.server = url
        self.session = session ?? Self.transport
    }

    func challenge() async throws -> String {
        struct Challenge: Decodable { let nonce: String }
        let data = try await request("GET", "v1/auth/challenge")
        let nonce = try JSONDecoder().decode(Challenge.self, from: data).nonce
        guard !nonce.isEmpty else { throw ServiceError.invalidResponse }
        return nonce
    }

    func login(_ credentials: AppleLogin) async throws -> LoginResponse {
        let body = try JSONEncoder().encode(credentials)
        let data = try await request("POST", "v1/auth/apple", body: body)
        let login = try JSONDecoder().decode(LoginResponse.self, from: data)
        guard !login.accountID.isEmpty, !login.token.isEmpty else { throw ServiceError.invalidResponse }
        return login
    }

    func sync(_ changes: [FeedChange], token: String) async throws -> [RemoteFeed] {
        struct Upload: Encodable { let changes: [FeedChange] }
        struct Download: Decodable { let records: [RemoteFeed] }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            let milliseconds = (date.timeIntervalSince1970 * 1_000).rounded()
            guard let value = Int64(exactly: milliseconds) else { throw ServiceError.invalidResponse }
            try container.encode(value)
        }
        let body = try encoder.encode(Upload(changes: changes))
        let data = try await request("POST", "v1/sync", body: body, token: token)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let records = try decoder.decode(Download.self, from: data).records
        // Do not retry an unacknowledged batch in a tight loop if a server
        // sends an incomplete or stale snapshot.
        var versions: [UUID: Int] = [:]
        for row in records {
            guard versions.updateValue(row.version, forKey: row.id) == nil else {
                throw ServiceError.invalidResponse
            }
        }
        guard changes.allSatisfy({ (versions[$0.id] ?? 0) > $0.baseVersion })
        else { throw ServiceError.invalidResponse }
        return records
    }

    func signOut(token: String) async throws {
        _ = try await request("DELETE", "v1/session", token: token)
    }

    func deleteAccount(token: String) async throws {
        _ = try await request("DELETE", "v1/account", token: token)
    }

    @discardableResult
    private func request(
        _ method: String, _ path: String, body: Data? = nil, token: String? = nil
    ) async throws -> Data {
        var request = URLRequest(url: server.appendingPathComponent(path))
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw ServiceError.invalidResponse }
        switch response.statusCode {
        case 200..<300: return data
        case 401: throw ServiceError.unauthorized
        case 403: throw ServiceError.reauthenticate
        case 409: throw ServiceError.accountMismatch
        case 408, 429, 500...599: throw ServiceError.unavailable
        default: throw ServiceError.rejected
        }
    }
}
