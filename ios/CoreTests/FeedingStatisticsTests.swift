import Foundation
import XCTest
@testable import MilkCore

final class FeedingStatisticsTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!

    private func date(_ value: String) throws -> Date {
        try XCTUnwrap(ISO8601DateFormatter().date(from: value))
    }

    private func feed(_ start: Date, length: TimeInterval = 600, id: UUID = UUID()) -> Feed {
        Feed(id: id, segments: [Segment(side: .left, start: start, end: start.addingTimeInterval(length))])
    }

    private func statistics(_ feeds: [Feed], minutes: Int = 360) -> FeedingStatistics {
        FeedingStatistics(feeds: feeds, startMinutes: minutes, timeZone: utc)
    }

    func testEmptyHistoryHasNoTrackedDaysOrAverage() throws {
        let now = try date("2026-01-04T10:00:00Z")
        let stats = FeedingStatistics(state: TrackerState(), timeZone: utc)
        let summary = stats.summary(at: now)
        XCTAssertEqual(stats.startMinutes, 360)
        XCTAssertEqual(summary.rolling, 0)
        XCTAssertEqual(summary.today, 0)
        XCTAssertEqual(summary.previous, 0)
        XCTAssertEqual(summary.week.map(\.count), Array(repeating: 0, count: 7))
        let month = stats.month(containing: now, now: now)
        XCTAssertEqual(month.days.filter(\.isCurrent).count, 1)
        XCTAssertEqual(month.trackedDays, 0)
        XCTAssertNil(month.average)
        XCTAssertTrue(stats.sessions(on: month.days[0], now: now).isEmpty)
        XCTAssertEqual(stats.duration(on: month.days[0], now: now), 0)
        XCTAssertNil(stats.lastCompleted(at: now))
    }

    func testSwitchesStopAndDiscardChangeOnlyTheLogicalSessionCount() throws {
        let start = try date("2026-05-12T06:00:00Z")
        var state = TrackerState()
        func check(_ seconds: TimeInterval, expected: Int) throws {
            let now = start.addingTimeInterval(seconds)
            let stats = FeedingStatistics(state: state, timeZone: utc)
            let summary = stats.summary(at: now)
            XCTAssertEqual(summary.rolling, expected)
            XCTAssertEqual(summary.today, expected)
            XCTAssertEqual(stats.month(containing: now, now: now).total, expected)
            let day = try XCTUnwrap(summary.week.last)
            if let timer = state.active {
                let row = try XCTUnwrap(stats.sessions(on: day, now: now).last)
                XCTAssertEqual(row.active, timer)
                XCTAssertEqual(row.duration, timer.elapsed(at: now))
                XCTAssertEqual(row.start, timer.start)
                XCTAssertNil(row.feed)
            }
        }
        try state.apply(.start(.left), now: start)
        let first = try XCTUnwrap(state.active)
        try check(0, expected: 1)
        for seconds in [60.0, 90, 120] {
            try state.apply(.switchSide(XCTUnwrap(state.active).revision), now: start.addingTimeInterval(seconds))
            try check(seconds, expected: 1)
        }
        try state.apply(.stop(XCTUnwrap(state.active).revision), now: start.addingTimeInterval(180))
        try check(180, expected: 1)
        XCTAssertEqual(state.feeds.first?.id, first.id)
        XCTAssertEqual(state.feeds.first?.segments.count, 4)
        try state.apply(.start(.right), now: start.addingTimeInterval(300))
        try check(300, expected: 2)
        try state.apply(.discard(XCTUnwrap(state.active).revision), now: start.addingTimeInterval(360))
        try check(360, expected: 1)
    }

    func testManualInsertionEditDeleteAndUndoReassignTheOriginalStart() throws {
        let now = try date("2026-01-01T10:00:00Z")
        let original = feed(try date("2026-01-01T05:50:00Z"), length: 1500)
        let revised = feed(try date("2026-01-01T06:00:00Z"), id: original.id)
        var state = TrackerState()
        func inspect(today: Int, prior: Int) {
            let stats = FeedingStatistics(state: state, timeZone: utc)
            let summary = stats.summary(at: now)
            XCTAssertEqual(summary.today, today)
            XCTAssertEqual(summary.previous, prior)
            XCTAssertEqual(summary.rolling, today + prior)
            XCTAssertEqual(stats.month(containing: now, now: now).total, today)
            XCTAssertEqual(stats.month(containing: summary.week[5].start, now: now).total, prior)
        }
        try state.apply(.save(original), now: now)
        inspect(today: 0, prior: 1)
        try state.apply(.save(revised), now: now)
        inspect(today: 1, prior: 0)
        try state.apply(.delete(revised.id), now: now)
        inspect(today: 0, prior: 0)
        try state.apply(.save(revised), now: now)
        inspect(today: 1, prior: 0)
        XCTAssertEqual(state.feeds, [revised])
    }

    func testDuplicateIDsAreCountedOnceButCoincidentIndependentStartsBothCount() throws {
        let start = try date("2026-06-02T08:00:00Z")
        let active = ActiveFeed(side: .left, start: start)
        let done = try active.completed(at: start.addingTimeInterval(180))
        let second = feed(start)
        let stats = FeedingStatistics(feeds: [done, done, second], active: active, timeZone: utc)
        let summary = stats.summary(at: second.end)
        XCTAssertEqual(stats.completed, [second, done])
        XCTAssertEqual(stats.lastCompleted(at: second.end), second)
        XCTAssertEqual(summary.today, 2)
        XCTAssertEqual(summary.rolling, 2)
        let details = stats.sessions(on: try XCTUnwrap(summary.week.last), now: second.end)
        XCTAssertEqual(details.compactMap(\.feed), [done, second])
        XCTAssertTrue(details.compactMap(\.active).isEmpty)
        XCTAssertEqual(details.map(\.duration).reduce(0, +), 780)
    }

    func testGeneratedExerciseCannotContributeToPersonalStatistics() throws {
        var sample = TrackerState(samples: true)
        try sample.apply(.start(.left))
        try sample.apply(.stop(XCTUnwrap(sample.active).revision))
        try sample.apply(.start(.right))
        let now = try XCTUnwrap(sample.active).start.addingTimeInterval(60)
        let personal = feed(now.addingTimeInterval(-3000))
        let mixed = FeedingStatistics(feeds: [personal] + sample.feeds, active: sample.active, timeZone: utc)
        XCTAssertTrue(FeedingStatistics(state: sample, timeZone: utc).completed.isEmpty)
        XCTAssertEqual(mixed.completed, [personal])
        XCTAssertEqual(mixed.summary(at: now).rolling, 1)
        XCTAssertEqual(mixed.month(containing: now, now: now).total, 1)
    }

    func testExactRollingWindowAndFutureEligibilityWithoutNewWrites() throws {
        let now = try date("2026-07-01T10:00:00Z")
        let cutoff = now.addingTimeInterval(-86_400)
        let exact = feed(cutoff)
        let recent = feed(cutoff.addingTimeInterval(0.125))
        let current = feed(now)
        let future = feed(now.addingTimeInterval(90))
        let stats = statistics([future, current, recent, exact])
        XCTAssertEqual(stats.lastCompleted(at: now), current)
        XCTAssertEqual(stats.summary(at: now).rolling, 2)
        XCTAssertEqual(stats.summary(at: now.addingTimeInterval(-0.125)).rolling, 2)
        XCTAssertEqual(stats.nextTransition(after: now), now.addingTimeInterval(0.125))
        let later = now.addingTimeInterval(0.125)
        XCTAssertEqual(stats.summary(at: later).rolling, 1)
        XCTAssertEqual(stats.nextTransition(after: later), future.start)
        XCTAssertEqual(stats.summary(at: future.start).rolling, 2)
        XCTAssertEqual(stats.lastCompleted(at: future.start), future)
        let month = stats.month(containing: now, now: now)
        XCTAssertEqual(month.total, 1)
        XCTAssertEqual(stats.month(containing: now, now: future.start).total, 2)
        XCTAssertEqual(stats.sessions(on: month.days[0], now: now).map(\.id), [current.id])
        XCTAssertNil(statistics([future]).month(containing: now, now: now).average)
    }

    func testActiveFeedCrossingMidnightDayStartAndWindowUsesOnlyItsStart() throws {
        let start = try date("2026-10-02T23:55:00Z")
        let timer = ActiveFeed(side: .left, start: start)
        let stats = FeedingStatistics(feeds: [], active: timer, timeZone: utc)
        let boundary = try date("2026-10-03T06:00:00Z")
        XCTAssertEqual(stats.summary(at: start.addingTimeInterval(-1)).rolling, 0)
        XCTAssertEqual(stats.summary(at: start.addingTimeInterval(600)).today, 1)
        XCTAssertEqual(stats.summary(at: boundary).today, 0)
        XCTAssertEqual(stats.summary(at: boundary).previous, 1)
        XCTAssertEqual(stats.summary(at: boundary).rolling, 1)
        let expiry = start.addingTimeInterval(86_400)
        XCTAssertEqual(stats.summary(at: expiry.addingTimeInterval(-1)).rolling, 1)
        XCTAssertEqual(stats.summary(at: expiry).rolling, 0)
        let previous = stats.summary(at: expiry).week[5]
        XCTAssertEqual(stats.duration(on: previous, now: expiry), 86_400)
        XCTAssertEqual(stats.sessions(on: previous, now: expiry).first?.active, timer)
    }

    func testStartBoundaryCrossingAndChronologicalDetailsIncludingAnOvernightFeed() throws {
        let midnight = try date("2026-01-01T00:00:00Z")
        let crossing = feed(try date("2026-01-01T05:50:00Z"), length: 1500)
        let early = feed(try date("2025-12-31T06:00:00Z"), length: 720)
        let last = feed(try date("2026-01-01T05:59:00Z"), length: 60)
        let newDay = feed(try date("2026-01-01T06:00:00Z"))
        let overnight = feed(midnight, length: 120)
        let stats = statistics([last, overnight, crossing, early, newDay])
        XCTAssertEqual(stats.dayStart(containing: midnight), early.start)
        XCTAssertEqual(stats.monthStart(containing: stats.dayStart(containing: midnight)),
                       try date("2025-12-01T00:00:00Z"))
        let summary = stats.summary(at: newDay.start)
        XCTAssertEqual(summary.today, 1)
        XCTAssertEqual(summary.previous, 4)
        XCTAssertEqual(summary.rolling, 4)
        let december = stats.month(containing: early.start, now: newDay.start)
        let previous = try XCTUnwrap(december.days.last)
        XCTAssertEqual(previous.end, newDay.start)
        XCTAssertEqual(december.total, 4)
        XCTAssertEqual(stats.duration(on: previous, now: newDay.start), 2400)
        XCTAssertEqual(stats.sessions(on: previous, now: newDay.start).compactMap(\.feed),
                       [early, overnight, crossing, last])
        XCTAssertEqual(stats.month(containing: midnight, now: newDay.start).total, 1)
    }

    func testPreferenceChangeRecalculatesAllMonthsWithoutMutatingHistory() throws {
        let now = try date("2026-01-01T08:30:00Z")
        var state = TrackerState()
        for stamp in ["2026-01-01T00:00:00Z", "2026-01-01T05:29:00Z",
                      "2026-01-01T05:30:00Z", "2026-01-01T06:00:00Z"] {
            try state.apply(.save(feed(date(stamp))), now: now)
        }
        try state.apply(.start(.right), now: now)
        let original = state
        for (minutes, today) in [(360, 2), (0, 5), (330, 3), (1439, 5)] {
            try state.setFeedingDayMinutes(minutes)
            let stats = FeedingStatistics(state: state, timeZone: utc)
            XCTAssertEqual(stats.summary(at: now).today, today)
            XCTAssertEqual(stats.summary(at: now).rolling, 5)
            XCTAssertEqual(stats.month(containing: now, now: now).total, minutes == 1439 ? 0 : today)
            XCTAssertEqual(state.feeds, original.feeds)
            XCTAssertEqual(state.active, original.active)
            XCTAssertEqual(state.feeds.map { state.mutationID(for: $0.id) }, original.feeds.map { original.mutationID(for: $0.id) })
        }
    }

    func testMonthLengthsLeapDayAndNoDoubleCountingAtMonthEnd() throws {
        let now = try date("2026-12-31T09:00:00Z")
        let leapDay = try date("2024-02-29T06:00:00Z")
        let march = try date("2024-03-01T06:00:00Z")
        let stats = statistics([feed(leapDay), feed(march.addingTimeInterval(-1)), feed(march)])
        for (first, days) in [("2024-02-01T00:00:00Z", 29), ("2025-02-01T00:00:00Z", 28),
                              ("2024-03-01T00:00:00Z", 31), ("2024-04-01T00:00:00Z", 30)] {
            let month = stats.month(containing: try date(first), now: now)
            XCTAssertEqual(month.days.count, days)
            XCTAssertEqual(month.start, try date(first))
            XCTAssertEqual(month.days.map(\.end).dropLast(), month.days.map(\.start).dropFirst())
        }
        let february = stats.month(containing: leapDay, now: now)
        XCTAssertEqual(february.days.last?.start, leapDay)
        XCTAssertEqual(february.total, 2)
        XCTAssertEqual(february.trackedDays, 1)
        XCTAssertEqual(february.average, 2)
        XCTAssertEqual(stats.month(containing: march, now: now).total, 1)
    }

    func testTrackedDaysIncludeGapsAndCurrentPartialDayOnlyAfterTrackingBegins() throws {
        let now = try date("2026-12-22T12:00:00Z")
        let first = try date("2026-12-19T08:00:00Z")
        let stats = statistics([feed(first), feed(first.addingTimeInterval(7200)), feed(now.addingTimeInterval(5))])
        let month = stats.month(containing: now, now: now)
        XCTAssertEqual(month.days.prefix(18).filter(\.isTracked).count, 0)
        XCTAssertEqual(month.days.filter(\.isTracked).map(\.count), [2, 0, 0, 0])
        XCTAssertEqual(month.days.filter(\.isFuture).count, 9)
        XCTAssertEqual(month.days.filter(\.isCurrent).map(\.start), [stats.dayStart(containing: now)])
        XCTAssertEqual(month.trackedDays, 4)
        XCTAssertEqual(month.total, 2)
        XCTAssertEqual(month.average, 0.5)
        XCTAssertEqual(stats.summary(at: now).week.map(\.count), [0, 0, 0, 2, 0, 0, 0])
        let untracked = stats.month(containing: try date("2026-11-30T12:00:00Z"), now: now)
        XCTAssertNil(untracked.average)
        let empty = stats.month(containing: try date("2027-01-01T00:00:00Z"), now: try date("2027-02-01T06:00:00Z"))
        XCTAssertEqual(empty.total, 0)
        XCTAssertEqual(empty.trackedDays, 31)
        XCTAssertEqual(empty.average, 0)
    }

    func testProjectionAfterArchiveImportPreferenceEditAndReopen() throws {
        let now = try date("2027-03-05T06:55:00Z")
        let item = feed(now.addingTimeInterval(-3600))
        let archive = try FeedArchive.decode(FeedArchive.encode([item]), now: now)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("tracker.json")
        try TrackerStore(fileURL: url).update {
            XCTAssertEqual(try $0.importFeeds(archive, now: now), 1)
            XCTAssertEqual(try $0.importFeeds(archive, now: now), 0)
            try $0.setFeedingDayMinutes(330)
        }
        let restored = try TrackerStore(fileURL: url).read()
        let stats = FeedingStatistics(state: restored, timeZone: utc)
        XCTAssertEqual(stats.startMinutes, 330)
        XCTAssertEqual(stats.completed, [item])
        XCTAssertEqual(stats.summary(at: now).today, 1)
        XCTAssertEqual(stats.summary(at: now).rolling, 1)
    }
}

