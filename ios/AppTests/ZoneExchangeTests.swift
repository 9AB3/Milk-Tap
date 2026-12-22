#if DEBUG && targetEnvironment(simulator)
import CloudKit
import XCTest
@testable import MilkTap

/// Both phones exercise the real merge, token and batch code against one
/// in-memory zone. Nothing here constructs a container or accesses an account.
final class ZoneExchangeTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let zone = SimulatedZone()
    private let start = Date(timeIntervalSince1970: 1_735_697_400)

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func phone(_ name: String, shared: Bool) throws -> ZoneExchange {
        let binding = SyncBinding(accountID: name, zoneName: zone.zone.zoneName,
                                  ownerName: zone.zone.ownerName, shared: shared)
        let store = TrackerStore(fileURL: directory.appendingPathComponent(name + ".json"))
        try store.update { try $0.connect(binding, includeLocal: false) }
        return ZoneExchange(store: store, binding: binding, transport: zone)
    }

    func testPersonalCloudOwnerStartsPartnerFinishesAndBothEditOneHistory() async throws {
        let config = CloudConfiguration.productionPersonal
        let server = SimulatedZone(name: config.zoneName)
        func device(_ name: String, participant: Bool, local: Feed? = nil) throws -> ZoneExchange {
            let binding = SyncBinding(accountID: name, zoneName: config.zoneName,
                                      ownerName: "owner", shared: participant)
            let store = TrackerStore(fileURL: directory.appendingPathComponent(name)
                .appendingPathComponent("tracker.json"))
            try store.update {
                if let local { try $0.apply(.save(local)) }
                try $0.connect(binding, includeLocal: true)
                $0.choosePrivacy(true)
            }
            try config.requireConsent(store, binding: binding)
            return ZoneExchange(store: store, binding: binding, transport: server)
        }

        // Fixed fictional boundaries enter the exact personal tracker path.
        let morning = Date(timeIntervalSince1970: 1_735_718_400) // 08:00 UTC
        let prior = Feed(segments: [Segment(side: .right, start: morning.addingTimeInterval(-7200),
                                            end: morning.addingTimeInterval(-6600))])
        let a = try device("owner", participant: false)
        let b = try device("guest", participant: true, local: prior)
        try a.store.update { try $0.apply(.start(.left), now: morning) }
        try await a.exchange {}
        try await b.exchange {}
        let active = try XCTUnwrap(b.store.read().active)
        XCTAssertEqual(active.start, morning)
        XCTAssertEqual(active.side, .left)
        try b.store.update { try $0.apply(.stop(active.revision), now: morning.addingTimeInterval(1500)) }
        try await b.exchange {}
        try await a.exchange {}
        for phone in [a, b] {
            let state = try phone.store.read()
            XCTAssertEqual(state.feeds.count, 2)
            XCTAssertFalse(state.awaitingHistoryMerge)
            XCTAssertEqual(state.feeds.last, prior)
            let saved = try XCTUnwrap(state.feeds.first)
            XCTAssertEqual(saved.id, active.id)
            XCTAssertEqual(saved.duration, 1500)
            XCTAssertEqual(saved.elapsed(sinceStartAt: morning.addingTimeInterval(7200)), 7200)
            XCTAssertTrue(state.pendingChanges.isEmpty)
        }
        let edit = Feed(id: active.id, segments: [
            .init(side: .left, start: morning, end: morning.addingTimeInterval(600)),
            .init(side: .right, start: morning.addingTimeInterval(600), end: morning.addingTimeInterval(1500))
        ])
        try a.store.update { try $0.apply(.save(edit)) }
        try await a.exchange {}
        try await b.exchange {}
        XCTAssertEqual(try b.store.read().feeds.first, edit)
        try b.store.update { try $0.apply(.delete(active.id)) }
        try await b.exchange {}
        try await a.exchange {}
        XCTAssertEqual(try a.store.read().feeds, [prior])
        try b.store.update { $0.disconnect() }
        XCTAssertThrowsError(try config.requireConsent(b.store, binding: b.binding))
        XCTAssertEqual(try b.store.read().feeds, [prior])
        do {
            try await b.exchange {}
            XCTFail("Revoked phone must not restart its exchange")
        } catch CloudFailure.interrupted {}
    }

    @MainActor
    func testAcceptedPartnerCanRecordAndEditAfterBothStoresReopen() async throws {
        let config = CloudConfiguration.productionPersonal
        let server = SimulatedZone(name: config.zoneName)
        func open(_ account: String) -> TrackerStore {
            TrackerStore(fileURL: directory.appendingPathComponent(account).appendingPathComponent("tracker.json"))
        }
        // Reconstruct the exchange solely from disk, without calling connect
        // or copying any token, timer or session from a previous instance.
        func reopened(_ account: String) throws -> ZoneExchange {
            let store = open(account)
            let binding = try XCTUnwrap(store.read().binding)
            XCTAssertEqual(binding.accountID, account)
            XCTAssertEqual(binding.shared, account == "guest")
            XCTAssertEqual(binding.ownerName, server.zone.ownerName)
            try config.requireConsent(store, binding: binding)
            return ZoneExchange(store: store, binding: binding, transport: server)
        }

        let existing = Feed(segments: [.init(side: .left, start: start.addingTimeInterval(-7200),
                                              end: start.addingTimeInterval(-6300))])
        let owner = SyncBinding(accountID: "owner", zoneName: config.zoneName,
                                ownerName: server.zone.ownerName, shared: false)
        try open("owner").update {
            try $0.apply(.save(existing))
            try $0.connect(owner, includeLocal: true)
        }
        try await reopened("owner").exchange {}
        let invitation = InvitationPolicy(
            containerID: CloudConfiguration.containerID,
            shareID: CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: server.zone),
            publicPermission: .none, role: .privateUser, permission: .readWrite,
            status: .pending, owner: server.zone.ownerName
        )
        var accepted = false
        let invitedOwner = try await invitation.acceptIfNeeded(
            expectedContainer: CloudConfiguration.containerID, expectedZone: config.zoneName
        ) {
            XCTAssertNil(try open("guest").read().binding)
            accepted = true
        }
        let selected = try await InvitationZoneLookup.resolve(owner: invitedOwner, zoneName: config.zoneName) {
            XCTAssertTrue(accepted)
            return [server.zone]
        }
        try open("guest").update {
            try $0.connect(SyncBinding(accountID: "guest", zoneName: selected.zoneName,
                                       ownerName: selected.ownerName, shared: true), includeLocal: false)
        }
        try await reopened("guest").exchange {}
        XCTAssertEqual(try open("guest").read().feeds, [existing])

        // The participant writes, the owner switches and the participant
        // finishes, each from a freshly opened tracker with its persisted token.
        let started = try open("guest").update { try $0.apply(.start(.right), now: start) }
        let first = try XCTUnwrap(started.active)
        try await reopened("guest").exchange {}
        try await reopened("owner").exchange {}
        XCTAssertEqual(try open("owner").read().active, first)
        try open("owner").update { try $0.apply(.switchSide(first.revision), now: start.addingTimeInterval(600)) }
        try await reopened("owner").exchange {}
        try await reopened("guest").exchange {}
        let switched = try XCTUnwrap(open("guest").read().active)
        XCTAssertEqual(switched.start, start)
        XCTAssertEqual(switched.side, .left)
        try open("guest").update { try $0.apply(.stop(switched.revision), now: start.addingTimeInterval(1500)) }
        try await reopened("guest").exchange {}
        try await reopened("owner").exchange {}
        let completed = try XCTUnwrap(open("owner").read().feeds.first)
        XCTAssertEqual(completed.id, first.id)
        XCTAssertEqual(completed.duration, 1500)

        let edited = Feed(id: first.id, segments: [
            .init(side: .right, start: start, end: start.addingTimeInterval(720)),
            .init(side: .left, start: start.addingTimeInterval(720), end: start.addingTimeInterval(1500))
        ])
        try open("guest").update { try $0.apply(.save(edited)) }
        try await reopened("guest").exchange {}
        try await reopened("owner").exchange {}
        for account in ["owner", "guest"] {
            let phone = try reopened(account)
            let state = try phone.store.read()
            XCTAssertEqual(state.feeds, [edited, existing])
            XCTAssertNotNil(state.changeToken)
            XCTAssertTrue(state.pendingChanges.isEmpty)
            XCTAssertNil(state.active)
        }
    }

    func testGeneratedExerciseThroughRealExchangeWithSimulatedZone() async throws {
        let server = SimulatedZone(name: SampleClock.zoneName)
        func exercise(_ name: String, shared: Bool) throws -> ZoneExchange {
            let binding = SyncBinding(accountID: name, zoneName: server.zone.zoneName,
                                      ownerName: server.zone.ownerName, shared: shared)
            let store = TrackerStore(fileURL: directory.appendingPathComponent(name)
                .appendingPathComponent(SampleClock.fileName), samples: true)
            XCTAssertThrowsError(try CloudConfiguration.productionPersonal.authorize(store, binding: binding))
            try store.update { try $0.connect(binding, includeLocal: false) }
            return ZoneExchange(store: store, binding: binding, transport: server)
        }
        let a = try exercise("owner", shared: false)
        let b = try exercise("partner", shared: true)
        try a.store.update { try $0.apply(.start(.left)) }
        try await a.exchange {}
        try await b.exchange {}
        let original = try XCTUnwrap(b.store.read().active)
        try b.store.update { try $0.apply(.switchSide(original.revision)) }
        try await b.exchange {}
        try await a.exchange {}
        let timer = try XCTUnwrap(a.store.read().active)
        XCTAssertEqual(timer.start, original.start)
        try a.store.update { try $0.apply(.stop(timer.revision)) }
        try await a.exchange {}
        try await b.exchange {}
        let feed = try XCTUnwrap(b.store.read().feeds.first)
        XCTAssertEqual(feed.duration, 1500)
        XCTAssertEqual(feed.duration(on: .left), 600)
        XCTAssertEqual(feed.duration(on: .right), 900)
        XCTAssertEqual(try b.store.read().feeds, try a.store.read().feeds)
        try b.store.update { try $0.apply(.delete(feed.id)) }
        try await b.exchange {}
        try await a.exchange {}
        XCTAssertTrue(try a.store.read().feeds.isEmpty)
        try a.store.update { try $0.restoreSample(feed.id) }
        try await a.exchange {}
        try await b.exchange {}
        XCTAssertEqual(try b.store.read().feeds, [feed])
    }

    func testPartnerSwitchAndOwnerStopConvergeWithIncrementalTokens() async throws {
        let a = try phone("owner", shared: false)
        let b = try phone("partner", shared: true)
        try a.store.update { try $0.apply(.start(.left), now: start) }
        try await a.exchange {}
        try await b.exchange {}
        let left = try XCTUnwrap(b.store.read().active)
        XCTAssertEqual(left.start, start)
        XCTAssertEqual(try b.store.read().changeToken, SimulatedZone.token(1))

        try b.store.update { try $0.apply(.switchSide(left.revision), now: start.addingTimeInterval(600)) }
        try await b.exchange {}
        try await a.exchange {}
        let right = try XCTUnwrap(a.store.read().active)
        XCTAssertEqual(right.id, left.id)
        XCTAssertEqual(right.start, start)
        XCTAssertEqual(right.side, .right)
        try a.store.update { try $0.apply(.stop(right.revision), now: start.addingTimeInterval(1200)) }
        try await a.exchange {}
        try await b.exchange {}
        try await a.exchange {}
        let recovered = try phone("replacement", shared: true)
        try await recovered.exchange {} // Three successive change pages from token zero.
        let expected = try a.store.read().feeds
        XCTAssertEqual(expected.count, 1)
        XCTAssertEqual(expected.first?.duration(on: .left), 600)
        XCTAssertEqual(expected.first?.duration(on: .right), 600)
        for phone in [a, b, recovered] {
            let state = try phone.store.read()
            XCTAssertNil(state.active)
            XCTAssertEqual(state.feeds, expected)
            XCTAssertTrue(state.pendingChanges.isEmpty)
            XCTAssertEqual(state.changeToken, SimulatedZone.token(3))
            XCTAssertNotNil(state.lastSync)
        }
    }

    func testQuotaAndLostResponseKeepOutboxUntilReplayWithoutDuplicateWrite() async throws {
        let phone = try phone("owner", shared: false)
        let feed = Feed(segments: [.init(side: .left, start: start, end: start.addingTimeInterval(300))])
        try phone.store.update { try $0.apply(.save(feed)) }
        let queued = try phone.store.read().pendingChanges
        for code in [CKError.Code.quotaExceeded, .networkFailure] {
            await zone.failNextSave(code)
            do {
                try await phone.exchange {}
                XCTFail("Expected transport failure")
            } catch {
                XCTAssertEqual((error as NSError).domain, CKErrorDomain)
                XCTAssertEqual((error as NSError).code, code.rawValue)
            }
            XCTAssertEqual(try phone.store.read().pendingChanges, queued)
            XCTAssertNil(try phone.store.read().lastSync)
        }
        try await phone.exchange {}
        XCTAssertTrue(try phone.store.read().pendingChanges.isEmpty)
        XCTAssertEqual(try phone.store.read().feeds, [feed])
        let writes = await zone.transactions
        XCTAssertEqual(writes, 1)
    }

    func testBatchCollisionRetriesAndStalePageStillFindsCompetingTimer() async throws {
        let a = try phone("owner", shared: false)
        let b = try phone("partner", shared: true)
        // B actually started first, but A reached the server first.
        try a.store.update { try $0.apply(.start(.right), now: start.addingTimeInterval(5)) }
        try b.store.update { try $0.apply(.start(.left), now: start) }
        await zone.collideOnce()
        try await a.exchange {}
        let attempts = await zone.saveAttempts
        XCTAssertEqual(attempts, 2)
        let winner = try XCTUnwrap(b.store.read().active)
        let parked = try XCTUnwrap(a.store.read().active)
        // B's pull sees an outdated empty page. Its batch must follow the
        // fresh head pointer and save both versions in the same transaction.
        await zone.stalePageOnce()
        try await b.exchange {}
        let writes = await zone.lastBatch
        XCTAssertEqual(Set(writes.map(\.id)), [winner.id, parked.id])
        XCTAssertEqual(writes.first { $0.id == winner.id }?.value, .active(winner))
        XCTAssertEqual(writes.first { $0.id == parked.id }?.value, .parked(parked))
        let head = await zone.activePointer
        XCTAssertEqual(head, winner.id.uuidString)
        try await a.exchange {}
        try await b.exchange {}
        for phone in [a, b] {
            let state = try phone.store.read()
            XCTAssertEqual(state.active, winner)
            XCTAssertTrue(state.conflicts.contains { $0.other.id == parked.id })
            XCTAssertTrue(state.pendingChanges.isEmpty)
        }
    }

    func testAccountChangeDuringPullCannotAdvanceTokenOrExposeIncomingFeed() async throws {
        let a = try phone("owner", shared: false)
        let b = try phone("partner", shared: true)
        try a.store.update { try $0.apply(.start(.right), now: start) }
        try await a.exchange {}
        let before = try b.store.read()
        await zone.changeAccountOnNextPage()
        do {
            try await b.exchange {}
            XCTFail("An account change must interrupt the pull")
        } catch CloudFailure.wrongAccount {}
        XCTAssertEqual(try b.store.read(), before)
    }
}

