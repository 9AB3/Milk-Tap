import Foundation
import XCTest
@testable import MilkCore

/// Fictional sessions in the normal personal record format. The transport
/// here is a serialized data transfer between independent tracker states.
final class PersonalSharingTests: XCTestCase {
    private let eight = Date(timeIntervalSince1970: 1_735_718_400) // 2025-01-01 08:00 UTC
    private let owner = SyncBinding(accountID: "owner", zoneName: SyncBinding.personalZone,
                                    ownerName: "self", shared: false)
    private let guest = SyncBinding(accountID: "partner", zoneName: SyncBinding.personalZone,
                                    ownerName: "owner", shared: true)

    private func time(_ minutes: Double) -> Date { eight.addingTimeInterval(minutes * 60) }

    private func feed(_ minute: Double, id: UUID = UUID(), side: Side = .left) -> Feed {
        Feed(id: id, segments: [Segment(side: side, start: time(minute), end: time(minute + 10))])
    }

    private func connected(_ target: SyncBinding) throws -> TrackerState {
        var device = TrackerState()
        try device.connect(target, includeLocal: false)
        return device
    }

    private func transmit(_ source: inout TrackerState, to recipient: inout TrackerState) throws {
        let batch = source.pendingChanges
        for record in batch { try record.validate(samples: false) }
        let wire = try batch.map { try $0.cloudPayload() }
        let page = try wire.map(SyncRecord.fromCloudPayload)
        try recipient.merge(page, for: XCTUnwrap(recipient.binding), lastPage: true)
        try source.acknowledge(batch, for: XCTUnwrap(source.binding))
        try recipient.validate()
        try source.validate()
    }

    private func restart(_ state: TrackerState) throws -> TrackerState {
        let restored = try JSONDecoder().decode(TrackerState.self, from: JSONEncoder().encode(state))
        try restored.validate()
        return restored
    }

    func testOwnerStartsAtEightPartnerFinishesAtEightTwentyFiveAndBothMeasureFromEight() throws {
        var a = try connected(owner)
        var b = try connected(guest)
        var preferences = a.settings
        preferences.remindersEnabled = true
        try a.apply(.settings(preferences))
        a.choosePrivacy(true)
        b.choosePrivacy(false)
        try a.apply(.start(.left), now: eight)
        let original = try XCTUnwrap(a.active)
        try transmit(&a, to: &b)
        XCTAssertEqual(b.active, original)
        XCTAssertEqual(b.active?.elapsed(at: time(10)), 600)
        XCTAssertTrue(b.pendingChanges.isEmpty)
        try b.apply(.stop(original.revision), now: time(25))
        let completion = b.pendingChanges
        b = try restart(b)
        try transmit(&b, to: &a)
        try a.merge(completion, for: owner, lastPage: true)
        for device in [a, b] {
            XCTAssertNil(device.active)
            XCTAssertEqual(device.feeds.count, 1)
            let row = try XCTUnwrap(device.feeds.first)
            XCTAssertEqual(row.id, original.id)
            XCTAssertEqual(row.start, eight)
            XCTAssertEqual(row.end, time(25))
            XCTAssertEqual(row.duration, 1500)
            XCTAssertEqual(row.duration(on: .left), 1500)
            XCTAssertEqual(row.lastSide, .left)
            XCTAssertEqual(row.elapsed(sinceStartAt: time(120)), 7200)
            XCTAssertTrue(device.pendingChanges.isEmpty)
        }
        XCTAssertEqual(a.feeds, b.feeds)
        XCTAssertEqual(a.nextReminder(now: time(120)), time(180))
        XCTAssertNil(b.nextReminder(now: time(120)))
        XCTAssertTrue(a.allowsWidgetDetails)
        XCTAssertFalse(b.allowsWidgetDetails)
    }

