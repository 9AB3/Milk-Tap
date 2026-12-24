import Foundation
import XCTest
@testable import MilkCore

final class SampleTests: XCTestCase {
    private let owner = SyncBinding(accountID: "fictional-owner", zoneName: SampleClock.zoneName,
                                    ownerName: "self", shared: false)
    private let guest = SyncBinding(accountID: "fictional-guest", zoneName: SampleClock.zoneName,
                                    ownerName: "fictional-owner", shared: true)
    private let lab = SyncBinding(accountID: "fictional-owner", zoneName: "MilkTapFamilyV1",
                                  ownerName: "self", shared: false)
    private let suppliedDate = Date(timeIntervalSince1970: 1_600_000_111.123456)

    private func linked(_ zone: SyncBinding) throws -> TrackerState {
        var state = TrackerState(samples: true)
        try state.connect(zone, includeLocal: false)
        return state
    }

    private func timer(_ state: TrackerState) throws -> ActiveFeed { try XCTUnwrap(state.active) }

    private func send(_ source: inout TrackerState, to destination: inout TrackerState) throws {
        let outgoing = source.pendingChanges
        for row in outgoing { try row.validateSample() }
        let data = try JSONEncoder().encode(outgoing)
        let incoming = try JSONDecoder().decode([SyncRecord].self, from: data)
        try destination.merge(incoming, for: XCTUnwrap(destination.binding))
        try source.acknowledge(outgoing, for: XCTUnwrap(source.binding))
        try destination.validate()
        try source.validate()
    }

    private func complete(_ state: inout TrackerState, switches: Int = 1) throws -> Feed {
        try state.apply(.start(.left), now: suppliedDate)
        for _ in 0..<switches {
            try state.apply(.switchSide(timer(state).revision), now: suppliedDate)
        }
        try state.apply(.stop(timer(state).revision), now: suppliedDate)
        return try XCTUnwrap(state.feeds.first)
    }

    func testTwoPhonesShareOneClockAndOriginalStartWithSeparatePrivacyAndReminderSettings() throws {
        var a = try linked(owner)
        var b = try linked(guest)
        for phone in [a, b] {
            XCTAssertTrue(phone.isSample)
            XCTAssertFalse(phone.allowsActiveDetails)
            XCTAssertFalse(phone.allowsWidgetDetails)
            XCTAssertFalse(phone.settings.liveActivities)
        }
        a.choosePrivacy(true)
        var options = a.settings
        options.remindersEnabled = true
        options.liveActivities = true
        try a.apply(.settings(options))
        try a.apply(.start(.left), now: suppliedDate)
        let first = try timer(a)
        XCTAssertNotEqual(first.start, suppliedDate)
        XCTAssertEqual(SampleClock.format(first.start), "02:00")
        try send(&a, to: &b)
        XCTAssertEqual(b.active, first)
        XCTAssertNil(a.sampleReminder)
        XCTAssertFalse(b.allowsActiveDetails)
        XCTAssertFalse(b.settings.liveActivities)
        XCTAssertEqual(a.sampleTimerStart, b.sampleTimerStart)
        XCTAssertEqual(a.sampleTimerStart, a.sampleSideTimerStart)
        try b.apply(.switchSide(first.revision), now: .distantPast)
        try send(&b, to: &a)
        XCTAssertThrowsError(try a.apply(.stop(first.revision)))
        let next = try timer(a)
        XCTAssertEqual(next.start, first.start)
        XCTAssertEqual(next.side, .right)
        XCTAssertEqual(SampleClock.format(next.sideStart), "02:10")
        let displayStart = try XCTUnwrap(b.sampleTimerStart)
        XCTAssertEqual(a.sampleTimerStart, displayStart)
        XCTAssertEqual(try XCTUnwrap(a.sampleSideTimerStart).timeIntervalSince(displayStart), 600)
        XCTAssertGreaterThanOrEqual(a.sampleNow.timeIntervalSince(first.start), 600)
        try a.apply(.stop(next.revision), now: .distantFuture)
        try send(&a, to: &b)

        XCTAssertEqual(a.feeds, b.feeds)
        for phone in [a, b] {
            XCTAssertNil(phone.active)
            XCTAssertNil(phone.sampleTimerStart)
            XCTAssertEqual(phone.feeds.count, 1)
            let feed = try XCTUnwrap(phone.feeds.first)
            XCTAssertEqual(SampleClock.format(feed.end), "02:25")
            XCTAssertEqual(SampleClock.format(phone.sampleNow), "04:00")
            XCTAssertEqual(feed.elapsed(sinceStartAt: phone.sampleNow), 7200)
            XCTAssertEqual(feed.duration(on: .left), 600)
            XCTAssertEqual(feed.duration(on: .right), 900)
            XCTAssertEqual(feed.lastSide, .right)
            XCTAssertNil(phone.nextReminder(now: phone.sampleNow))
        }
        XCTAssertEqual(a.sampleReminder.map(SampleClock.format), "05:00")
        XCTAssertNil(b.sampleReminder)
        options.anchor = .end
        try a.apply(.settings(options))
        XCTAssertEqual(a.sampleReminder.map(SampleClock.format), "05:25")
        XCTAssertEqual(a.feeds.first?.elapsed(sinceStartAt: a.sampleNow), 7200)
        try b.apply(.start(.right))
        try send(&b, to: &a)
        XCTAssertNil(a.sampleReminder)
    }