extension FeedingStatisticsTests {
    func testAustralianDayLengthChangesKeepRollingWindowAbsolute() throws {
        let sydney = try XCTUnwrap(TimeZone(identifier: "Australia/Sydney"))
        for (begin, end, hours, expectedRolling) in [
            ("2026-04-04T06:00:00+11:00", "2026-04-05T06:00:00+10:00", 25, 0),
            ("2026-10-03T06:00:00+10:00", "2026-10-04T06:00:00+11:00", 23, 1)
        ] {
            let first = try date(begin)
            let next = try date(end)
            let stats = FeedingStatistics(feeds: [feed(first)], timeZone: sydney)
            XCTAssertEqual(stats.nextDay(after: first), next)
            XCTAssertEqual(next.timeIntervalSince(first), Double(hours * 3600))
            XCTAssertEqual(stats.dayStart(containing: next.addingTimeInterval(-1)), first)
            let summary = stats.summary(at: next)
            XCTAssertEqual(summary.dayStart, next)
            XCTAssertEqual(summary.today, 0)
            XCTAssertEqual(summary.previous, 1)
            XCTAssertEqual(summary.rolling, expectedRolling)
            XCTAssertEqual(summary.week[5].end, next)
            XCTAssertEqual(summary.week[5].start, first)
            let expires = first.addingTimeInterval(86_400)
            XCTAssertTrue(stats.transitionDates(after: first, through: expires).contains(expires))
            XCTAssertEqual(stats.summary(at: expires).rolling, 0)
        }
    }