    func testPartnerStartsOwnerSwitchesAndBothCanEditAndDeleteWithoutRevivingOlderRecords() throws {
        var a = try connected(owner)
        var b = try connected(guest)
        try b.apply(.start(.right), now: eight)
        try transmit(&b, to: &a)
        try a.apply(.switchSide(XCTUnwrap(a.active).revision), now: time(10))
        try transmit(&a, to: &b)
        let rightThenLeft = try XCTUnwrap(b.active)
        XCTAssertEqual(rightThenLeft.start, eight)
        XCTAssertEqual(rightThenLeft.side, .left)
        XCTAssertEqual(rightThenLeft.duration(on: .right, at: time(25)), 600)
        try b.apply(.stop(rightThenLeft.revision), now: time(25))
        try transmit(&b, to: &a)
        var edited = try XCTUnwrap(a.feeds.first)
        edited.segments[1].end = time(28)
        try a.apply(.save(edited), now: time(30))
        try transmit(&a, to: &b)
        XCTAssertEqual(b.feeds, [edited])
        try b.apply(.delete(edited.id), now: time(31))
        edited.segments[1].end = time(29)
        try a.apply(.save(edited), now: time(32))
        let delayed = a.pendingChanges
        try transmit(&b, to: &a)
        try b.merge(delayed, for: guest)
        XCTAssertTrue(a.feeds.isEmpty)
        XCTAssertTrue(b.feeds.isEmpty)
        XCTAssertEqual(a.conflicts.first?.other.feed, edited)
        XCTAssertEqual(b.conflicts.first?.other.feed, edited)
        try a.resolve(XCTUnwrap(a.conflicts.first), using: .recover, now: time(34))
        try transmit(&a, to: &b)
        XCTAssertEqual(a.feeds, b.feeds)
        XCTAssertEqual(a.feeds.first?.segments, edited.segments)
        XCTAssertNotEqual(a.feeds.first?.id, edited.id)
    }

    func testOwnerConsentAndDisconnectInvalidateSurfacesAndKeepTheRunningTimer() throws {
        var state = TrackerState()
        try state.apply(.start(.left), now: eight)
        let session = try XCTUnwrap(state.active)
        let offline = state
        XCTAssertTrue(offline.pendingChanges.isEmpty)
        XCTAssertThrowsError(try state.connect(owner, includeLocal: false))
        XCTAssertThrowsError(try state.connect(guest, includeLocal: true))
        XCTAssertEqual(state, offline)
        try state.connect(owner, includeLocal: true)
        let connectedRevision = state.contentRevision
        XCTAssertNotEqual(connectedRevision, offline.contentRevision)
        XCTAssertEqual(state.pendingChanges.first?.timer, session)
        XCTAssertTrue(state.needsPrivacyChoice)
        XCTAssertTrue(state.requiresActivePrivacy)
        XCTAssertFalse(state.allowsWidgetDetails)
        XCTAssertFalse(state.allowsActiveDetails)
        try state.apply(.settings(Preferences(remindersEnabled: true)))
        XCTAssertFalse(state.allowsActiveDetails)
        state.choosePrivacy(true)
        XCTAssertNotEqual(state.contentRevision, connectedRevision)
        XCTAssertTrue(state.allowsActiveDetails)
        let permittedRevision = state.contentRevision
        state.choosePrivacy(false)
        XCTAssertNotEqual(state.contentRevision, permittedRevision)
        let hiddenRevision = state.contentRevision
        state.disconnect()
        XCTAssertNotEqual(state.contentRevision, hiddenRevision)
        state = try restart(state)
        XCTAssertEqual(state.active, session)
        XCTAssertFalse(state.allowsActiveDetails)
        XCTAssertNil(state.binding)
        XCTAssertTrue(state.pendingChanges.isEmpty)
        let different = SyncBinding(accountID: "other", zoneName: owner.zoneName, ownerName: "self", shared: false)
        XCTAssertThrowsError(try state.connect(different, includeLocal: true))
        XCTAssertThrowsError(try state.merge([], for: owner))
        XCTAssertFalse(state.syncEnabled)
        try state.apply(.stop(session.revision), now: time(25))
        let beforeReconnect = state.contentRevision
        try state.connect(owner, includeLocal: true)
        XCTAssertNotEqual(state.contentRevision, beforeReconnect)
        XCTAssertTrue(state.settings.remindersEnabled)
        XCTAssertFalse(state.needsPrivacyChoice)
        XCTAssertFalse(state.allowsWidgetDetails)
        XCTAssertEqual(state.pendingChanges.first?.feed, state.feeds.first)
    }

