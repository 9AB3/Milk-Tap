import WidgetKit
import XCTest
@testable import MilkTap

final class FeedWidgetStatisticsTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!
    private let morning = Date(timeIntervalSince1970: 1_735_718_400) // 1 January 2025, 08:00 UTC

    @discardableResult
    private func insert(_ start: Date, side: Side = .left, in state: inout TrackerState) throws -> Feed {
        let feed = Feed(segments: [.init(side: side, start: start, end: start.addingTimeInterval(300))])
        // A remote clock can be ahead of the device displaying the entry.
        try state.apply(.save(feed), now: feed.end)
        return feed
    }

    func testFamilyProjectionsShowOnlyTheRequestedMetricsAndKeepTheCommands() throws {
        var state = TrackerState()
        let now = morning
        let boundary = morning.addingTimeInterval(-2 * 3600)
        try insert(boundary.addingTimeInterval(-6 * 86400), in: &state)
        try insert(boundary.addingTimeInterval(-600), in: &state)
        let latest = try insert(boundary, side: .right, in: &state)
        for family in [WidgetFamily.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular] {
            let surface = FeedSurface(state, now: now, family: family, timeZone: utc)
            XCTAssertEqual(surface.leftButton, .left)
            XCTAssertEqual(surface.rightButton, .right)
            XCTAssertEqual(surface.last?.right, 300)
            XCTAssertEqual(surface.side, .right)
            XCTAssertEqual(surface.start, latest.start)
            if family == .accessoryRectangular {
                XCTAssertNil(surface.counts)
                continue
            }
            let counts = try XCTUnwrap(surface.counts)
            XCTAssertEqual(counts.rolling, 2)
            XCTAssertEqual(counts.dayStart, boundary)
            XCTAssertEqual(counts.today, family == .systemSmall ? nil : 1)
            if family == .systemLarge {
                XCTAssertEqual(counts.week.map(\.count), [1, 0, 0, 0, 0, 1, 1])
                XCTAssertEqual(counts.week.filter(\.isCurrent).map(\.start), [boundary])
            } else {
                XCTAssertTrue(counts.week.isEmpty)
            }
        }
        let controls = FeedSurface(controlsFor: state)
        XCTAssertNil(controls.counts)
        XCTAssertNil(controls.last)
        XCTAssertTrue(controls.allows(.left))
        XCTAssertEqual(FeedWidgetCounts.trendsURL.absoluteString, "milktap://trends")
    }

    func testTimelineRecomputesExpiryNewDayFutureStartAndReminderFromOneRead() throws {
        var state = TrackerState()
        try state.setFeedingDayMinutes(5 * 60 + 30)
        var settings = state.settings
        settings.remindersEnabled = true
        settings.intervalMinutes = 30
        try state.apply(.settings(settings))

        let boundary = morning.addingTimeInterval(-9000) // 05:30
        let now = boundary.addingTimeInterval(-120)
        let expiring = try insert(boundary.addingTimeInterval(-86460), in: &state)
        let recent = try insert(boundary.addingTimeInterval(-600), in: &state)
        let future = try insert(boundary.addingTimeInterval(120), side: .right, in: &state)

        var reads = 0
        let entries = FeedEntry.timeline(from: now, family: .systemLarge, timeZone: utc) {
            reads += 1
            return state
        }
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(entries.map(\.date), Set(entries.map(\.date)).sorted())
        func surface(at date: Date) throws -> FeedSurface {
            try XCTUnwrap(entries.first(where: { $0.date == date })?.surface)
        }
        let original = try surface(at: now)
        XCTAssertEqual(original.last?.start, recent.start)
        XCTAssertEqual(original.counts?.rolling, 2)
        XCTAssertEqual(original.counts?.today, 1)
        let expired = try surface(at: expiring.start.addingTimeInterval(86400))
        XCTAssertEqual(expired.counts?.rolling, 1)
        XCTAssertEqual(expired.counts?.today, 1)
        let next = try surface(at: boundary)
        XCTAssertEqual(next.counts?.rolling, 1)
        XCTAssertEqual(next.counts?.today, 0)
        XCTAssertEqual(next.counts?.week.dropLast().last?.count, 1)
        XCTAssertEqual(next.counts?.week.last?.start, boundary)
        let started = try surface(at: future.start)
        XCTAssertEqual(started.side, .right)
        XCTAssertEqual(started.counts?.rolling, 2)
        XCTAssertEqual(started.counts?.today, 1)
        let due = future.start.addingTimeInterval(1800)
        XCTAssertEqual(started.reminder, due)
        XCTAssertNil(try surface(at: due).reminder)
        XCTAssertEqual(try surface(at: future.start.addingTimeInterval(86400)).counts?.rolling, 0)

        let panels = FeedEntry.timeline(from: now, family: .accessoryRectangular, timeZone: utc) { state }
        XCTAssertEqual(panels.map(\.date), [now, future.start, due])
        XCTAssertNil(panels.last?.surface?.reminder)
    }

    func testSydneySpringDayTurnsOverOneHourBeforeTheRollingExpiry() throws {
        let sydney = try XCTUnwrap(TimeZone(identifier: "Australia/Sydney"))
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2025-10-04T06:00:00+10:00"))
        var state = TrackerState()
        try insert(start, in: &state)
        let entries = FeedEntry.timeline(from: start, family: .systemLarge, timeZone: sydney) { state }
        let next = start.addingTimeInterval(23 * 3600)
        let boundary = try XCTUnwrap(entries.first(where: { $0.date == next })?.surface?.counts)
        XCTAssertEqual(boundary.today, 0)
        XCTAssertEqual(boundary.rolling, 1)
        XCTAssertEqual(boundary.week.last?.start, next)
        let expiry = start.addingTimeInterval(86400)
        XCTAssertEqual(entries.first(where: { $0.date == expiry })?.surface?.counts?.rolling, 0)
        try state.setFeedingDayMinutes(7 * 60)
        let changed = FeedSurface(state, now: next, family: .systemLarge, timeZone: sydney)
        XCTAssertNotEqual(changed.counts?.dayStart, boundary.dayStart)
        XCTAssertEqual(changed.counts?.rolling, 1)
    }

    func testMidnightRelabelsTheSameDayUntilTheConfiguredBoundary() throws {
        let midnight = morning.addingTimeInterval(-8 * 3600)
        let earlier = midnight.addingTimeInterval(-3600)
        var state = TrackerState()
        try insert(earlier, in: &state)
        let entries = FeedEntry.timeline(from: earlier, family: .systemMedium, timeZone: utc) { state }
        let first = try XCTUnwrap(entries.first?.surface?.counts)
        let later = try XCTUnwrap(entries.first(where: { $0.date == midnight })?.surface?.counts)
        XCTAssertEqual(first.dayStart, later.dayStart)
        XCTAssertEqual(first.today, later.today)
        XCTAssertNotEqual(first.since(at: earlier, localZone: utc), later.since(at: midnight, localZone: utc))
        XCTAssertTrue(later.since(at: midnight, localZone: utc).contains(first.weekday(first.dayStart)))
    }

    func testActiveCountsAcrossSwitchStopDiscardAndAgeingOutWithoutAnotherTap() throws {
        var state = TrackerState()
        try state.apply(.start(.left), now: morning)
        let first = FeedSurface(state, now: morning, timeZone: utc)
        XCTAssertEqual(first.counts?.rolling, 1)
        XCTAssertEqual(first.counts?.today, 1)
        XCTAssertEqual(first.leftButton, .change)
        XCTAssertEqual(first.rightButton, .stop)
        let controls = FeedSurface(controlsFor: state)
        XCTAssertEqual(controls.current, first.current)
        XCTAssertNil(controls.counts)
        XCTAssertTrue(controls.allows(.stop))
        let switched = morning.addingTimeInterval(300)
        try state.apply(.switchSide(XCTUnwrap(state.active?.revision)), now: switched)
        let entries = FeedEntry.timeline(from: switched, family: .systemLarge, timeZone: utc) { state }
        XCTAssertEqual(entries.first?.surface?.counts, first.counts)
        let expiry = morning.addingTimeInterval(86400)
        let aged = try XCTUnwrap(entries.first(where: { $0.date == expiry })?.surface)
        XCTAssertEqual(aged.counts?.rolling, 0)
        XCTAssertEqual(aged.start, morning)
        XCTAssertTrue(aged.running)
        XCTAssertEqual(aged.side, .right)
        var discarded = state
        let revision = try XCTUnwrap(state.active?.revision)
        let end = switched.addingTimeInterval(600)
        try discarded.apply(.discard(revision), now: end)
        XCTAssertEqual(FeedSurface(discarded, now: end, timeZone: utc).counts?.today, 0)
        try state.apply(.stop(revision), now: end)
        XCTAssertEqual(FeedSurface(state, now: end, timeZone: utc).counts, first.counts)
        let completed = try XCTUnwrap(state.feeds.first)
        try state.apply(.delete(completed.id), now: end)
        XCTAssertEqual(FeedSurface(state, now: end, timeZone: utc).counts?.rolling, 0)
        try state.apply(.save(completed), now: end)
        XCTAssertEqual(FeedSurface(state, now: end, timeZone: utc).counts, first.counts)
    }

    func testUnavailableProtectedStorageAndHiddenHistoryDoNotLeakTransitionDatesOrCounts() throws {
        for family in [WidgetFamily.systemSmall, .systemMedium, .systemLarge] {
            let unreadable = FeedEntry.timeline(from: morning, family: family) {
                throw TrackerError.storageUnavailable
            }
            XCTAssertEqual(unreadable.map(\.date), [morning])
            XCTAssertNil(unreadable.first?.surface)

            var state = TrackerState()
            try insert(morning.addingTimeInterval(-3600), in: &state)
            state.choosePrivacy(false)
            let hidden = FeedEntry.timeline(from: morning, family: family) { state }
            XCTAssertEqual(hidden.map(\.date), [morning])
            XCTAssertNil(hidden.first?.surface?.counts)
            XCTAssertNil(hidden.first?.surface?.last)
            try state.apply(.start(.right), now: morning)
            XCTAssertNil(FeedSurface(state, now: morning, family: family).counts)
            var sample = TrackerState(samples: true)
            try sample.apply(.start(.left))
            let fictional = FeedSurface(sample, now: morning, family: family)
            XCTAssertNil(fictional.counts)
            XCTAssertFalse(fictional.available)
        }
    }
}