    func testSydneyNonexistentStartUsesFirstValidInstantAndRestoresWallTimeTomorrow() throws {
        let sydney = try XCTUnwrap(TimeZone(identifier: "Australia/Sydney"))
        let beforeJump = try date("2026-10-04T01:59:59+10:00")
        let jump = try date("2026-10-04T03:00:00+11:00")
        let tomorrow = try date("2026-10-05T02:30:00+11:00")
        let stats = FeedingStatistics(feeds: [feed(beforeJump), feed(jump)], startMinutes: 150, timeZone: sydney)
        XCTAssertEqual(stats.dayStart(containing: beforeJump), try date("2026-10-03T02:30:00+10:00"))
        XCTAssertEqual(stats.dayStart(containing: jump), jump)
        XCTAssertEqual(stats.nextTransition(after: beforeJump), jump)
        XCTAssertEqual(stats.nextDay(after: jump), tomorrow)
        XCTAssertEqual(stats.summary(at: jump).today, 1)
        XCTAssertEqual(stats.summary(at: jump).previous, 1)
        XCTAssertEqual(stats.month(containing: jump, now: jump).days[3].start, jump)
    }

    func testSydneyRepeatedStartUsesOnlyFirstOccurrenceEvenAfterClockMovesBackwards() throws {
        let sydney = try XCTUnwrap(TimeZone(identifier: "Australia/Sydney"))
        let first = try date("2026-04-05T02:30:00+11:00")
        let repeated = try date("2026-04-05T02:30:00+10:00")
        let secondHour = try date("2026-04-05T02:05:00+10:00")
        let stats = FeedingStatistics(feeds: [feed(first), feed(secondHour), feed(repeated)],
                                      startMinutes: 150, timeZone: sydney)
        XCTAssertEqual(stats.dayStart(containing: secondHour), first)
        XCTAssertEqual(stats.dayStart(containing: repeated), first)
        XCTAssertEqual(stats.summary(at: repeated).today, 3)
        XCTAssertEqual(stats.nextDay(after: first), try date("2026-04-06T02:30:00+10:00"))
        let empty = FeedingStatistics(feeds: [], startMinutes: 150, timeZone: sydney)
        XCTAssertEqual(empty.transitionDates(after: first.addingTimeInterval(-1), through: repeated), [first])
    }

