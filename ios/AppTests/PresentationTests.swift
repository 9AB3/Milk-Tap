import SwiftUI
import UIKit
import XCTest
@testable import MilkTap

final class PresentationTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 740_000_000)

    private var sample: Feed {
        Feed(segments: [
            Segment(side: .left, start: start, end: start.addingTimeInterval(480)),
            Segment(side: .right, start: start.addingTimeInterval(480), end: start.addingTimeInterval(900))
        ])
    }

    func testSummaryImmediatelyAfterStopAndIndependentOfReminderAnchor() throws {
        var state = TrackerState()
        let feed = sample
        let now = start.addingTimeInterval(7_200)
        try state.apply(.save(feed), now: now)
        let immediate = FeedFormat.sinceStart(feed, now: feed.end)
        XCTAssertEqual(immediate, FeedFormat.duration(900) + " ago")
        for anchor in ReminderAnchor.allCases {
            try state.apply(.settings(Preferences(remindersEnabled: true, anchor: anchor)))
            XCTAssertEqual(FeedFormat.sinceStart(feed, now: now), FeedFormat.duration(7_200) + " ago")
            let next = try XCTUnwrap(state.nextReminder(now: now))
            let expected = (anchor == .start ? start : feed.end).addingTimeInterval(10_800)
            XCTAssertEqual(FeedFormat.reminder(next, now: now), FeedFormat.reminder(expected, now: now))
        }
    }

    func testReminderUsesLocalCalendarAndNoSeconds() throws {
        let today = Calendar.current.startOfDay(for: start)
        let following = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: today))
        let due = following.addingTimeInterval(7_201)
        XCTAssertEqual(FeedFormat.reminder(due, now: today), "Tomorrow at " + FeedFormat.time(due))
        XCTAssertEqual(FeedFormat.reminder(due, now: following), "Today at " + FeedFormat.time(due))
    }

    func testUndoExpiresAndAnInterveningWidgetChangeInvalidatesIt() throws {
        var state = TrackerState()
        let feed = sample
        try state.apply(.save(feed))
        try state.apply(.delete(feed.id))
        let clock = ContinuousClock.now
        let change = HistoryChange(id: feed.id, state: state, before: feed, deleted: true, extended: false, now: clock)
        let accessible = HistoryChange(id: feed.id, state: state, before: feed, deleted: true, extended: true, now: clock)
        XCTAssertTrue(change.isValid(in: state, now: clock.advanced(by: .seconds(6))))
        XCTAssertFalse(change.isValid(in: state, now: clock.advanced(by: .seconds(7))))
        XCTAssertTrue(accessible.isValid(in: state, now: clock.advanced(by: .seconds(10))))
        XCTAssertFalse(accessible.isValid(in: state, now: clock.advanced(by: .seconds(20))))
        try state.apply(.start(.left))
        XCTAssertFalse(change.isValid(in: state, now: clock))
        XCTAssertFalse(accessible.isValid(in: state, now: clock))
    }

    func testPartnerEditInvalidatesUndo() throws {
        var state = TrackerState()
        let zone = SyncBinding(accountID: "test", zoneName: "fictional", ownerName: "owner", shared: true)
        try state.connect(zone, includeLocal: false)
        let feed = sample
        try state.apply(.save(feed))
        let change = HistoryChange(id: feed.id, state: state, before: nil, deleted: false, extended: false)
        XCTAssertTrue(change.isValid(in: state))
        XCTAssertTrue(change.matches(state))
        var partner = state
        var edit = feed
        edit.segments[1].end.addTimeInterval(90)
        try partner.apply(.save(edit))
        try state.merge(partner.pendingChanges, for: zone)
        // A save followed by a partner correction during sheet dismissal
        // must never offer undo against the newly received record.
        XCTAssertFalse(change.matches(state))
        XCTAssertFalse(change.isValid(in: state))
        XCTAssertEqual(state.feeds, [edit])
    }

    @MainActor
    func testMilkDropArtworkIsBundled() {
        XCTAssertNotNil(UIImage(named: "MilkMascot"))
    }

    @MainActor
    func testNightAndDayTextContrast() async throws {
        for appearance in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: appearance)
            func luminance(_ color: Color) -> Double {
                var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
                let resolved = UIColor(color).resolvedColor(with: traits)
                XCTAssertTrue(resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
                func linear(_ value: CGFloat) -> Double {
                    let v = Double(value)
                    return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
                }
                return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
            }
            for foreground in [Color.milkInk, .milkSecondary, .milkPurple, .milkBerry] {
                for background in [Color.milkBackground, .milkSurface, .milkTint, .milkButter, .milkBlush] {
                    let a = luminance(foreground)
                    let b = luminance(background)
                    XCTAssertGreaterThanOrEqual((max(a, b) + 0.05) / (min(a, b) + 0.05), 4.5)
                }
            }
        }
    }
}