    func testParticipantCopiesOnlyNewCompletedFeedsAfterEveryPageAndKeepsPrivateOriginals() throws {
        var a = try connected(owner)
        let duplicate = feed(-300)
        let changed = feed(-240)
        let removed = feed(-180)
        let privateOnly = feed(-120)
        let privateDeletion = feed(-60)
        for row in [duplicate, changed, removed] { try a.apply(.save(row), now: eight) }
        try a.apply(.delete(removed.id), now: eight)
        let timerOverlap = feed(5)
        try a.apply(.start(.left), now: eight)
        let active = try XCTUnwrap(a.active)
        var b = TrackerState()
        let historical = feed(-240, id: changed.id, side: .right)
        let repeated = Feed(segments: duplicate.segments)
        for row in [privateOnly, repeated, historical, removed, privateDeletion, timerOverlap] {
            try b.apply(.save(row), now: time(30))
        }
        try b.apply(.delete(privateDeletion.id), now: time(30))
        let originals = b.feeds
        let deletedMutation = b.mutationID(for: privateDeletion.id)
        try b.connect(guest, includeLocal: true)
        XCTAssertTrue(b.awaitingHistoryMerge)
        XCTAssertTrue(b.feeds.isEmpty)
        XCTAssertTrue(b.pendingChanges.isEmpty)
        try b.merge(a.pendingChanges.filter { $0.id == changed.id }, for: guest)
        b = try restart(b)
        XCTAssertEqual(b.feeds, [changed])
        XCTAssertTrue(b.awaitingHistoryMerge)
        XCTAssertTrue(b.pendingChanges.isEmpty)
        let invalid = SyncRecord(id: UUID(), value: .completed(feed(-20)), modifiedAt: eight)
        let waiting = b
        XCTAssertThrowsError(try b.merge(a.pendingChanges + [invalid], for: guest, lastPage: true))
        XCTAssertEqual(b, waiting)
        try b.merge(a.pendingChanges, for: guest, lastPage: true)
        XCTAssertFalse(b.awaitingHistoryMerge)
        XCTAssertEqual(b.active, active)
        XCTAssertEqual(b.feeds, [privateOnly, changed, duplicate])
        XCTAssertEqual(b.pendingChanges.map(\.id), [privateOnly.id])
        XCTAssertEqual(b.pendingChanges.first?.revision, 1)
        XCTAssertEqual(Set(b.conflicts.compactMap { $0.other.feed?.id }), [changed.id, timerOverlap.id])
        let merged = b
        try b.merge([], for: guest, lastPage: true)
        XCTAssertEqual(b, merged)
        try transmit(&b, to: &a)
        XCTAssertEqual(a.feeds, b.feeds)
        XCTAssertEqual(a.active, active)
        XCTAssertNil(a.mutationID(for: privateDeletion.id))
        b.disconnect()
        XCTAssertEqual(b.feeds, originals)
        XCTAssertEqual(b.mutationID(for: privateDeletion.id), deletedMutation)
        XCTAssertFalse(b.awaitingHistoryMerge)
        XCTAssertNil(b.active)
    }

