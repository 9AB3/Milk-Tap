import Foundation
import WidgetKit

/// Only displayable values enter the timeline. A shared history without local
/// permission must not even expose the presence of an active feed.
struct FeedSurface: Sendable {
    struct Completed: Equatable, Sendable {
        let side: Side
        let start: Date
        let duration: TimeInterval
        let left: TimeInterval
        let right: TimeInterval

        init(_ feed: Feed) {
            side = feed.lastSide
            start = feed.start
            duration = feed.duration
            left = feed.duration(on: .left)
            right = feed.duration(on: .right)
        }
    }

    let lab = SharedTracker.isCloudLab
    let available: Bool
    let revision: UUID
    let current: FeedAttributes.ContentState?
    let last: Completed?
    let reminder: Date?
    let counts: FeedWidgetCounts?

    var running: Bool { current != nil }
    var side: Side? { current?.side ?? last?.side }
    var start: Date? { current?.start ?? last?.start }

    init(_ state: TrackerState, now: Date = .now, family: WidgetFamily = .systemLarge,
         timeZone: TimeZone = .current) {
        self.init(state, now: now, family: family, index: Self.index(for: state, timeZone: timeZone))
    }

    // Control Centre only needs the current timer and the guarded revision.
    // Never build or retain a historical index for a start/switch control.
    init(controlsFor state: TrackerState) {
        self.init(state, now: .now, family: .accessoryRectangular, index: nil)
    }

    fileprivate static func index(for state: TrackerState, timeZone: TimeZone) -> FeedingStatistics? {
        guard !state.isSample, state.allowsWidgetDetails else { return nil }
        return FeedingStatistics(state: state, timeZone: timeZone)
    }

    fileprivate init(_ state: TrackerState, now: Date, family: WidgetFamily, index: FeedingStatistics?) {
        available = !state.isSample && state.allowsActiveDetails
        revision = available ? state.contentRevision : UUID()
        current = available ? state.active.map {
            FeedAttributes.ContentState($0, revision: state.contentRevision)
        } : nil
        let eligible = index?.lastCompleted(at: now)
        last = eligible.map(Completed.init)
        reminder = state.active == nil ? eligible.flatMap { state.settings.reminder(after: now, latest: $0) } : nil
        counts = index.flatMap { FeedWidgetCounts(index: $0, now: now, family: family) }
    }

    var paused: Bool { current?.pausedAt != nil }
    var leftButton: FeedCommand { paused ? .resume : (running ? .change : .left) }
    var rightButton: FeedCommand { running ? .stop : .right }

    func allows(_ command: FeedCommand) -> Bool {
        guard available, lab == SharedTracker.isCloudLab else { return false }
        if paused { return command == .resume || command == .stop }
        return command != .resume && command.startsFeed != running
    }

    func intent(_ command: FeedCommand) -> FeedIntent {
        FeedIntent(command, revision: revision, lab: lab)
    }
}

/// Keep only the values that a given size displays. Accessory widgets never
/// receive graph data. An unreadable or hidden history supplies no index.
struct FeedWidgetCounts: Equatable, Sendable {
    static let trendsURL = URL(string: "milktap://trends")!

    let rolling: Int
    let today: Int?
    let dayStart: Date
    let week: [FeedingDay]
    let timeZone: TimeZone

    init?(index: FeedingStatistics, now: Date, family: WidgetFamily) {
        guard family == .systemSmall || family == .systemMedium || family == .systemLarge else { return nil }
        let summary = index.summary(at: now)
        rolling = summary.rolling
        today = family == .systemSmall ? nil : summary.today
        dayStart = summary.dayStart
        week = family == .systemLarge ? summary.week : []
        timeZone = index.calendar.timeZone
    }

    func since(at date: Date, localZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let time = dayStart.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone))
        let prefix = calendar.isDate(dayStart, inSameDayAs: date) ? "" : weekday(dayStart) + ", "
        let zone = timeZone == localZone ? "" : " " + (timeZone.abbreviation(for: dayStart) ?? timeZone.identifier)
        return "Since " + prefix + time + zone
    }

    func weekday(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(timeZone: timeZone).weekday(.abbreviated))
    }
}

struct FeedEntry: TimelineEntry, Sendable {
    let date: Date
    let surface: FeedSurface?

    /// Cap peak memory for unusually dense imports. A short timeline can
    /// request its next refresh at the last projected event.
    static let limit = 96

    /// Read the App Group once. Derive each distinct instant from the same
    /// sorted session index. WidgetKit advances relative times between events.
    static func timeline(from now: Date, family: WidgetFamily, timeZone: TimeZone = .current,
                         read: () throws -> TrackerState) -> [FeedEntry] {
        guard let state = try? read() else { return [FeedEntry(date: now, surface: nil)] }
        guard let index = FeedSurface.index(for: state, timeZone: timeZone) else {
            return [FeedEntry(date: now, surface: FeedSurface(state, now: now, family: family, index: nil))]
        }

        let end = now.addingTimeInterval(48 * 3600)
        let transitions = index.transitionDates(after: now, through: end)
        var dates: [Date] = [now]
        for date in transitions {
            // Lock Screen panels have no frequency display. Keep only future
            // starts that can change their recap or reminder.
            if family == .accessoryRectangular && index.lastCompleted(at: date)?.start != date { continue }
            dates.append(date)
        }
        var entries: [FeedEntry] = []
        func entry(at date: Date) -> FeedEntry {
            FeedEntry(date: date, surface: FeedSurface(state, now: date, family: family, index: index))
        }
        for (offset, date) in dates.enumerated() {
            let item = entry(at: date)
            entries.append(item)
            let next = offset + 1 < dates.count ? dates[offset + 1] : .distantFuture
            if entries.count < limit, let reminder = item.surface?.reminder, reminder < next, reminder <= end {
                entries.append(entry(at: reminder))
            }
            if entries.count >= limit { break }
        }
        return entries
    }
}