    func testHalfHourDaylightSavingGapDoesNotSkipTheWholeDay() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Australia/Lord_Howe"))
        let stats = FeedingStatistics(feeds: [], startMinutes: 135, timeZone: zone)
        let gap = try date("2026-10-04T02:30:00+11:00")
        let before = try date("2026-10-03T02:15:00+10:30")
        let next = try date("2026-10-05T02:15:00+11:00")
        XCTAssertEqual(stats.nextDay(after: before), gap)
        XCTAssertEqual(stats.dayStart(containing: gap), gap)
        XCTAssertEqual(stats.nextDay(after: gap), next)
        XCTAssertEqual(stats.month(containing: gap, now: gap).days.count, 31)
    }

    func testDifferentDeviceTimeZonesCanChangeTheFeedingMonthWithoutChangingElapsedTime() throws {
        let start = try date("2027-01-01T01:00:00Z")
        let now = try date("2027-01-01T07:00:00Z")
        let sydney = try XCTUnwrap(TimeZone(identifier: "Australia/Sydney"))
        var state = TrackerState()
        try state.apply(.save(feed(start)), now: now)
        let original = state
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let local = FeedingStatistics(state: state, calendar: calendar, timeZone: utc)
        let away = FeedingStatistics(state: state, calendar: calendar, timeZone: sydney)
        XCTAssertEqual(local.summary(at: now).today, 0)
        XCTAssertEqual(away.summary(at: now).today, 1)
        XCTAssertEqual(local.summary(at: now).rolling, away.summary(at: now).rolling)
        XCTAssertEqual(local.month(containing: now, now: now).total, 0)
        XCTAssertEqual(away.month(containing: now, now: now).total, 1)
        XCTAssertEqual(away.completed, local.completed)
        XCTAssertEqual(state, original)
    }

    func testTimelineEventsAreExactUniqueAndMatchTheNextTransition() throws {
        let now = try date("2026-12-21T23:30:00Z")
        let midnight = try date("2026-12-22T00:00:00Z")
        let boundary = try date("2026-12-22T05:30:00Z")
        let tomorrow = try date("2026-12-23T00:00:00Z")
        let future = midnight.addingTimeInterval(60)
        let expired = feed(now.addingTimeInterval(-86_400))
        let agesOut = feed(now.addingTimeInterval(-86_340))
        let stats = statistics([expired, agesOut, feed(agesOut.start), feed(future), feed(boundary)], minutes: 330)
        let dates = stats.transitionDates(after: now, through: tomorrow)
        XCTAssertEqual(dates, [now.addingTimeInterval(60), midnight, future, boundary, tomorrow])
        for (from, to) in zip([now] + dates, dates) {
            XCTAssertEqual(stats.nextTransition(after: from), to)
        }
        XCTAssertEqual(stats.summary(at: now).rolling, 2)
        XCTAssertEqual(stats.summary(at: midnight).rolling, 0)
        XCTAssertEqual(stats.summary(at: future).today, 1)
        XCTAssertEqual(stats.summary(at: boundary).today, 1)
        XCTAssertEqual(stats.summary(at: boundary).previous, 1)
        XCTAssertEqual(stats.summary(at: boundary).rolling, 2)
        XCTAssertTrue(stats.transitionDates(after: now, through: now).isEmpty)
        XCTAssertEqual(statistics([], minutes: 0).transitionDates(after: now, through: tomorrow), [midnight, tomorrow])
    }

    func testSeveralYearsOfHistoryYieldBoundedWeekAndDaySlices() throws {
        let now = try date("2026-12-31T23:00:00Z")
        // Ten per day, with the last at 23:00 UTC. No assumptions about the
        // test runner's timezone or CPU speed.
        let spacing: TimeInterval = 86_400 / 10
        let many = (0..<18_300).map { feed(now.addingTimeInterval(-Double($0) * spacing)) }
        let stats = statistics(many, minutes: 0)
        XCTAssertEqual(stats.completed.count, 18_300)
        XCTAssertEqual(stats.summary(at: now).week.map(\.count), Array(repeating: 10, count: 7))
        XCTAssertEqual(stats.summary(at: now).rolling, 10)
        let month = stats.month(containing: now, now: now)
        XCTAssertEqual(month.total, 310)
        XCTAssertEqual(month.average, 10)
        let day = month.days[21]
        let rows = stats.sessions(on: day, now: now)
        XCTAssertEqual(rows.count, 10)
        XCTAssertEqual(rows.map(\.start), rows.map(\.start).sorted())
        XCTAssertEqual(stats.duration(on: day, now: now), 6000)
    }
}

