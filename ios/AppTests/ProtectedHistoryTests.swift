import XCTest
@testable import MilkTap

final class ProtectedHistoryTests: XCTestCase {
    private let passphrase = "a fictional test phrase"
    private let start = Date(timeIntervalSinceReferenceDate: 740_000_000.12345)

    private var feed: Feed {
        Feed(segments: [
            Segment(side: .left, start: start, end: start.addingTimeInterval(480)),
            Segment(side: .right, start: start.addingTimeInterval(480), end: start.addingTimeInterval(900))
        ])
    }

    func testProtectedFilePreservesEveryBoundaryAndRejectsWrongPassphrase() throws {
        let saved = feed
        let data = try ProtectedHistory.seal([saved], passphrase: passphrase)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try data.write(to: file, options: .completeFileProtection)
        let encrypted = try ProtectedHistory.read(file)
        XCTAssertEqual(try ProtectedHistory.open(encrypted, passphrase: passphrase), [saved])
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(saved.id.uuidString))
        XCTAssertThrowsError(try ProtectedHistory.open(encrypted, passphrase: "wrong passphrase"))
        XCTAssertThrowsError(try ProtectedHistory.seal([saved], passphrase: "short"))
    }

    func testCorruptionAndCrossEnvironmentTransfersFailClosed() throws {
        let data = try ProtectedHistory.seal([feed], passphrase: passphrase)
        var envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(envelope.keys), ["version", "salt", "sealed", "lab"])
        envelope["lab"] = !SharedTracker.isCloudLab
        XCTAssertThrowsError(try ProtectedHistory.open(JSONSerialization.data(withJSONObject: envelope),
                                                       passphrase: passphrase))
        envelope["lab"] = SharedTracker.isCloudLab
        let encoded = try XCTUnwrap(envelope["sealed"] as? String)
        var bytes = try XCTUnwrap(Data(base64Encoded: encoded))
        bytes[bytes.count - 1] ^= 1
        envelope["sealed"] = bytes.base64EncodedString()
        XCTAssertThrowsError(try ProtectedHistory.open(JSONSerialization.data(withJSONObject: envelope),
                                                       passphrase: passphrase))
    }
}