private actor SimulatedZone: ZoneTransport {
    nonisolated let zone: CKRecordZone.ID

    init(name: String = "FictionalZone") {
        zone = CKRecordZone.ID(zoneName: name, ownerName: "owner")
    }
    private var records: [CKRecord.ID: CKRecord] = [:]
    private var pages: [[SyncRecord]] = []
    private var failure: CKError.Code?
    private var collision = false
    private var stale = false
    private var changeAccount = false
    private var wrongAccount = false

    private(set) var saveAttempts = 0
    var transactions: Int { pages.count }
    var lastBatch: [SyncRecord] { pages.last ?? [] }
    var activePointer: String? {
        records.values.first { $0.recordType == CloudKitZone.headType }?["activeID"] as? String
    }

    static func token(_ index: Int) -> Data { Data(String(index).utf8) }

    func failNextSave(_ code: CKError.Code) { failure = code }
    func collideOnce() { collision = true }
    func stalePageOnce() { stale = true }
    func changeAccountOnNextPage() { changeAccount = true }

    func verifyAccount() async throws {
        if wrongAccount { throw CloudFailure.wrongAccount }
    }

    func readRecords(_ ids: [CKRecord.ID]) async throws -> [CKRecord.ID: CKRecord] {
        var fetched: [CKRecord.ID: CKRecord] = [:]
        for id in ids { fetched[id] = records[id]?.copy() as? CKRecord }
        return fetched
    }

    func saveAtomically(_ batch: [CKRecord]) async throws {
        saveAttempts += 1
        if collision {
            collision = false
            throw CloudFailure.conflict
        }
        let error = failure
        failure = nil
        if error == .quotaExceeded {
            throw NSError(domain: CKErrorDomain, code: CKError.Code.quotaExceeded.rawValue)
        }
        let rows = try batch.filter { $0.recordType == CloudKitZone.recordType }.map(CloudKitZone.decode)
        var next = records
        for record in batch {
            guard record.recordID.zoneID == zone, let copy = record.copy() as? CKRecord else {
                throw CloudFailure.invalidRecord
            }
            next[record.recordID] = copy
        }
        records = next
        pages.append(rows)
        // Simulate the reply disappearing after the server accepted the writes.
        if let error { throw NSError(domain: CKErrorDomain, code: error.rawValue) }
    }

    func changes(since token: Data?) async throws -> ZonePage {
        let index = token.flatMap { Int(String(decoding: $0, as: UTF8.self)) } ?? 0
        if changeAccount { wrongAccount = true }
        if stale || index >= pages.count {
            stale = false
            return ZonePage(rows: [], token: Self.token(index), more: false)
        }
        return ZonePage(rows: pages[index], token: Self.token(index + 1), more: index + 1 < pages.count)
    }
}
#endif
