import Foundation
import SwiftUI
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

    @MainActor
    func testChartDrawsHistoricalAndCurrentBarsOnContinuousDayAxis() async throws {
        let now = local(2025, 3, 6, hour: 17)
        var feeds: [Feed] = []
        for day in 1...6 {
            for hour in 7...10 {
                let start = local(2025, 3, day, hour: hour)
                feeds.append(Feed(segments: [Segment(side: .left, start: start, end: start.addingTimeInterval(600))]))
            }
        }
        let index = FeedingStatistics(feeds: feeds, timeZone: zone)
        let page = index.month(containing: now, now: now)
        let today = try XCTUnwrap(page.days.first(where: \.isCurrent))
        for scheme in [ColorScheme.light, .dark] {
            let view = MonthlyFeedChart(page: page, calendar: index.calendar, selected: today, select: { _ in })
                .frame(width: 340)
                .background(Color.milkSurface)
                .environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            let image = try XCTUnwrap(renderer.cgImage)
            let pixels = try XCTUnwrap(CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            pixels.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(image.width), height: CGFloat(image.height)))
            let bytes = try XCTUnwrap(pixels.data).assumingMemoryBound(to: UInt8.self)
            // Look for tall coloured columns. A legend, selection stripe,
            // zero dots or a correct average line alone must never pass.
            var purpleColumns = 0, berryColumns = 0
            for x in 0..<image.width {
                var purple = 0, berry = 0
                for y in 0..<image.height {
                    let offset = 4 * (y * image.width + x)
                    let red = Int(bytes[offset]), g = Int(bytes[offset + 1]), blue = Int(bytes[offset + 2])
                    // Purple in both appearances, excluding the neutral selection stripe.
                    if blue - red > 28 && blue - g > 48 && red > g { purple += 1 }
                    if red - g > 28 && red - blue > 12 { berry += 1 }
                }
                if purple > 65 { purpleColumns += 1 }
                if berry > 65 { berryColumns += 1 }
            }
            XCTAssertGreaterThanOrEqual(purpleColumns, 15)
            XCTAssertGreaterThanOrEqual(berryColumns, 3)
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