    func testInterruptedInitialMergeRemainsBoundToTheAcceptedInvitation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = TrackerStore(fileURL: root.appendingPathComponent("tracker.json"))
        let original = feed(-30)
        let started = try disk.update {
            try $0.apply(.save(original), now: eight)
            try $0.connect(guest, includeLocal: true)
            try $0.merge([], for: guest)
            $0.changeToken = Data([4, 2])
        }
        let reopened = TrackerStore(fileURL: disk.fileURL)
        XCTAssertEqual(try reopened.read(), started)
        let paused = try reopened.update { $0.syncEnabled = false }
        XCTAssertThrowsError(try reopened.update { try $0.merge([], for: guest, lastPage: true) })
        XCTAssertEqual(try disk.read(), paused)
        let left = try disk.update { $0.disconnect() }
        XCTAssertEqual(left.feeds, [original])
        XCTAssertFalse(left.awaitingHistoryMerge)
        XCTAssertTrue(left.pendingChanges.isEmpty)
        XCTAssertEqual(left.quarantinedChangeCount, 0)
        let other = SyncBinding(accountID: guest.accountID, zoneName: guest.zoneName, ownerName: "other", shared: true)
        let elsewhere = try disk.update { try $0.connect(other, includeLocal: false) }
        XCTAssertThrowsError(try reopened.update { try $0.merge([], for: guest, lastPage: true) })
        XCTAssertEqual(try disk.read(), elsewhere)
        let result = try reopened.update { try $0.merge([], for: other, lastPage: true) }
        XCTAssertTrue(result.feeds.isEmpty)
        XCTAssertTrue(result.pendingChanges.isEmpty)
        let restored = try disk.update { $0.disconnect() }
        XCTAssertEqual(restored.feeds, [original])
        let separate = try disk.update {
            try $0.connect(guest, includeLocal: false)
            try $0.merge([], for: guest, lastPage: true)
        }
        XCTAssertFalse(separate.awaitingHistoryMerge)
        XCTAssertTrue(separate.pendingChanges.isEmpty)
        XCTAssertTrue(separate.feeds.isEmpty)
    }

    func testLeaveRestoresPrivateSettingsAndKeepsUnsentPartnerEditForExactAccountOnly() throws {
        var b = TrackerState()
        let privateOwner = SyncBinding(accountID: guest.accountID, zoneName: owner.zoneName,
                                       ownerName: owner.ownerName, shared: false)
        let local = feed(-180)
        try b.apply(.save(local), now: eight)
        try b.connect(privateOwner, includeLocal: true)
        b.choosePrivacy(false)
        b.disconnect()
        let localRevision = b.contentRevision
        try b.connect(guest, includeLocal: false)
        XCTAssertNotEqual(b.contentRevision, localRevision)
        XCTAssertFalse(b.allowsActiveDetails)
        b.choosePrivacy(true)
        let shared = feed(-60)
        try b.apply(.save(shared), now: eight)
        let unsent = b.pendingChanges
        let sharedRevision = b.contentRevision
        b.disconnect()
        b = try restart(b)
        XCTAssertEqual(b.feeds, [local])
        XCTAssertFalse(b.allowsActiveDetails)
        XCTAssertFalse(b.needsPrivacyChoice)
        XCTAssertNotEqual(b.contentRevision, sharedRevision)
        XCTAssertEqual(b.quarantinedChangeCount, 1)
        let stranger = SyncBinding(accountID: "stranger", zoneName: guest.zoneName,
                                   ownerName: guest.ownerName, shared: true)
        XCTAssertThrowsError(try b.connect(stranger, includeLocal: true))
        XCTAssertThrowsError(try b.acknowledge(unsent, for: guest))
        try b.connect(privateOwner, includeLocal: true)
        XCTAssertEqual(b.pendingChanges.map(\.id), [local.id])
        XCTAssertThrowsError(try b.merge(unsent, for: guest, lastPage: true))
        b.disconnect()
        try b.connect(guest, includeLocal: false)
        XCTAssertTrue(b.needsPrivacyChoice)
        XCTAssertFalse(b.allowsActiveDetails)
        XCTAssertEqual(b.pendingChanges, unsent)
        XCTAssertEqual(b.feeds, [shared])
    }

    func testOfflineCompetingStartsRetainBothSessionsAndRejectAnEarlyFinish() throws {
        var a = try connected(owner)
        var b = try connected(guest)
        try a.apply(.start(.left), now: eight)
        try b.apply(.start(.right), now: time(1))
        let initial = try XCTUnwrap(a.active)
        let competing = try XCTUnwrap(b.active)
        let first = a.pendingChanges
        let second = b.pendingChanges
        a = try restart(a)
        b = try restart(b)
        try a.merge(second, for: owner)
        try b.merge(first, for: guest)
        XCTAssertEqual(a.active, initial)
        XCTAssertEqual(b.active, initial)
        XCTAssertEqual(a.conflicts.first?.other.id, competing.id)
        XCTAssertEqual(b.active?.elapsed(at: time(-1)), 0)
        let before = b
        XCTAssertThrowsError(try b.apply(.stop(initial.revision), now: time(-1)))
        XCTAssertThrowsError(try b.apply(.switchSide(competing.revision), now: time(5)))
        XCTAssertEqual(b, before)
        try b.apply(.stop(initial.revision), now: time(25))
        try transmit(&b, to: &a)
        XCTAssertNil(a.active)
        try a.resolve(XCTUnwrap(a.conflicts.first), using: .recover, now: time(28))
        try transmit(&a, to: &b)
        XCTAssertEqual(a.feeds, b.feeds)
        XCTAssertEqual(Set(a.feeds.map(\.id)), [initial.id, competing.id])
        XCTAssertEqual(a.conflicts.first?.kind, .overlap)
    }

    func testRealAndGeneratedZonesRejectEachOthersTimersEditsAndTombstones() throws {
        var production = try connected(owner)
        var samples = TrackerState(samples: true)
        let sampleZone = SyncBinding(accountID: owner.accountID, zoneName: SampleClock.zoneName,
                                     ownerName: owner.ownerName, shared: false)
        XCTAssertThrowsError(try samples.connect(owner, includeLocal: true))
        try samples.connect(sampleZone, includeLocal: false)
        var ordinary = TrackerState()
        XCTAssertThrowsError(try ordinary.connect(sampleZone, includeLocal: true))
        for step in 0...3 {
            switch step {
            case 0:
                try production.apply(.start(.left), now: eight)
                try samples.apply(.start(.left))
            case 1:
                try production.apply(.stop(XCTUnwrap(production.active).revision), now: time(25))
                try samples.apply(.stop(XCTUnwrap(samples.active).revision))
            case 2:
                try production.apply(.save(feed(0, id: XCTUnwrap(production.feeds.first).id)), now: time(30))
                try samples.editSample(XCTUnwrap(samples.feeds.first).id)
            default:
                try production.apply(.delete(XCTUnwrap(production.feeds.first).id), now: time(31))
                try samples.apply(.delete(XCTUnwrap(samples.feeds.first).id))
            }
            let before = production
            let sampleBefore = samples
            XCTAssertThrowsError(try production.merge(samples.pendingChanges, for: owner, lastPage: true))
            XCTAssertThrowsError(try samples.merge(production.pendingChanges, for: sampleZone, lastPage: true))
            XCTAssertThrowsError(try production.acknowledge(samples.pendingChanges, for: owner))
            XCTAssertEqual(production, before)
            XCTAssertEqual(samples, sampleBefore)
        }
    }
}

