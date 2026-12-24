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

    func testLabRequiresExplicitOptInDedicatedFileAndResolvedIdentifier() {
        let lab = TrackerStore(fileURL: directory.appendingPathComponent("fictional-lab.json"))
        let personal = TrackerStore(fileURL: directory.appendingPathComponent("tracker.json"))
        let samples = TrackerStore(fileURL: directory.appendingPathComponent(SampleClock.fileName), samples: true)
        let renamed = TrackerStore(fileURL: directory.appendingPathComponent(SampleClock.fileName))
        let config = CloudConfiguration.developmentLab
        XCTAssertTrue(config.permits(lab))
        XCTAssertFalse(config.permits(personal))
        XCTAssertFalse(config.permits(samples))
        XCTAssertFalse(CloudConfiguration.offline.permits(lab))
        XCTAssertTrue(CloudConfiguration.productionPersonal.permits(personal))
        XCTAssertFalse(CloudConfiguration.productionPersonal.permits(lab))
        XCTAssertFalse(CloudConfiguration.productionPersonal.permits(renamed))
        XCTAssertFalse(CloudConfiguration.productionPersonal.permits(samples))
        XCTAssertEqual(CloudConfiguration.productionPersonal.transport, .production)
    }

    func testProductionModeRequiresMatchingCompiledProfileAndResolvedBundle() {
        let settings: [String: Any] = [
            "MilkTapCloudContainer": "iCloud.com.spectatore.MilkTap",
            "MilkTapAppGroup": "group.com.spectatore.MilkTap",
            "CKSharingSupported": true,
            "UIBackgroundModes": ["remote-notification"],
            "MilkTapCloudMode": "productionPersonal"
        ]
        XCTAssertEqual(CloudConfiguration.resolve(compiled: .productionPersonal, info: settings), .productionPersonal)
        for disabled in [CloudConfiguration.offline, .developmentLab] {
            XCTAssertEqual(CloudConfiguration.resolve(compiled: disabled, info: settings), .offline)
        }
        for key in settings.keys {
            var copy = settings
            copy.removeValue(forKey: key)
            XCTAssertEqual(CloudConfiguration.resolve(compiled: .productionPersonal, info: copy), .offline)
        }
        for invalid in ["", "iCloud.", "iCloud.another.app", "$(MILK_TAP_CLOUD_CONTAINER)", "iCloud.$(TEAM)"] {
            var copy = settings
            copy["MilkTapCloudContainer"] = invalid
            XCTAssertEqual(CloudConfiguration.resolve(compiled: .productionPersonal, info: copy), .offline)
        }
        var retired = settings
        retired["MilkTapCloudMode"] = "productionSamples"
        XCTAssertEqual(CloudConfiguration.resolve(compiled: .productionPersonal, info: retired), .offline)
        var lab = settings
        lab["MilkTapCloudMode"] = "developmentLab"
        XCTAssertEqual(CloudConfiguration.resolve(compiled: .developmentLab, info: lab), .developmentLab)
        XCTAssertEqual(CloudConfiguration.resolve(compiled: .productionPersonal, info: lab), .offline)
    }

    @MainActor
    func testSubscriptionFailureRetainsChangesAndRetriesRegistration() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let binding = SyncBinding(accountID: "a", zoneName: SampleClock.zoneName, ownerName: "a", shared: false)
        let store = TrackerStore(fileURL: directory.appendingPathComponent(SampleClock.fileName), samples: true)
        let state = try store.update {
            try $0.connect(binding, includeLocal: true)
            try $0.apply(.start(.right))
        }
        let cloud = CloudCoordinator(store: store)
        await cloud.subscribeIfNeeded(binding) { throw CloudFailure.unavailable }
        XCTAssertNotNil(cloud.backgroundIssue)
        XCTAssertNil(cloud.confirmedSync)
        XCTAssertEqual(try store.read(), state)
        var count = 0
        await cloud.subscribeIfNeeded(binding) { count += 1 }
        await cloud.subscribeIfNeeded(binding) { count += 1 }
        XCTAssertEqual(count, 1)
        XCTAssertNil(cloud.backgroundIssue)
    }

    func testProductionRequiresPersonalConsentRightAccountAndMatchingZoneForEachExchange() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = CloudConfiguration.productionPersonal
        let personal = TrackerStore(fileURL: directory.appendingPathComponent("tracker.json"))
        let owner = SyncBinding(accountID: "a", zoneName: config.zoneName, ownerName: "a", shared: false)
        let other = SyncBinding(accountID: "b", zoneName: config.zoneName, ownerName: "a", shared: true)
        let baseline = try personal.update { try $0.apply(.start(.left)) }
        XCTAssertThrowsError(try config.requireConsent(personal, binding: owner))
        XCTAssertEqual(try personal.read(), baseline)
        let enabled = try personal.update { try $0.connect(owner, includeLocal: true) }
        XCTAssertEqual(enabled.active, baseline.active)
        XCTAssertNoThrow(try config.requireConsent(personal, binding: owner))
        XCTAssertNoThrow(try config.check(enabled.pendingChanges))
        XCTAssertThrowsError(try config.requireConsent(personal, binding: other))
        let timer = try XCTUnwrap(enabled.active)
        let completed = try personal.update {
            try $0.apply(.stop(timer.revision), now: timer.start.addingTimeInterval(1500))
        }
        XCTAssertNoThrow(try config.check(completed.pendingChanges))
        let deleted = try personal.update { try $0.apply(.delete(timer.id)) }
        XCTAssertNoThrow(try config.check(deleted.pendingChanges))
        try personal.update { $0.syncEnabled = false }
        XCTAssertThrowsError(try config.requireConsent(personal, binding: owner))
        try personal.update { $0.disconnect() }
        XCTAssertThrowsError(try config.requireConsent(personal, binding: owner))

        for zone in [SampleClock.zoneName, CloudConfiguration.labZone, "unknown"] {
            let invalid = SyncBinding(accountID: "a", zoneName: zone, ownerName: "a", shared: false)
            XCTAssertThrowsError(try config.authorize(personal, binding: invalid))
        }
        var samples = TrackerState(samples: true)
        try samples.connect(SyncBinding(accountID: "a", zoneName: SampleClock.zoneName,
                                        ownerName: "a", shared: false), includeLocal: false)
        try samples.apply(.start(.right))
        XCTAssertThrowsError(try config.check(samples.pendingChanges))
        let sample = try XCTUnwrap(samples.active)
        try samples.apply(.stop(sample.revision))
        XCTAssertThrowsError(try config.check(samples.pendingChanges))
        try samples.apply(.delete(sample.id))
        XCTAssertThrowsError(try config.check(samples.pendingChanges))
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
        let invalid = CloudCoordinator.message(CloudFailure.invalidRecord)
        XCTAssertTrue(invalid.contains("Sync failed"))
        XCTAssertTrue(invalid.contains("couldn’t be verified"))
        XCTAssertTrue(invalid.contains("Sync now"))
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