    func testRapidRunsAndLongExercisesNeverOverlapOrReuseDeletedDays() throws {
        var state = try linked(owner)
        var preceding: Feed?
        for switches in [0, 1, 2, 255, 3, 0] {
            let feed = try complete(&state, switches: switches)
            XCTAssertEqual(feed.duration, Double(switches * 600 + 900))
            XCTAssertEqual(SampleClock.format(feed.start), "02:00")
            if let preceding { XCTAssertGreaterThan(feed.start, preceding.end) }
            preceding = feed
        }
        let removed = try XCTUnwrap(preceding)
        try state.apply(.delete(removed.id))
        let repeatRun = try complete(&state)
        XCTAssertGreaterThan(repeatRun.start, removed.end)
        XCTAssertTrue(state.conflicts.isEmpty)
        try state.validate()
    }

    func testGeneratedEditsDeletionAndRestoreSurviveRetriesAndNeverIncludeCallerDates() throws {
        var a = try linked(owner)
        var b = try linked(guest)
        let initial = try complete(&b)
        try send(&b, to: &a)
        try a.editSample(initial.id)
        try send(&a, to: &b)
        let edited = try XCTUnwrap(b.feeds.first)
        XCTAssertEqual(edited.segments.map(\.side), [.right, .left])
        XCTAssertEqual(edited.start, initial.start)
        XCTAssertEqual(edited.end, initial.end)
        try b.apply(.delete(edited.id), now: suppliedDate)
        let deleted = b.pendingChanges
        let tombstone = try XCTUnwrap(deleted.first)
        XCTAssertEqual(tombstone.value, .deleted)
        XCTAssertNotEqual(tombstone.modifiedAt, suppliedDate)
        try send(&b, to: &a)
        XCTAssertEqual(a.deletedSampleIDs, [edited.id])
        try a.restoreSample(edited.id)
        let restored = a.pendingChanges
        try send(&a, to: &b)
        try b.merge(deleted + restored, for: guest)
        XCTAssertEqual(b.feeds, [edited])
        XCTAssertTrue(b.deletedSampleIDs.isEmpty)
        XCTAssertThrowsError(try b.restoreSample(edited.id))

        try a.apply(.start(.right))
        let running = try timer(a)
        let stale = a.pendingChanges
        try a.apply(.discard(running.revision), now: suppliedDate)
        try send(&a, to: &b)
        try b.merge(stale, for: guest)
        XCTAssertNil(b.active)
        XCTAssertThrowsError(try b.restoreSample(running.id))
        XCTAssertEqual(b.feeds, [edited])
    }

