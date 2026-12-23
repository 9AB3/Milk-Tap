import Foundation
import XCTest
@testable import MilkTap

final class FeedingTrendPresentationTests: XCTestCase {
    private let zone = TimeZone(identifier: "Australia/Sydney")!

    private func local(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    func testPickerStoresEveryWallClockMinuteWithoutADateOrZoneConversion() {
        for minute in 0..<1440 {
            let date = FeedingDayClock.date(minutes: minute)
            XCTAssertEqual(FeedingDayClock.minutes(date), minute)
        }
        XCTAssertFalse(FeedingDayClock.label(minutes: 360).isEmpty)
        XCTAssertNotEqual(FeedingDayClock.label(minutes: 0), FeedingDayClock.label(minutes: 720))
    }

    func testDecemberUntilSixAndNoNavigationIntoTheFuture() throws {
        let before = local(2027, 1, 1, hour: 2)
        let after = local(2027, 1, 1, hour: 6)
        let index = FeedingStatistics(feeds: [], timeZone: zone)
        var selection = TrendSelection()
        let december = selection.page(in: index, now: before)
        XCTAssertEqual(december.start, local(2026, 12, 1))
        XCTAssertEqual(selection.selected(in: december)?.start, local(2026, 12, 31, hour: 6))
        let since = ReportingFormat.since(index.dayStart(containing: before), now: before, calendar: index.calendar)
        XCTAssertTrue(since.contains("yesterday"))
        selection.move(1, in: index, now: before)
        XCTAssertNil(selection.month)
        let january = selection.page(in: index, now: after)
        XCTAssertEqual(january.start, local(2027, 1, 1))
        selection.select(try XCTUnwrap(january.days.last))
        XCTAssertEqual(selection.selected(in: january), january.days.first)
        selection.move(-1, in: index, now: after)
        XCTAssertEqual(selection.month, december.start)
        selection.select(try XCTUnwrap(december.days.first))
        XCTAssertEqual(selection.selected(in: december), december.days.first)
        selection.move(1, in: index, now: after)
        XCTAssertNil(selection.day)
        XCTAssertNil(selection.month)
    }

    func testWidgetURLCanOnlyNavigateAndHasNoPersonalPayload() throws {
        XCTAssertEqual(AppRoute(url: FeedWidgetCounts.trendsURL), .trends)
        for text in ["milktap://start", "milktap://trends/stop", "milktap://trends?feed=1",
                     "milktap://trends#record", "https://www.icloud.com/share/fixture"] {
            XCTAssertNil(AppRoute(url: try XCTUnwrap(URL(string: text))))
        }
    }

    func testLongStoredHistoryKeepsStableRowsAndDayHeadersAcrossHistoricalEdit() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TrackerStore(fileURL: directory.appendingPathComponent("history.json"))
        let now = local(2025, 3, 4, hour: 8)
        let state = try store.update { state in
            for offset in 1...480 {
                let date = now.addingTimeInterval(-Double(offset) * 10_800)
                let segment = Segment(side: .left, start: date, end: date.addingTimeInterval(900))
                try state.apply(.save(Feed(segments: [segment])), now: now)
            }
        }
        let index = FeedingStatistics(state: state, timeZone: zone)
        let rows = HistoryRows(feeds: index.completed)
        XCTAssertEqual(rows.count, 480)
        XCTAssertTrue(rows[0].beginsDay(in: index.calendar))
        XCTAssertFalse(rows[1].beginsDay(in: index.calendar))
        XCTAssertTrue(rows[2].beginsDay(in: index.calendar))
        XCTAssertEqual(rows[1].interval, 10_800)
        XCTAssertNil(rows.last?.interval)
        var edit = rows[311].feed
        edit.segments[0].side = .right
        try store.update { try $0.apply(.save(edit), now: now) }
        let reload = FeedingStatistics(state: try store.read(), timeZone: zone)
        let updated = HistoryRows(feeds: reload.completed)
        XCTAssertEqual(rows.map(\.id), updated.map(\.id))
        XCTAssertEqual(updated[311].feed, edit)
        let before = index.month(containing: edit.start, now: now)
        let after = reload.month(containing: edit.start, now: now)
        XCTAssertEqual(before, after)
        let day = try XCTUnwrap(after.days.first { $0.start <= edit.start && edit.start < $0.end })
        XCTAssertEqual(reload.sessions(on: day, now: now).first { $0.id == edit.id }?.feed, edit)
    }

    @MainActor
    func testCachedHistoryChangesAfterImportCorrectionPreferenceAndDeletion() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TrackerStore(fileURL: directory.appendingPathComponent("presentation.json"))
        let model = try TrackerModel(store: store)
        let now = local(2025, 3, 4, hour: 8)
        let start = now.addingTimeInterval(-900)
        var feed = Feed(segments: [Segment(side: .left, start: start, end: now)])
        XCTAssertEqual(model.statistics.summary(at: now).rolling, 0)
        try store.update { _ = try $0.importFeeds([feed]) }
        model.reload()
        XCTAssertEqual(model.statistics.summary(at: now).rolling, 1)
        try store.update { try $0.setFeedingDayMinutes(315) }
        model.reload()
        XCTAssertEqual(model.statistics.startMinutes, 315)
        XCTAssertEqual(model.statistics.summary(at: now).rolling, 1)
        feed.segments[0].start.addTimeInterval(-86400)
        feed.segments[0].end.addTimeInterval(-86400)
        try store.update { try $0.apply(.save(feed), now: now) }
        model.reload()
        XCTAssertEqual(model.statistics.summary(at: now).rolling, 0)
        XCTAssertEqual(model.statistics.completed, [feed])
        try store.update { try $0.apply(.delete(feed.id), now: now) }
        model.reload()
        XCTAssertTrue(model.statistics.completed.isEmpty)
    }
}