extension PersonalSharingTests {
    func testPartnerPausesOwnerResumesAndPartnerFinishesOneFeed() throws {
        var a = try connected(owner)
        var b = try connected(guest)
        try a.apply(.start(.right), now: eight)
        let started = try XCTUnwrap(a.active)
        try transmit(&a, to: &b)
        try b.apply(.pause(started.revision), now: time(5))
        try transmit(&b, to: &a)
        a = try restart(a)
        let frozen = try XCTUnwrap(a.active)
        XCTAssertEqual(frozen.elapsed(at: time(15)), 300)
        XCTAssertEqual(frozen.duration(on: .right, at: time(15)), 300)
        XCTAssertTrue(a.feeds.isEmpty)
        XCTAssertThrowsError(try a.apply(.stop(started.revision), now: time(15)))
        XCTAssertThrowsError(try a.apply(.switchSide(frozen.revision), now: time(15)))
        try a.apply(.resume(frozen.revision), now: time(15))
        try a.apply(.switchSide(XCTUnwrap(a.active).revision), now: time(17))
        try a.apply(.pause(XCTUnwrap(a.active).revision), now: time(20))
        try transmit(&a, to: &b)
        try b.apply(.resume(XCTUnwrap(b.active).revision), now: time(25))
        let resumed = try XCTUnwrap(b.active)
        XCTAssertEqual(resumed.timerOrigin, time(15))
        XCTAssertEqual(resumed.timerStart(on: .left), time(22))
        try b.apply(.stop(resumed.revision), now: time(28))
        try transmit(&b, to: &a)
        XCTAssertEqual(a.feeds, b.feeds)
        XCTAssertTrue(a.conflicts.isEmpty)
        XCTAssertTrue(b.conflicts.isEmpty)
        XCTAssertEqual(a.feeds.count, 1)
        let saved = try XCTUnwrap(a.feeds.first)
        XCTAssertEqual(saved.id, started.id)
        XCTAssertEqual(saved.start, eight)
        XCTAssertEqual(saved.end, time(28))
        XCTAssertEqual(saved.duration, 13 * 60)
        XCTAssertEqual(saved.duration(on: .right), 7 * 60)
        XCTAssertEqual(saved.duration(on: .left), 6 * 60)
        XCTAssertEqual(saved.elapsed(sinceStartAt: time(40)), 40 * 60)
        let data = try FeedArchive.encode(a.feeds)
        XCTAssertEqual(try FeedArchive.decode(data, now: time(40)), a.feeds)
    }

