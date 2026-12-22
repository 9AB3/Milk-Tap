#if DEBUG
import CloudKit
import XCTest
import UIKit
@testable import MilkTap

/// Exercise the coordinator's guardrails without a CKContainer, Apple Account
/// or network. CKRecord below is just an in-memory value.
final class CloudBoundaryTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    @MainActor
    func testPushTimeoutAndLateRefreshCompleteOnlyOnce() async {
        var results: [UIBackgroundFetchResult] = []
        let delivery = BackgroundDelivery({ results.append($0) }, timeout: .milliseconds(1))
        for _ in 0..<100 where results.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        delivery.finish(.newData)
        XCTAssertEqual(results, [.failed])
        let immediate = BackgroundDelivery { results.append($0) }
        immediate.finish(.newData)
        immediate.finish(.failed)
        XCTAssertEqual(results, [.failed, .newData])
    }

    @MainActor
    func testLabRequiresExplicitOptInDedicatedFileAndResolvedIdentifier() async {
        let file = directory.appendingPathComponent("fictional-lab.json")
        let identifier = "iCloud.example.FictionalTests"
        XCTAssertTrue(CloudCoordinator.permitsLab(file: file, identifier: identifier, lab: true))
        XCTAssertFalse(CloudCoordinator.permitsLab(file: file, identifier: identifier, lab: false))
        for name in ["tracker.json", "personal.json", "backup-fictional-lab.json"] {
            XCTAssertFalse(CloudCoordinator.permitsLab(
                file: directory.appendingPathComponent(name), identifier: identifier, lab: true
            ))
        }
        for invalid in ["", "iCloud.", "example.container", "$(MILK_TAP_CLOUD_CONTAINER)", "iCloud.$(TEAM)"] {
            XCTAssertFalse(CloudCoordinator.permitsLab(file: file, identifier: invalid, lab: true))
        }
    }

    #if targetEnvironment(simulator)
    @MainActor
    func testOrdinaryBuildCannotEnableLabThroughFilenameAlone() async throws {
        try XCTSkipIf(SharedTracker.isCloudLab, "The lab variant has its own signed checks.")
        let file = directory.appendingPathComponent("fictional-lab.json")
        let coordinator = CloudCoordinator(store: TrackerStore(fileURL: file))
        XCTAssertFalse(coordinator.configured)
        XCTAssertNil(coordinator.issue)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    @MainActor
    func testStandaloneStoreIsNeverConfiguredEvenWhenSyncRequested() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TrackerStore(fileURL: directory.appendingPathComponent("tracker.json"))
        let original = try store.update { try $0.apply(.start(.left)) }
        let coordinator = CloudCoordinator(store: store)
        XCTAssertFalse(coordinator.configured)
        guard !coordinator.configured else { return }
        coordinator.enable(snapshot: original)
        coordinator.request()
        await coordinator.refresh()
        XCTAssertFalse(coordinator.busy)
        XCTAssertFalse(coordinator.configured)
        XCTAssertEqual(try store.read(), original)
        XCTAssertNil(try store.read().binding)
        XCTAssertFalse(try store.read().syncEnabled)
    }
    #endif

    @MainActor
    func testActionableCloudErrorsAvoidExposingUnderlyingServerMessages() async {
        let groups: [([CKError.Code], String)] = [
            ([.quotaExceeded], "iCloud storage is full"),
            ([.networkFailure, .networkUnavailable, .serviceUnavailable, .zoneBusy, .requestRateLimited],
             "Waiting for connection"),
            ([.notAuthenticated], "Sign in to the original Apple Account"),
            ([.permissionFailure, .unknownItem, .zoneNotFound, .userDeletedZone], "Sharing unavailable")
        ]
        for (codes, expected) in groups {
            for code in codes {
                let diagnostic = "Fictional service diagnostic"
                let error = NSError(domain: CKErrorDomain, code: code.rawValue,
                                    userInfo: [NSLocalizedDescriptionKey: diagnostic])
                let message = CloudCoordinator.message(error)
                XCTAssertTrue(message.contains(expected), "Unexpected message for \(code)")
                XCTAssertFalse(message.contains(diagnostic))
            }
        }
        for error in [CloudFailure.signedOut, .wrongAccount] {
            XCTAssertTrue(CloudCoordinator.message(error).contains("original Apple Account"))
        }
        XCTAssertTrue(CloudCoordinator.message(CloudFailure.removed).contains("Sharing has ended"))
        XCTAssertTrue(CloudCoordinator.message(CloudFailure.privateZoneMissing).contains("Local feeds are safe"))
        XCTAssertTrue(CloudCoordinator.message(CloudFailure.invalidInvitation).contains("private invitation"))
        XCTAssertTrue(CloudCoordinator.message(CloudFailure.invalidRecord).contains("validated"))
        XCTAssertEqual(CloudCoordinator.message(TrackerError.historyChanged),
                       TrackerError.historyChanged.localizedDescription)
    }

    func testInMemoryCloudRecordRoundTripsActiveFeedCompletionAndDeletion() throws {
        let start = Date(timeIntervalSince1970: 1_735_697_400)
        let timer = ActiveFeed(side: .right, start: start)
        let active = SyncRecord(id: timer.id, mutationID: timer.revision, value: .active(timer), modifiedAt: start)
        let end = start.addingTimeInterval(600)
        let feed = try timer.completed(at: end)
        let completed = SyncRecord(id: feed.id, value: .completed(feed), modifiedAt: end, previous: active)
        let deletion = SyncRecord(id: feed.id, value: .deleted, modifiedAt: end.addingTimeInterval(5),
                                  previous: completed)
        for event in [active, completed, deletion] {
            let data = try JSONEncoder().encode(event)
            let record = makeRecord(name: event.id, payload: data)
            XCTAssertEqual(try CloudKitZone.decode(record), event)
        }
    }

    func testRejectsWrongSessionIdentifierRecordTypeAndInvalidPayload() throws {
        let event = SyncRecord(id: UUID(), value: .deleted, modifiedAt: Date(timeIntervalSince1970: 1_735_697_400))
        let data = try JSONEncoder().encode(event)
        // Padding keeps the JSON decodable, isolating the transport size limit.
        let oversized = data + Data(repeating: 0x20, count: 900_001)
        let records = [
            makeRecord(name: UUID(), payload: data),
            makeRecord(name: event.id, payload: data, type: CloudKitZone.headType),
            makeRecord(name: event.id, payload: nil),
            makeRecord(name: event.id, payload: Data("invalid".utf8)),
            makeRecord(name: event.id, payload: oversized)
        ]
        for record in records {
            XCTAssertThrowsError(try CloudKitZone.decode(record)) { error in
                guard case CloudFailure.invalidRecord = error else {
                    return XCTFail("Expected invalidRecord")
                }
            }
        }
    }

    private func makeRecord(name: UUID, payload: Data?, type: String = CloudKitZone.recordType) -> CKRecord {
        let zone = CKRecordZone.ID(zoneName: CloudKitZone.family, ownerName: "fictional-owner")
        let recordID = CKRecord.ID(recordName: name.uuidString, zoneID: zone)
        let record = CKRecord(recordType: type, recordID: recordID)
        if let payload { record["payload"] = payload as NSData }
        return record
    }
}
#endif
