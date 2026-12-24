import Foundation
import XCTest
@testable import MilkCore

final class FeedingDayPreferenceTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let owner = SyncBinding(accountID: "a", zoneName: SyncBinding.personalZone,
                                    ownerName: "owner", shared: false)
    private let guest = SyncBinding(accountID: "b", zoneName: SyncBinding.personalZone,
                                    ownerName: "owner", shared: true)
    private let sydney = TimeZone(identifier: "Australia/Sydney")!
    private let perth = TimeZone(identifier: "Australia/Perth")!
    private let instant = Date(timeIntervalSince1970: 1_735_718_400)

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testUnboundSelectionSurvivesRelaunchAndPreservesFeedTimerAndReminder() throws {
        let store = TrackerStore(fileURL: directory.appendingPathComponent("tracker.json"))
        let before = try store.update {
            try $0.apply(.settings(Preferences(remindersEnabled: true, intervalMinutes: 161)))
            let feed = Feed(segments: [Segment(side: .left, start: instant, end: instant.addingTimeInterval(600))])
            try $0.apply(.save(feed), now: instant.addingTimeInterval(600))
            try $0.apply(.start(.right), now: instant.addingTimeInterval(7_200))
        }
        XCTAssertEqual(before.feedingDayMinutes, 360)
        XCTAssertNil(before.reportingTimeZone)
        for minutes in [0, 1, 330, 1439, 360] {
            try store.update { try $0.setFeedingDayMinutes(minutes) }
            let read = try TrackerStore(fileURL: store.fileURL).read()
            XCTAssertEqual(read.feedingDayMinutes, minutes)
            XCTAssertFalse(read.feedingDayPending)
            XCTAssertEqual(read.feeds, before.feeds)
            XCTAssertEqual(read.active, before.active)
            XCTAssertEqual(read.settings, before.settings)
            XCTAssertEqual(read.contentRevision, before.contentRevision)
            XCTAssertNil(read.reportingTimeZone)
        }
        for minutes in [-1, 1440] {
            XCTAssertThrowsError(try store.update { try $0.setFeedingDayMinutes(minutes) })
        }
        XCTAssertEqual(try store.read().feedingDayMinutes, 360)
    }

    func testOwnerSeedsOnceAndBothDevicesUseSameClockWhenTravelling() throws {
        var a = TrackerState()
        var b = TrackerState()
        try a.setFeedingDayMinutes(330)
        try b.setFeedingDayMinutes(420)
        try a.connect(owner, includeLocal: true)
        try b.connect(guest, includeLocal: false)
        // A new participant cannot seed a zone from their private preference.
        XCTAssertEqual(b.feedingDayMinutes, 360)
        XCTAssertThrowsError(try b.mergeFeedingDay(nil, for: guest, ownerTimeZone: perth)) { error in
            guard case FeedingDaySyncError.awaitingOwner = error else { return XCTFail("Expected owner") }
        }
        XCTAssertNil(b.pendingFeedingDay)
        try a.mergeFeedingDay(nil, for: owner, ownerTimeZone: sydney)
        let preference = try XCTUnwrap(a.pendingFeedingDay)
        XCTAssertEqual(preference.minutes, 330)
        XCTAssertEqual(preference.timeZoneID, sydney.identifier)
        try a.acknowledgeFeedingDay(preference, for: owner)
        try b.mergeFeedingDay(preference, for: guest, ownerTimeZone: perth)
        try a.apply(.start(.left), now: instant)
        try b.merge(a.pendingChanges, for: guest)
        for local in [perth, TimeZone(identifier: "America/New_York")!] {
            let ownerStats = FeedingStatistics(state: a, timeZone: sydney)
            let guestStats = FeedingStatistics(state: b, timeZone: local)
            XCTAssertEqual(guestStats.summary(at: instant), ownerStats.summary(at: instant))
            XCTAssertEqual(guestStats.calendar.timeZone, sydney)
        }
        try b.setFeedingDayMinutes(15)
        let update = try XCTUnwrap(b.pendingFeedingDay)
        XCTAssertEqual(update.timeZoneID, sydney.identifier)
        try a.mergeFeedingDay(update, for: owner, ownerTimeZone: perth)
        try b.acknowledgeFeedingDay(update, for: guest)
        XCTAssertEqual(a.feedingDayMinutes, 15)
        XCTAssertEqual(a.reportingTimeZone, sydney)
        XCTAssertFalse(a.feedingDayPending)
        a.disconnect()
        b.disconnect()
        XCTAssertEqual(a.feedingDayMinutes, 330)
        XCTAssertEqual(b.feedingDayMinutes, 420)
        XCTAssertNil(a.reportingTimeZone)
        XCTAssertNil(b.reportingTimeZone)
    }

    func testPrivateCloudOwnerJoiningAnotherHistoryReturnsToTheirPreviousDayBeforeReconnecting() throws {
        let personal = SyncBinding(accountID: guest.accountID, zoneName: SyncBinding.personalZone,
                                   ownerName: "self", shared: false)
        let store = TrackerStore(fileURL: directory.appendingPathComponent("tracker.json"))
        try store.update {
            try $0.connect(personal, includeLocal: true)
            try $0.mergeFeedingDay(nil, for: personal, ownerTimeZone: perth)
            try $0.setFeedingDayMinutes(310)
        }
        let local = try XCTUnwrap(store.read().pendingFeedingDay)
        try store.update { try $0.acknowledgeFeedingDay(local, for: personal) }
        let partner = FeedingDayPreference(minutes: 700, timeZoneID: sydney.identifier, revision: 2)
        // Cover a local choice and one updated on another private device.
        for original in [310, 401] {
            try store.update {
                if original != 310 {
                    try $0.connect(personal, includeLocal: true)
                    let newer = FeedingDayPreference(minutes: original, timeZoneID: perth.identifier, revision: 8)
                    try $0.mergeFeedingDay(newer, for: personal, ownerTimeZone: sydney)
                }
                try $0.joinSharedHistory(guest, includeLocal: false)
                try $0.mergeFeedingDay(partner, for: guest, ownerTimeZone: perth)
                try $0.setFeedingDayMinutes(720)
                let edit = try XCTUnwrap($0.pendingFeedingDay)
                try $0.acknowledgeFeedingDay(edit, for: guest)
            }
            try TrackerStore(fileURL: store.fileURL).update { $0.disconnect() }
            let restored = try store.read()
            XCTAssertNil(restored.binding)
            XCTAssertFalse(restored.syncEnabled)
            XCTAssertEqual(restored.feedingDayMinutes, original)
            XCTAssertNil(restored.reportingTimeZone)
            XCTAssertFalse(restored.feedingDayPending)
        }
    }

    func testOfflineParticipantDraftCanOnlyResumeInItsOwnSharedHistory() throws {
        let store = TrackerStore(fileURL: directory.appendingPathComponent("tracker.json"))
        let other = SyncBinding(accountID: guest.accountID, zoneName: guest.zoneName, ownerName: "different", shared: true)
        let pending = try store.update {
            try $0.setFeedingDayMinutes(735)
            try $0.connect(guest, includeLocal: false)
            $0.syncEnabled = false
            try $0.setFeedingDayMinutes(315)
        }
        XCTAssertTrue(pending.feedingDayPending)
        XCTAssertNil(pending.reportingTimeZone)
        XCTAssertThrowsError(try store.update {
            try $0.mergeFeedingDay(nil, for: guest, ownerTimeZone: sydney)
        })
        let privateLog = try store.update { $0.disconnect() }
        XCTAssertEqual(privateLog.feedingDayMinutes, 735)
        XCTAssertFalse(privateLog.feedingDayPending)
        let unrelated = try store.update { try $0.connect(other, includeLocal: false) }
        XCTAssertFalse(unrelated.feedingDayPending)
        XCTAssertEqual(unrelated.feedingDayMinutes, 360)
        let reopened = TrackerStore(fileURL: store.fileURL)
        let restored = try reopened.update {
            $0.disconnect()
            try $0.connect(guest, includeLocal: false)
        }
        XCTAssertEqual(restored.pendingFeedingDay, pending.pendingFeedingDay)
        let seed = FeedingDayPreference(minutes: 400, timeZoneID: sydney.identifier, revision: 0)
        let merged = try reopened.update { try $0.mergeFeedingDay(seed, for: guest, ownerTimeZone: perth) }
        let upload = try XCTUnwrap(merged.pendingFeedingDay)
        XCTAssertEqual(upload.timeZoneID, sydney.identifier)
        XCTAssertEqual(upload.minutes, 315)
        XCTAssertEqual(try reopened.read().pendingFeedingDay, upload)
        XCTAssertThrowsError(try reopened.update { try $0.acknowledgeFeedingDay(upload, for: other) })
        try reopened.update { try $0.acknowledgeFeedingDay(upload, for: guest) }
        XCTAssertFalse(try reopened.read().feedingDayPending)
    }

    func testCompetingOfflineChangesConvergeByRevisionThenMutationIDInEitherOrder() throws {
        var a = TrackerState()
        var b = TrackerState()
        let baseline = FeedingDayPreference(minutes: 360, timeZoneID: sydney.identifier, revision: 10)
        try a.connect(owner, includeLocal: true)
        try b.connect(guest, includeLocal: false)
        try a.mergeFeedingDay(baseline, for: owner, ownerTimeZone: sydney)
        try b.mergeFeedingDay(baseline, for: guest, ownerTimeZone: perth)
        try a.setFeedingDayMinutes(0)
        try b.setFeedingDayMinutes(585)
        let first = try XCTUnwrap(a.pendingFeedingDay)
        let second = try XCTUnwrap(b.pendingFeedingDay)
        XCTAssertEqual(first.revision, 11)
        XCTAssertEqual(second.revision, first.revision)
        let winner = first.mutationID.uuidString > second.mutationID.uuidString ? first : second
        try a.mergeFeedingDay(second, for: owner, ownerTimeZone: sydney)
        try b.mergeFeedingDay(first, for: guest, ownerTimeZone: perth)
        XCTAssertEqual(a.feedingDayMinutes, winner.minutes)
        XCTAssertEqual(b.feedingDayMinutes, winner.minutes)
        try a.mergeFeedingDay(winner, for: owner, ownerTimeZone: sydney)
        try b.mergeFeedingDay(winner, for: guest, ownerTimeZone: perth)
        XCTAssertFalse(a.feedingDayPending)
        XCTAssertFalse(b.feedingDayPending)
        try a.setFeedingDayMinutes(280)
        let earlier = try XCTUnwrap(a.pendingFeedingDay)
        try a.setFeedingDayMinutes(305)
        try a.acknowledgeFeedingDay(earlier, for: owner)
        try a.mergeFeedingDay(earlier, for: owner, ownerTimeZone: perth)
        XCTAssertEqual(a.pendingFeedingDay?.minutes, 305)
        XCTAssertEqual(a.pendingFeedingDay?.revision, 13)
        XCTAssertEqual(a.pendingChanges, [])
    }

    func testInvalidZoneRevisionAndTimeCannotOverwriteValidSettings() throws {
        var state = TrackerState()
        try state.connect(owner, includeLocal: true)
        try state.mergeFeedingDay(nil, for: owner, ownerTimeZone: sydney)
        let original = state
        for invalid in [
            FeedingDayPreference(minutes: 1450, timeZoneID: "UTC", revision: 2),
            FeedingDayPreference(minutes: 60, timeZoneID: "unknown/unknown", revision: 2),
            FeedingDayPreference(minutes: 60, timeZoneID: nil, revision: 3),
            FeedingDayPreference(minutes: 60, timeZoneID: "UTC", revision: -1),
            FeedingDayPreference(minutes: 60, timeZoneID: "UTC", revision: Int.max)
        ] {
            XCTAssertThrowsError(try state.mergeFeedingDay(invalid, for: owner, ownerTimeZone: sydney))
            XCTAssertEqual(state, original)
        }
        var sample = TrackerState(samples: true)
        XCTAssertThrowsError(try sample.setFeedingDayMinutes(100))
        XCTAssertThrowsError(try state.mergeFeedingDay(nil, for: guest, ownerTimeZone: sydney))
        XCTAssertEqual(state, original)
    }
}