    func testBothDirectionsRejectForeignRecordsIncludingDeletesAndArchiveImports() throws {
        var exercise = try linked(owner)
        var personal = TrackerState()
        XCTAssertThrowsError(try personal.connect(owner, includeLocal: true))
        try personal.connect(lab, includeLocal: true)
        var wrongZone = TrackerState(samples: true)
        XCTAssertThrowsError(try wrongZone.connect(lab, includeLocal: true))

        try personal.apply(.start(.left), now: suppliedDate)
        try exercise.apply(.start(.left), now: suppliedDate)
        let foreignActive = personal.pendingChanges
        let sampleActive = exercise.pendingChanges
        try personal.apply(.stop(timer(personal).revision), now: suppliedDate.addingTimeInterval(900))
        try exercise.apply(.stop(timer(exercise).revision))
        let privateFeed = try XCTUnwrap(personal.feeds.first)
        let example = try XCTUnwrap(exercise.feeds.first)
        let snapshot = exercise
        XCTAssertThrowsError(try exercise.apply(.save(privateFeed)))
        XCTAssertThrowsError(try exercise.apply(.save(example)))
        XCTAssertThrowsError(try exercise.newFeeds(in: [privateFeed]))
        XCTAssertThrowsError(try exercise.importFeeds([privateFeed]))
        XCTAssertEqual(exercise, snapshot)
        XCTAssertThrowsError(try personal.editSample(privateFeed.id))
        XCTAssertThrowsError(try personal.apply(.save(example)))
        XCTAssertThrowsError(try personal.importFeeds([example]))
        XCTAssertThrowsError(try FeedArchive.encode([example]))
        let foreignComplete = personal.pendingChanges
        let sampleComplete = exercise.pendingChanges
        try personal.apply(.delete(privateFeed.id))
        try exercise.apply(.delete(example.id))
        let afterDelete = exercise
        let privateCopy = personal
        for row in foreignActive + foreignComplete + personal.pendingChanges {
            XCTAssertThrowsError(try row.validateSample())
            XCTAssertThrowsError(try exercise.merge(sampleActive + [row], for: owner))
            XCTAssertThrowsError(try exercise.acknowledge([row], for: owner))
        }
        for row in sampleActive + sampleComplete + exercise.pendingChanges {
            try row.validateSample()
            XCTAssertThrowsError(try personal.merge([row], for: lab))
            XCTAssertThrowsError(try personal.acknowledge([row], for: lab))
        }
        XCTAssertEqual(exercise, afterDelete)
        XCTAssertEqual(personal, privateCopy)
    }