extension FeedingStatisticsTests {
    func testPauseAcrossSixAMKeepsOriginalDayAndExcludesBreakFromDuration() throws {
        let start = try date("2026-05-01T05:55:00Z")
        var state = TrackerState()
        try state.apply(.start(.right), now: start)
        try state.apply(.pause(XCTUnwrap(state.active).revision), now: start.addingTimeInterval(120))
        func check(_ seconds: Double, duration: Double) throws {
            let now = start.addingTimeInterval(seconds)
            let stats = FeedingStatistics(state: state, timeZone: utc)
            let summary = stats.summary(at: now)
            XCTAssertEqual(summary.today, 0)
            XCTAssertEqual(summary.previous, 1)
            XCTAssertEqual(summary.rolling, 1)
            XCTAssertEqual(stats.month(containing: now, now: now).total, 0)
            let day = summary.week[5]
            XCTAssertEqual(stats.month(containing: day.start, now: now).total, 1)
            XCTAssertEqual(stats.duration(on: day, now: now), duration)
        }
        try check(600, duration: 120)
        try state.apply(.resume(XCTUnwrap(state.active).revision), now: start.addingTimeInterval(600))
        try check(720, duration: 240)
        try state.apply(.stop(XCTUnwrap(state.active).revision), now: start.addingTimeInterval(720))
        try check(900, duration: 240)
    }
}
