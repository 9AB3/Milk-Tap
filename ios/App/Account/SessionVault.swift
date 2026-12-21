import Foundation
import Security

/// A bearer token is only ever kept on this device. In particular, it is
/// never written to the shared app group container or synchronised to iCloud.
struct CloudSession: Codable, Equatable, Sendable {
    let server: URL
    let accountID: String
    let appleUser: String
    let token: String
}

protocol SessionVault {
    func read() throws -> CloudSession?
    func save(_ session: CloudSession) throws
    func remove() throws
}

struct KeychainVault: SessionVault {
    private let lookup: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "MilkTap") + ".session",
        kSecAttrAccount as String: "current"
    ]

    func read() throws -> CloudSession? {
        var item: CFTypeRef?
        var query = lookup
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw VaultError() }
        return try JSONDecoder().decode(CloudSession.self, from: data)
    }

    func save(_ session: CloudSession) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(session),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemUpdate(lookup as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let item = lookup.merging(attributes) { _, new in new }
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw VaultError() }
        } else if status != errSecSuccess {
            throw VaultError()
        }
    }

    func remove() throws {
        let status = SecItemDelete(lookup as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw VaultError() }
    }

    struct VaultError: LocalizedError {
        var errorDescription: String? { "Unlock your iPhone and try again to access the saved sign-in." }
    }
}
