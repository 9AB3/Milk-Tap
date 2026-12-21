import Foundation
import XCTest
@testable import MilkCore

final class HistoryTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_735_785_000)

    func testRestoreAndRepeatedExchangeKeepOneFeedAndPerDeviceSettings() throws {
        var first = TrackerState()
        var second = TrackerState()
        let feed = sample()
        try first.apply(.save(feed), now: now)
        try second.apply(.settings(Preferences(remindersEnabled: true, intervalMinutes: 60)))
        let submitted = first.pendingChanges
        let remote = try XCTUnwrap(submitted.first).acknowledged
        XCTAssertFalse(try first.merge([remote], submitted: submitted))
        XCTAssertTrue(first.pendingChanges.isEmpty)
        XCTAssertFalse(try second.merge([remote], submitted: []))
        XCTAssertFalse(try second.merge([remote], submitted: []))
        XCTAssertEqual(second.feeds, [feed])
        XCTAssertTrue(second.pendingChanges.isEmpty)
        XCTAssertFalse(first.settings.remindersEnabled)
        XCTAssertEqual(second.nextReminder(now: now), feed.start.addingTimeInterval(3600))
        XCTAssertNil(second.nextReminder(now: now.addingTimeInterval(7200)))

        try first.apply(.delete(feed.id))
        let deletion = try XCTUnwrap(first.pendingChanges.first)
        XCTAssertEqual(deletion.baseVersion, 1)
        XCTAssertNil(deletion.segments)
        try second.merge([deletion.acknowledged], submitted: [])
        try second.merge([remote], submitted: []) // A late snapshot cannot resurrect a deletion.
        XCTAssertTrue(second.feeds.isEmpty)
        XCTAssertNil(second.nextReminder(now: now))
    }

    func testLostResponseFollowedByLocalEditRebasesInsteadOfDuplicating() throws {
        var state = TrackerState()
        let feed = sample()
        try state.apply(.save(feed), now: now)
        let lost = try XCTUnwrap(state.pendingChanges.first)
        try state.apply(.delete(feed.id))
        var edited = feed
        edited.segments[0].side = .right
        try state.apply(.save(edited), now: now)
        let retried = state.pendingChanges
        let serialized = try JSONEncoder().encode(state)
        state = try JSONDecoder().decode(TrackerState.self, from: serialized)
        XCTAssertFalse(try state.merge([lost.acknowledged], submitted: retried))
        XCTAssertEqual(state.feeds, [edited])
        let rebased = try XCTUnwrap(state.pendingChanges.first)
        XCTAssertEqual(rebased.baseVersion, 1)
        XCTAssertEqual(rebased.mutationID, retried.first?.mutationID)
        XCTAssertFalse(try state.merge([rebased.acknowledged], submitted: [rebased]))
        XCTAssertTrue(state.pendingChanges.isEmpty)
        XCTAssertEqual(state.feeds, [edited])
    }

    func testInFlightDeletionRemainsQueuedAfterServerAcknowledgesEarlierEdit() throws {
        var state = TrackerState()
        let feed = sample()
        try state.apply(.save(feed), now: now)
        let upload = try XCTUnwrap(state.pendingChanges.first)
        try state.apply(.delete(feed.id))
        XCTAssertFalse(try state.merge([upload.acknowledged], submitted: [upload]))
        XCTAssertTrue(state.feeds.isEmpty)
        let tombstone = try XCTUnwrap(state.pendingChanges.first)
        XCTAssertNil(tombstone.segments)
        XCTAssertEqual(tombstone.baseVersion, 1)
        XCTAssertNotEqual(tombstone.mutationID, upload.mutationID)
        XCTAssertEqual(tombstone.mutationID, state.mutationID(for: feed.id))
    }

    func testConflictAppliesOnlyToSubmittedMutation() throws {
        var state = TrackerState()
        let feed = sample()
        try state.apply(.save(feed), now: now)
        let upload = state.pendingChanges
        let deletion = RemoteFeed(id: feed.id, mutationID: UUID(), version: 2, segments: nil)
        XCTAssertFalse(try state.merge([deletion], submitted: [])) // Not in this batch.
        XCTAssertEqual(state.feeds, [feed])
        var edit = feed
        edit.segments[0].side = .right
        try state.apply(.save(edit), now: now)
        XCTAssertFalse(try state.merge([deletion], submitted: upload)) // Newer edit still unsent.
        XCTAssertEqual(state.feeds, [edit])
        let next = state.pendingChanges
        XCTAssertTrue(try state.merge([deletion], submitted: next))
        XCTAssertTrue(state.feeds.isEmpty)
        XCTAssertTrue(state.pendingChanges.isEmpty)
    }

    func testDeletionRequiresExplicitNullAndBadResponseCannotPartiallyMerge() throws {
        var state = TrackerState()
        let feed = sample()
        let valid = RemoteFeed(id: feed.id, mutationID: UUID(), version: 1, segments: feed.segments)
        let invalid = RemoteFeed(id: UUID(), mutationID: UUID(), version: 1, segments: [])
        XCTAssertThrowsError(try state.merge([valid, invalid], submitted: []))
        XCTAssertThrowsError(try state.merge([valid, valid], submitted: []))
        XCTAssertEqual(state, TrackerState())
        try state.apply(.save(feed), now: now)
        try state.apply(.delete(feed.id))
        let payload = try JSONEncoder().encode(XCTUnwrap(state.pendingChanges.first))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        XCTAssertTrue(object["segments"] is NSNull)

        let tombstone = RemoteFeed(id: feed.id, mutationID: UUID(), version: 2, segments: nil)
        let data = try JSONEncoder().encode(tombstone)
        XCTAssertEqual(try JSONDecoder().decode(RemoteFeed.self, from: data), tombstone)
        var incomplete = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        incomplete.removeValue(forKey: "segments")
        let missing = try JSONSerialization.data(withJSONObject: incomplete)
        XCTAssertThrowsError(try JSONDecoder().decode(RemoteFeed.self, from: missing))
    }

    func testResetClearsAccountHistoryTimerSettingsAndPendingChanges() throws {
        var state = TrackerState()
        state.accountID = "fictional-account"
        try state.apply(.save(sample()), now: now)
        try state.apply(.start(.right), now: now)
        try state.apply(.settings(Preferences(remindersEnabled: true, showLastOnWidget: true)))
        state.clearAccount()
        XCTAssertEqual(state, TrackerState())
    }

    private func sample() -> Feed {
        Feed(segments: [Segment(side: .left, start: now.addingTimeInterval(-60), end: now)])
    }
}

private extension FeedChange {
    var acknowledged: RemoteFeed {
        RemoteFeed(id: id, mutationID: mutationID, version: baseVersion + 1, segments: segments)
    }
}