    func testPauseSurvivesDiskRestartAndStopUsesLastFeedingInstant() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TrackerStore(fileURL: directory.appendingPathComponent("personal.json"))
        let paused = try store.update { state in
            try state.apply(.settings(.init(remindersEnabled: true, intervalMinutes: 60, anchor: .end)))
            try state.apply(.start(.left), now: eight)
            try state.apply(.pause(XCTUnwrap(state.active).revision), now: time(8))
        }
        XCTAssertNil(paused.nextReminder(now: time(10)))
        let reopened = TrackerStore(fileURL: store.fileURL)
        let frozen = try XCTUnwrap(reopened.read().active)
        XCTAssertTrue(frozen.isPaused)
        XCTAssertEqual(frozen.elapsed(at: time(400)), 480)
        let finished = try reopened.update { try $0.apply(.stop(frozen.revision), now: time(25)) }
        XCTAssertEqual(finished.feeds.first?.end, time(8))
        XCTAssertEqual(finished.feeds.first?.duration, 480)
        XCTAssertEqual(finished.nextReminder(now: time(25)), time(68))
        XCTAssertNil(finished.active)
    }

    func testBreakValidationRejectsStaleAndBackdatedActionsAndCorruptImports() throws {
        var state = TrackerState()
        try state.apply(.start(.left), now: eight)
        let first = try XCTUnwrap(state.active)
        XCTAssertThrowsError(try state.apply(.pause(first.revision), now: time(-1)))
        try state.apply(.pause(first.revision), now: time(1))
        let revision = try XCTUnwrap(state.active).revision
        XCTAssertThrowsError(try state.apply(.pause(revision), now: time(2)))
        XCTAssertThrowsError(try state.apply(.resume(revision), now: eight))
        try state.apply(.resume(revision), now: time(3))
        XCTAssertThrowsError(try state.apply(.resume(revision), now: time(4)))
        XCTAssertThrowsError(try state.apply(.stop(XCTUnwrap(state.active).revision), now: time(2)))
        try state.apply(.pause(XCTUnwrap(state.active).revision), now: time(4))
        try state.apply(.resume(XCTUnwrap(state.active).revision), now: time(6))
        try state.apply(.stop(XCTUnwrap(state.active).revision), now: time(7))
        var feed = try XCTUnwrap(state.feeds.first)
        XCTAssertEqual(feed.duration, 180)
        feed.segments[0].breaks = [FeedBreak(start: time(1), end: time(4)), FeedBreak(start: time(3), end: time(5))]
        XCTAssertThrowsError(try FeedArchive.encode([feed]))
        feed.segments[0].breaks = [FeedBreak(start: time(1), end: time(8))]
        XCTAssertThrowsError(try feed.validate())
    }
}

extension PersonalSharingTests {
    func testOldReadersCannotSilentlyOverwriteBreaks() throws {
        var a = try connected(owner)
        try a.apply(.start(.right), now: eight)
        let original = try XCTUnwrap(a.pendingChanges.first)
        XCTAssertEqual(try JSONDecoder().decode(SyncRecord.self, from: original.cloudPayload()), original)
        func protected(_ device: TrackerState) throws {
            let row = try XCTUnwrap(device.pendingChanges.first)
            let data = try row.cloudPayload()
            XCTAssertThrowsError(try JSONDecoder().decode(SyncRecord.self, from: data))
            XCTAssertEqual(try SyncRecord.fromCloudPayload(data), row)
        }
        try a.apply(.pause(XCTUnwrap(a.active).revision), now: time(1))
        try protected(a)
        try a.apply(.resume(XCTUnwrap(a.active).revision), now: time(3))
        try protected(a)
        try a.apply(.switchSide(XCTUnwrap(a.active).revision), now: time(4))
        try protected(a)
        try a.apply(.stop(XCTUnwrap(a.active).revision), now: time(5))
        try protected(a)
    }
}