    func testMalformedOrRelabelledPayloadCannotEnterExercise() throws {
        var source = try linked(owner)
        let example = try complete(&source)
        let valid = try XCTUnwrap(source.pendingChanges.first)
        try valid.validateSample()
        let data = try JSONEncoder().encode(valid)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var recipient = try linked(guest)
        func reject(_ object: [String: Any]) throws {
            let bytes = try JSONSerialization.data(withJSONObject: object)
            let row = try JSONDecoder().decode(SyncRecord.self, from: bytes)
            XCTAssertThrowsError(try row.validateSample())
            XCTAssertThrowsError(try recipient.merge([valid, row], for: guest))
            XCTAssertTrue(recipient.feeds.isEmpty)
        }

        for key in ["id", "mutationID"] {
            var changed = json
            changed[key] = UUID().uuidString
            try reject(changed)
        }
        var changed = json
        changed.removeValue(forKey: "sample")
        try reject(changed)
        changed = json
        changed["modifiedAt"] = suppliedDate.timeIntervalSinceReferenceDate
        try reject(changed)
        changed = json
        changed["ancestors"] = [UUID().uuidString]
        try reject(changed)
        changed = json
        var recipe = try XCTUnwrap(json["sample"] as? [String: Any])
        recipe["switches"] = -1
        changed["sample"] = recipe
        try reject(changed)

        // Even a record with the right IDs and a valid recipe must exactly
        // match all generated boundaries, not just its overall duration.
        var adjusted = example
        adjusted.segments[0].end.addTimeInterval(5)
        adjusted.segments[1].start.addTimeInterval(5)
        try adjusted.validate()
        changed = json
        changed["value"] = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(SyncRecord.Value.completed(adjusted)))
        try reject(changed)
        var unmarked = TrackerState()
        try unmarked.connect(lab, includeLocal: true)
        try unmarked.apply(.save(Feed(segments: example.segments)))
        let other = try XCTUnwrap(unmarked.pendingChanges.first)
        var relabelled = try XCTUnwrap(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(other)) as? [String: Any])
        relabelled["sample"] = json["sample"]
        try reject(relabelled)
    }

    func testSeparateFilesProtectPersonalHistoryEvenWhenDataIsCopiedOrMisrouted() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let personal = TrackerStore(fileURL: directory.appendingPathComponent("tracker.json"))
        let generated = TrackerStore(fileURL: directory.appendingPathComponent(SampleClock.fileName), samples: true)
        let original = try personal.update { try $0.apply(.start(.right), now: suppliedDate) }
        let prior = try Data(contentsOf: personal.fileURL)
        let exercise = try generated.update {
            try $0.connect(owner, includeLocal: true)
            _ = try complete(&$0)
        }
        XCTAssertThrowsError(try TrackerStore(fileURL: personal.fileURL, samples: true).read())
        XCTAssertThrowsError(try TrackerStore(fileURL: generated.fileURL).read())
        XCTAssertThrowsError(try generated.update { $0 = original })
        XCTAssertThrowsError(try personal.update { $0 = exercise })
        XCTAssertEqual(try TrackerStore(fileURL: generated.fileURL, samples: true).read(), exercise)
        XCTAssertEqual(try personal.read(), original)
        XCTAssertEqual(try Data(contentsOf: personal.fileURL), prior)
        XCTAssertFalse(String(decoding: prior, as: UTF8.self).contains("exercise"))
        try prior.write(to: generated.fileURL)
        XCTAssertThrowsError(try generated.read())
        XCTAssertEqual(try Data(contentsOf: generated.fileURL), prior)
    }

    func testOfflineOverlapAndParkedRecoveryRetainOnlyGeneratedValues() throws {
        var a = try linked(owner)
        var b = try linked(guest)
        try a.apply(.start(.left))
        try b.apply(.start(.right))
        let simultaneous = b.pendingChanges
        try b.merge(a.pendingChanges, for: guest)
        try a.merge(simultaneous, for: owner)
        XCTAssertEqual(a.active, b.active)
        XCTAssertEqual(a.conflicts.first?.kind, .parked)
        try send(&a, to: &b)
        try send(&b, to: &a)
        try a.apply(.stop(timer(a).revision))
        try send(&a, to: &b)
        let hold = try XCTUnwrap(b.conflicts.first)
        try hold.other.validateSample()
        try b.resolve(hold, using: .recover, now: suppliedDate)
        XCTAssertEqual(b.feeds.count, 2)
        XCTAssertEqual(Set(b.feeds.map(\.duration)), [900])
        XCTAssertTrue(b.pendingChanges.allSatisfy { $0.modifiedAt != suppliedDate })
        try send(&b, to: &a)
        let overlap = try XCTUnwrap(a.conflicts.first)
        XCTAssertEqual(overlap.kind, .overlap)
        try a.resolve(overlap, using: .removeOther, now: suppliedDate)
        try send(&a, to: &b)
        XCTAssertEqual(a.feeds, b.feeds)
        XCTAssertEqual(b.feeds.count, 1)
    }

    func testUnsentEditReturnsOnlyAfterSameAuthorizedRejoinAndExplicitRecovery() throws {
        var a = try linked(owner)
        var b = try linked(guest)
        let exercise = try complete(&a)
        try send(&a, to: &b)
        try b.editSample(exercise.id)
        try a.apply(.delete(exercise.id))
        try send(&a, to: &b)
        let previous = b.contentRevision
        b.disconnect()
        XCTAssertNotEqual(b.contentRevision, previous)
        XCTAssertNil(b.binding)
        XCTAssertEqual(b.quarantinedChangeCount, 1)
        XCTAssertTrue(b.feeds.isEmpty)
        XCTAssertTrue(b.conflicts.isEmpty)
        XCTAssertThrowsError(try b.connect(owner, includeLocal: false))
        try b.connect(guest, includeLocal: false)
        XCTAssertTrue(b.pendingChanges.isEmpty)
        let saved = try XCTUnwrap(b.conflicts.first)
        try b.resolve(saved, using: .recover, now: suppliedDate)
        XCTAssertNotEqual(b.feeds.first?.id, exercise.id)
        XCTAssertEqual(b.feeds.first?.start, exercise.start)
        XCTAssertEqual(b.feeds.first?.lastSide, .left)
        try send(&b, to: &a)
        XCTAssertEqual(a.feeds, b.feeds)
    }
}
