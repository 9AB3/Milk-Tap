import CommonCrypto
import CryptoKit
import Foundation

/// The only representation handed to Files is an authenticated, encrypted envelope.
/// Format 1 fixes the KDF parameters so an imported file cannot dictate their cost.
enum ProtectedHistory {
    enum Failure: LocalizedError {
        case passphrase, cannotProtect, cannotUnlock, cannotRead, wrongEnvironment

        var errorDescription: String? {
            switch self {
            case .passphrase: return "Choose a passphrase with at least 12 characters."
            case .cannotProtect: return "Milk Tap couldn’t protect this export. No file was saved."
            case .cannotUnlock: return "Check your passphrase and make sure the file is complete."
            case .cannotRead: return "Choose a valid Milk Tap export in Files."
            case .wrongEnvironment: return "Keep fictional test exports and personal history separate. Import the file in the same type of build used to export it."
            }
        }
    }

    private struct Envelope: Codable {
        let version: Int
        let lab: Bool
        let salt: Data
        let sealed: Data
    }

    private static var context: Data {
        Data("MilkTap.FeedingHistory.v1.\(SharedTracker.isCloudLab ? "lab" : "personal")".utf8)
    }
    private static let limit = 12 * 1_024 * 1_024

    static func seal(_ feeds: [Feed], passphrase: String) throws -> Data {
        guard passphrase.count >= 12 else { throw Failure.passphrase }
        let cleartext = try FeedArchive.encode(feeds)
        let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
        let key = try derive(passphrase, salt: salt)
        let box = try AES.GCM.seal(cleartext, using: key, authenticating: context)
        guard let sealed = box.combined else { throw Failure.cannotProtect }
        return try JSONEncoder().encode(Envelope(version: 1, lab: SharedTracker.isCloudLab, salt: salt, sealed: sealed))
    }

    static func open(_ data: Data, passphrase: String) throws -> [Feed] {
        guard data.count <= limit else { throw FeedArchive.Failure.tooLarge }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              envelope.salt.count == 16 else { throw Failure.cannotRead }
        guard envelope.version == 1 else { throw FeedArchive.Failure.unsupported }
        guard envelope.lab == SharedTracker.isCloudLab else { throw Failure.wrongEnvironment }
        let key = try derive(passphrase, salt: envelope.salt)
        guard let box = try? AES.GCM.SealedBox(combined: envelope.sealed),
              let bytes = try? AES.GCM.open(box, using: key, authenticating: context)
        else { throw Failure.cannotUnlock }
        return try FeedArchive.decode(bytes)
    }

    static func read(_ file: URL) throws -> Data {
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        var result: Result<Data, Error> = .failure(Failure.cannotRead)
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: file, options: .withoutChanges,
                                       error: &coordinationError) { url in
            result = Result {
                let properties = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard properties.isRegularFile == true else { throw Failure.cannotRead }
                guard (properties.fileSize ?? 0) <= limit else { throw FeedArchive.Failure.tooLarge }
                let stream = try FileHandle(forReadingFrom: url)
                defer { try? stream.close() }
                var data = Data()
                while let chunk = try stream.read(upToCount: 64 * 1_024), !chunk.isEmpty {
                    data.append(chunk)
                    guard data.count <= limit else { throw FeedArchive.Failure.tooLarge }
                }
                return data
            }
        }
        if coordinationError != nil { throw Failure.cannotRead }
        return try result.get()
    }

    private static func derive(_ passphrase: String, salt: Data) throws -> SymmetricKey {
        let password = passphrase.precomposedStringWithCanonicalMapping
        var key = [UInt8](repeating: 0, count: 32)
        let status = password.withCString { buffer in
            salt.withUnsafeBytes { bytes in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2), buffer, password.utf8.count,
                    bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &key, 32
                )
            }
        }
        guard status == kCCSuccess else { throw Failure.cannotProtect }
        return SymmetricKey(data: key)
    }
}
