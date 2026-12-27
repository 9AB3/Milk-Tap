import Foundation
import XCTest
@testable import MilkCore

/// Exercise the same durable outbox and merge paths used by the app, without
/// Apple credentials or any network access. All records and accounts are fictional.
final class HistoryTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_735_696_800)
    private let owner = SyncBinding(accountID: "A", zoneName: "family", ownerName: "self", shared: false)
    private let partner = SyncBinding(accountID: "B", zoneName: "family", ownerName: "A", shared: true)

    private func linked(_ target: SyncBinding) throws -> TrackerState {
        var state = TrackerState()
        try state.connect(target, includeLocal: false)
        return state
    }

    private func fixture(at offset: Double = 0) -> Feed {
        Feed(segments: [Segment(side: .right, start: start.addingTimeInterval(offset),
                                end: start.addingTimeInterval(offset + 600))])
    }

    private func timer(_ state: TrackerState) throws -> ActiveFeed { try XCTUnwrap(state.active) }

    private func send(_ source: inout TrackerState, to destination: inout TrackerState) throws {
        let batch = source.pendingChanges
        let payload = try JSONEncoder().encode(batch)
        let received = try JSONDecoder().decode([SyncRecord].self, from: payload)
        try destination.merge(received, for: XCTUnwrap(destination.binding))
        let revision = source.contentRevision
        try source.acknowledge(batch, for: XCTUnwrap(source.binding))
        XCTAssertEqual(source.contentRevision, revision)
    }

    func testTwoPhonesStartSwitchAndStopOneSessionWithIndependentReminders() throws {
        var a = try linked(owner)
        var b = try linked(partner)
        try a.apply(.settings(.init(remindersEnabled: true)))
        try a.apply(.start(.left), now: start)
        let initial = try timer(a)
        try send(&a, to: &b)
        XCTAssertEqual(b.active, initial)
        XCTAssertNil(b.nextReminder(now: start))
        try b.apply(.switchSide(initial.revision), now: start.addingTimeInterval(600))
        try send(&b, to: &a)
        let switched = try timer(a)
        XCTAssertEqual(switched.start, start)
        XCTAssertEqual(switched.side, .right)
        XCTAssertThrowsError(try a.apply(.stop(initial.revision)))
        try a.apply(.stop(switched.revision), now: start.addingTimeInterval(1200))
        try send(&a, to: &b)
        XCTAssertEqual(a.feeds, b.feeds)
        XCTAssertEqual(a.feeds.count, 1)
        XCTAssertNil(a.active)
        XCTAssertNil(b.active)
        let saved = try XCTUnwrap(b.feeds.first)
        XCTAssertEqual(saved.id, initial.id)
        XCTAssertEqual(saved.lastSide, .right)
        XCTAssertEqual(saved.duration(on: .left), 600)
        XCTAssertEqual(saved.duration(on: .right), 600)
        XCTAssertEqual(a.nextReminder(now: saved.end), start.addingTimeInterval(10_800))
        XCTAssertNil(b.nextReminder(now: saved.end))
        try b.apply(.start(.right), now: start.addingTimeInterval(7200))
        try send(&b, to: &a)
        XCTAssertNil(a.nextReminder(now: start.addingTimeInterval(7200)))
    }

    func testPartnerCompletesEntireFeedOfflineThenReplaysAndRecoversNewPhone() throws {
        var a = try linked(owner)
        var b = try linked(partner)
        try b.apply(.start(.left), now: start)
        let began = b.pendingChanges
        try b.apply(.switchSide(timer(b).revision), now: start.addingTimeInterval(600))
        let switched = b.pendingChanges
        try b.apply(.stop(timer(b).revision), now: start.addingTimeInterval(1500))
        let stopped = b.pendingChanges
        XCTAssertEqual(stopped.count, 1)
        try send(&b, to: &a)
        let revision = a.contentRevision
        for outOfOrder in [stopped, switched, began, []] {
            try a.merge(outOfOrder, for: owner)
            XCTAssertEqual(a.contentRevision, revision)
            XCTAssertNil(a.active)
            XCTAssertTrue(a.pendingChanges.isEmpty)
            XCTAssertTrue(a.conflicts.isEmpty)
        }
        var replacement = try linked(owner)
        try replacement.merge(stopped, for: owner)
        XCTAssertEqual(a.feeds, replacement.feeds)
        let saved = try XCTUnwrap(replacement.feeds.first)
        XCTAssertEqual(saved.duration(on: .left), 600)
        XCTAssertEqual(saved.duration(on: .right), 900)
        XCTAssertEqual(saved.elapsed(sinceStartAt: start.addingTimeInterval(7200)), 7200)
    }

    func testConcurrentStartsChooseSameTimerRetainOtherAndNeverReopen() throws {
        var a = try linked(owner)
        var b = try linked(partner)
        try a.apply(.start(.left), now: start)
        try b.apply(.start(.right), now: start)
        let first = a.pendingChanges
        let second = b.pendingChanges
        let ids = Set([try timer(a).id, try timer(b).id])
        try b.merge(first, for: partner)
        try a.merge(second, for: owner)
        XCTAssertEqual(a.active, b.active)
        let review = try XCTUnwrap(a.conflicts.first)
        XCTAssertEqual(review.kind, .parked)
        XCTAssertEqual(Set([try timer(a).id, review.other.id]), ids)
        try send(&a, to: &b)
        try send(&b, to: &a)
        XCTAssertEqual(a.conflicts, b.conflicts)
        try a.apply(.stop(timer(a).revision), now: start.addingTimeInterval(360))
        try send(&a, to: &b)
        try b.merge(first + second, for: partner)
        XCTAssertNil(b.active)
        XCTAssertEqual(b.feeds.count, 1)
        XCTAssertEqual(b.conflicts.count, 1)
        try b.resolve(XCTUnwrap(b.conflicts.first), using: .recover, now: start.addingTimeInterval(480))
        XCTAssertEqual(Set(b.feeds.map(\.id)), ids)
        XCTAssertNil(b.active)
    }

    func testSimultaneousSwitchesAndStopsDoNotDuplicateOrAdvanceTheWrongSide() throws {
        var a = try linked(owner)
        var b = try linked(partner)
        try a.apply(.start(.left), now: start)
        try send(&a, to: &b)
        let revision = try timer(a).revision
        try a.apply(.switchSide(revision), now: start.addingTimeInterval(600))
        try b.apply(.switchSide(revision), now: start.addingTimeInterval(601))
        let remote = b.pendingChanges
        try b.merge(a.pendingChanges, for: partner)
        try a.merge(remote, for: owner)
        XCTAssertEqual(a.active, b.active)
        XCTAssertEqual(a.active?.segments.count, 1)
        XCTAssertEqual(a.active?.side, .right)
        XCTAssertTrue(a.conflicts.isEmpty)
        try a.apply(.stop(timer(a).revision), now: start.addingTimeInterval(900))
        try b.apply(.stop(timer(b).revision), now: start.addingTimeInterval(905))
        let otherStop = b.pendingChanges
        try b.merge(a.pendingChanges, for: partner)
        try a.merge(otherStop, for: owner)
        XCTAssertNil(a.active)
        XCTAssertNil(b.active)
        XCTAssertEqual(a.feeds, b.feeds)
        XCTAssertEqual(a.feeds.count, 1)
        XCTAssertEqual(a.conflicts.first?.kind, .alternative)
    }

    func testStopBeatsRacingSwitchAndDiscardPreventsResurrection() throws {
        var a = try linked(owner)
        var b = try linked(partner)
        try a.apply(.start(.left), now: start)
        try send(&a, to: &b)
        try a.apply(.switchSide(timer(a).revision), now: start.addingTimeInterval(480))
        try b.apply(.stop(timer(b).revision), now: start.addingTimeInterval(475))
        let switched = a.pendingChanges
        try a.merge(b.pendingChanges, for: owner)
        try b.merge(switched, for: partner)
        XCTAssertNil(a.active)
        XCTAssertNil(b.active)
        XCTAssertEqual(a.feeds, b.feeds)
        try a.apply(.start(.right), now: start.addingTimeInterval(1000))
        let stale = a.pendingChanges
        try a.apply(.discard(timer(a).revision), now: start.addingTimeInterval(1004))
        try send(&a, to: &b)
        try b.merge(stale, for: partner)
        XCTAssertNil(b.active)
        XCTAssertEqual(b.feeds.count, 1)
    }

    func testDeleteDefeatsDelayedEditsAndOnlyExplicitRestoreCanAdvanceGeneration() throws {
        var a = try linked(owner)
        var b = try linked(partner)
        let feed = fixture()
        try a.apply(.save(feed))
        try send(&a, to: &b)
        try a.apply(.delete(feed.id))
        let deletion = a.pendingChanges
        var edit = feed
        for _ in 0..<5 {
            edit.segments[0].end.addTimeInterval(10)
            try b.apply(.save(edit))
        }
        let delayed = b.pendingChanges
        try b.merge(deletion, for: partner)
        try a.merge(delayed, for: owner)
        XCTAssertTrue(a.feeds.isEmpty)
        XCTAssertTrue(b.feeds.isEmpty)
        XCTAssertEqual(b.conflicts.first?.other.feed, edit)
        try a.apply(.save(feed))
        try send(&a, to: &b)
        try b.merge(deletion + delayed, for: partner)
        XCTAssertEqual(b.feeds, [feed])
        try b.resolve(XCTUnwrap(b.conflicts.first), using: .recover)
        XCTAssertEqual(b.feeds.count, 2)
        XCTAssertEqual(b.feeds.first?.end, edit.end)
    }

    func testOverlappingOfflineFeedsStayVisibleUntilExplicitResolution() throws {
        var a = try linked(owner)
        var b = try linked(partner)
        let first = fixture()
        let second = fixture(at: 10)
        try a.apply(.save(first))
        try b.apply(.save(second))
        try send(&a, to: &b)
        try send(&b, to: &a)
        XCTAssertEqual(a.feeds, [second, first])
        XCTAssertEqual(a.feeds, b.feeds)
        let review = try XCTUnwrap(a.conflicts.first)
        XCTAssertEqual(review.kind, .overlap)
        try a.resolve(review, using: .dismiss)
        XCTAssertTrue(a.conflicts.isEmpty)
        XCTAssertEqual(a.feeds.count, 2)
        XCTAssertThrowsError(try a.resolve(review, using: .removeOther))
        try b.resolve(review, using: .removeOther)
        try send(&b, to: &a)
        XCTAssertEqual(a.feeds, [first])
    }

    func testOutboxSurvivesRelaunchPauseAccountChangeAndLateAcknowledgement() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TrackerStore(fileURL: directory.appendingPathComponent("tracker.json"))
        let first = try store.update {
            try $0.connect(owner, includeLocal: true)
            try $0.apply(.start(.right), now: start)
            $0.changeToken = Data([0, 1, 2])
        }
        let another = TrackerStore(fileURL: store.fileURL)
        let switched = try another.update {
            try $0.apply(.switchSide(timer($0).revision), now: start.addingTimeInterval(30))
            try $0.acknowledge(first.pendingChanges, for: owner)
            $0.syncEnabled = false
        }
        XCTAssertEqual(try store.read(), switched)
        XCTAssertEqual(switched.pendingChanges.count, 1)
        XCTAssertNotEqual(switched.pendingChanges, first.pendingChanges)
        XCTAssertThrowsError(try store.update { try $0.merge([], for: owner) })
        XCTAssertThrowsError(try store.update { try $0.connect(partner, includeLocal: true) })
        let resumed = try store.update { try $0.connect(owner, includeLocal: true) }
        XCTAssertEqual(first.changeToken, resumed.changeToken)
        XCTAssertEqual(resumed.active, switched.active)
        XCTAssertThrowsError(try store.update { try $0.acknowledge(switched.pendingChanges, for: partner) })
        try store.update { try $0.acknowledge(switched.pendingChanges, for: owner) }
        XCTAssertTrue(try another.read().pendingChanges.isEmpty)
        let restored = try another.update { $0.requeueAll() }
        XCTAssertNil(restored.changeToken)
        XCTAssertEqual(restored.pendingChanges, switched.pendingChanges)
    }

    func testSharedConsentRevocationIsolationAndExactZoneRecovery() throws {
        var a = try linked(owner)
        var b = TrackerState()
        let personal = fixture(at: -7200)
        let shared = fixture()
        try b.apply(.save(personal))
        try b.connect(partner, includeLocal: false)
        XCTAssertTrue(b.feeds.isEmpty)
        XCTAssertTrue(b.pendingChanges.isEmpty)
        XCTAssertTrue(b.needsPrivacyChoice)
        XCTAssertFalse(b.allowsWidgetDetails)
        XCTAssertFalse(b.allowsActiveDetails)
        b.choosePrivacy(true)
        XCTAssertTrue(b.allowsWidgetDetails)
        try a.apply(.save(shared))
        try send(&a, to: &b)
        XCTAssertEqual(b.feeds, [shared])
        let extra = fixture(at: 3600)
        try b.apply(.save(extra))
        b.disconnect()
        XCTAssertNil(b.binding)
        XCTAssertEqual(b.feeds, [personal])
        XCTAssertTrue(b.pendingChanges.isEmpty)
        XCTAssertEqual(b.quarantinedChangeCount, 1)
        XCTAssertThrowsError(try b.connect(owner, includeLocal: true))
        XCTAssertThrowsError(try b.merge(a.pendingChanges, for: partner))
        let otherZone = SyncBinding(accountID: "B", zoneName: "family", ownerName: "C", shared: true)
        try b.connect(otherZone, includeLocal: false)
        XCTAssertTrue(b.feeds.isEmpty)
        XCTAssertTrue(b.pendingChanges.isEmpty)
        b.disconnect()
        try b.connect(partner, includeLocal: true)
        XCTAssertTrue(b.needsPrivacyChoice)
        XCTAssertEqual(b.feeds, [extra, personal])
        XCTAssertEqual(b.pendingChanges.count, 2)
        XCTAssertEqual(a.feeds, [shared])
    }

    func testLosingEditSurvivesRevocationOnlyAsReviewForExactZone() throws {
        for deletion in [true, false] {
            var a = try linked(owner)
            var b = try linked(partner)
            let original = fixture()
            try a.apply(.save(original))
            try send(&a, to: &b)
            var local = original
            local.segments[0].end.addTimeInterval(30)
            try b.apply(.save(local))
            if deletion {
                try a.apply(.delete(original.id))
            } else {
                var winner = original
                for _ in 0..<2 {
                    winner.segments[0].end.addTimeInterval(45)
                    try a.apply(.save(winner))
                }
            }
            let remote = a.pendingChanges
            try b.merge(remote, for: partner)
            let alternative = try XCTUnwrap(b.conflicts.first?.other)
            XCTAssertEqual(alternative.feed, local)
            XCTAssertTrue(b.pendingChanges.isEmpty)
            b.disconnect()
            XCTAssertTrue(b.conflicts.isEmpty)
            XCTAssertTrue(b.feeds.isEmpty)
            XCTAssertEqual(b.quarantinedChangeCount, 1)
            b = try JSONDecoder().decode(TrackerState.self, from: JSONEncoder().encode(b))
            try b.validate()
            let stranger = SyncBinding(accountID: "B", zoneName: "family", ownerName: "elsewhere", shared: true)
            try b.connect(stranger, includeLocal: false)
            XCTAssertTrue(b.conflicts.isEmpty)
            XCTAssertTrue(b.pendingChanges.isEmpty)
            b.disconnect()
            try b.connect(partner, includeLocal: false)
            XCTAssertEqual(b.quarantinedChangeCount, 0)
            XCTAssertEqual(b.conflicts.first?.other, alternative)
            XCTAssertTrue(b.feeds.isEmpty)
            XCTAssertTrue(b.pendingChanges.isEmpty)
            try b.merge(remote, for: partner)
            XCTAssertEqual(b.conflicts.first?.other, alternative)
            XCTAssertEqual(b.feeds, a.feeds)
            XCTAssertTrue(b.pendingChanges.isEmpty)
            try b.resolve(XCTUnwrap(b.conflicts.first), using: .recover)
            let recovered = try XCTUnwrap(b.pendingChanges.first)
            XCTAssertNotEqual(recovered.id, original.id)
            XCTAssertEqual(recovered.feed?.segments, local.segments)
        }
    }

    func testPreviousStopAndNewStartMayArriveOnDifferentPagesInEitherOrder() throws {
        var a = try linked(owner)
        var b = try linked(partner)
        try a.apply(.start(.left), now: start)
        try send(&a, to: &b)
        try a.apply(.stop(timer(a).revision), now: start.addingTimeInterval(600))
        try a.apply(.start(.right), now: start.addingTimeInterval(3600))
        let expected = try timer(a)
        let stop = try XCTUnwrap(a.pendingChanges.first { $0.feed != nil })
        let next = try XCTUnwrap(a.pendingChanges.first { $0.timer != nil })
        for pages in [[[next], [stop]], [[stop], [next]], [[next, stop]]] {
            var device = b
            for page in pages {
                try device.merge(page, for: partner)
                device = try JSONDecoder().decode(TrackerState.self, from: JSONEncoder().encode(device))
                try device.validate()
            }
            XCTAssertEqual(device.active, expected)
            XCTAssertEqual(device.feeds, a.feeds)
            XCTAssertTrue(device.conflicts.isEmpty)
            // Delayed snapshots must not revive the completed session or
            // incorrectly park the new one after the clock has moved on.
            try device.merge([stop, next], for: partner)
            XCTAssertEqual(device.active, expected)
            try device.apply(.switchSide(expected.revision), now: expected.start.addingTimeInterval(60))
            XCTAssertEqual(device.active?.side, .left)
        }

        // A real switch beats incidental revisions made while the timer waited
        // for the previous session's end, both before and after that page.
        try a.apply(.switchSide(expected.revision), now: expected.start.addingTimeInterval(60))
        let changed = try XCTUnwrap(a.pendingChanges.first { $0.timer != nil })
        for pages in [[next, changed, stop], [next, stop, changed]] {
            var device = b
            for row in pages { try device.merge([row], for: partner) }
            XCTAssertEqual(device.active, a.active)
            XCTAssertEqual(device.feeds, a.feeds)
            XCTAssertTrue(device.conflicts.isEmpty)
        }
    }

    func testSameSessionStopWinsEvenWhenConcurrentSwitchHasHigherRevision() throws {
        var a = try linked(owner)
        var b = try linked(partner)
        try a.apply(.start(.right), now: start)
        try send(&a, to: &b)
        try a.apply(.stop(timer(a).revision), now: start.addingTimeInterval(600))
        for offset in [300.0, 600.0, 900.0] {
            try b.apply(.switchSide(timer(b).revision), now: start.addingTimeInterval(offset))
        }
        let switched = b.pendingChanges
        let stopped = a.pendingChanges
        try a.merge(switched, for: owner)
        try b.merge(stopped, for: partner)
        try b.merge(switched, for: partner)
        XCTAssertNil(a.active)
        XCTAssertNil(b.active)
        XCTAssertEqual(a.feeds, b.feeds)
        XCTAssertEqual(a.feeds.first?.duration, 600)
        XCTAssertEqual(a.feeds.first?.segments.count, 1)
    }

    func testRevokedTimerDoesNotLeakOrRestartOnRejoin() throws {
        var b = try linked(partner)
        b.choosePrivacy(true)
        try b.apply(.start(.left), now: start)
        let active = try timer(b)
        let pending = b.pendingChanges
        b.disconnect()
        XCTAssertNil(b.active)
        XCTAssertTrue(b.feeds.isEmpty)
        XCTAssertTrue(b.conflicts.isEmpty)
        XCTAssertEqual(b.quarantinedChangeCount, 1)
        b = try JSONDecoder().decode(TrackerState.self, from: JSONEncoder().encode(b))
        try b.connect(partner, includeLocal: false)
        XCTAssertNil(b.active)
        XCTAssertFalse(b.allowsActiveDetails)
        XCTAssertEqual(b.conflicts.first?.other.timer, active)
        XCTAssertTrue(b.pendingChanges.isEmpty)
        // Only a current, authorised response from the zone can resume it.
        try b.merge(pending, for: partner)
        XCTAssertEqual(b.active, active)
        XCTAssertTrue(b.conflicts.isEmpty)
    }

    func testLocalPendingTimingDoesNotIncludePreferencesOrAccountInPayload() throws {
        var state = try linked(partner)
        state.choosePrivacy(false)
        try state.apply(.settings(.init(remindersEnabled: true, anchor: .end, liveActivities: false)))
        try state.apply(.start(.left), now: start)
        let payload = String(decoding: try JSONEncoder().encode(state.pendingChanges), as: UTF8.self)
        for field in ["accountID", "binding", "intervalMinutes", "anchor", "remindersEnabled",
                      "showLastOnWidget", "liveActivities", "ownerName", "changeToken"] {
            XCTAssertFalse(payload.contains(field))
        }
    }

    func testEmptyCloudAndMalformedPageNeverEraseOrPartiallyChangeLocalData() throws {
        var a = TrackerState()
        let existing = fixture()
        try a.apply(.save(existing))
        XCTAssertThrowsError(try a.connect(owner, includeLocal: false))
        try a.connect(owner, includeLocal: true)
        try a.merge([], for: owner)
        XCTAssertEqual(a.feeds, [existing])
        var b = try linked(partner)
        try b.apply(.save(fixture(at: 1800)))
        let invalid = SyncRecord(id: UUID(), value: .completed(fixture()), modifiedAt: start)
        let before = a
        XCTAssertThrowsError(try a.merge(b.pendingChanges + [invalid], for: owner))
        XCTAssertEqual(a, before)
        a.disconnect()
        XCTAssertEqual(a.feeds, [existing])
        XCTAssertThrowsError(try a.connect(partner, includeLocal: true))
    }
}
