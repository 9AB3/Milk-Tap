import Foundation

struct FeedingDay: Identifiable, Equatable, Sendable {
    var id: Date { start }
    let start: Date
    let end: Date
    let count: Int
    let isTracked: Bool
    let isFuture: Bool
    let isCurrent: Bool
}

struct FeedingSummary: Equatable, Sendable {
    let dayStart: Date
    let rolling: Int
    /// Oldest first, always including the current partial day.
    let week: [FeedingDay]

    var today: Int { week.last?.count ?? 0 }
    var previous: Int { week.dropLast().last?.count ?? 0 }
}

struct FeedingMonth: Equatable, Sendable {
    /// Civil month start for navigation, independent of the feeding day offset.
    let start: Date
    let days: [FeedingDay]

    var total: Int { days.reduce(0) { $0 + $1.count } }
    var trackedDays: Int { days.filter(\.isTracked).count }
    var average: Double? {
        let divisor = trackedDays
        return divisor == 0 ? nil : Double(total) / Double(divisor)
    }
}

struct FeedingSession: Identifiable, Equatable, Sendable {
    let id: UUID
    let start: Date
    let feed: Feed?
    let active: ActiveFeed?
    let duration: TimeInterval
}

/// An immutable projection of one history revision. The UI can reuse it across
/// timer ticks. Each interval uses two searches on original session starts,
/// even when several years of earlier records are present.
struct FeedingStatistics: Sendable {
    private static let window: TimeInterval = 86_400
    private let sessions: [FeedingSession]
    /// Newest first, matching FeedHistory for the log and editor. Use
    /// lastCompleted(at:) when the device clock could trail another phone.
    let completed: [Feed]
    let calendar: Calendar
    let startMinutes: Int

    init(state: TrackerState, calendar: Calendar = Calendar(identifier: .gregorian),
         timeZone: TimeZone = .current) {
        self.init(feeds: state.isSample ? [] : state.feeds,
                  active: state.isSample ? nil : state.active,
                  startMinutes: state.feedingDayMinutes, calendar: calendar,
                  timeZone: state.reportingTimeZone ?? timeZone)
    }

    init(feeds: [Feed], active: ActiveFeed? = nil, startMinutes: Int = FeedingDayPreference.defaultMinutes,
         calendar: Calendar = Calendar(identifier: .gregorian), timeZone: TimeZone = .current) {
        var calendar = calendar
        calendar.timeZone = timeZone
        self.calendar = calendar
        self.startMinutes = (0..<1440).contains(startMinutes) ? startMinutes : FeedingDayPreference.defaultMinutes

        // A completed session supersedes an older active copy of the same ID.
        // Canonical history already resolves edits, tombstones and parked drafts.
        var seen = Set<UUID>()
        var entries: [FeedingSession] = []
        entries.reserveCapacity(feeds.count + 1)
        for feed in feeds where !feed.segments.isEmpty && SampleClock.day(of: feed.id) == nil {
            guard seen.insert(feed.id).inserted else { continue }
            entries.append(FeedingSession(id: feed.id, start: feed.start, feed: feed,
                                          active: nil, duration: feed.duration))
        }
        if let active, SampleClock.day(of: active.id) == nil, !seen.contains(active.id) {
            entries.append(FeedingSession(id: active.id, start: active.start, feed: nil,
                                          active: active, duration: 0))
        }
        entries.sort {
            if $0.start != $1.start { return $0.start < $1.start }
            if $0.duration != $1.duration { return $0.duration < $1.duration }
            return $0.id.uuidString > $1.id.uuidString
        }
        sessions = entries
        completed = entries.reversed().compactMap(\.feed)
    }

    // Resolve the wall clock separately on each civil date. A repeated time
    // starts the day on its first occurrence. In a gap the clock jumps to
    // the first valid instant, with no change to the following day's setting.
    private func boundary(on date: Date) -> Date {
        let midnight = calendar.startOfDay(for: date)
        guard startMinutes != 0 else { return midnight }
        if let start = calendar.date(bySettingHour: startMinutes / 60, minute: startMinutes % 60,
                                     second: 0, of: midnight, matchingPolicy: .nextTime,
                                     repeatedTimePolicy: .first, direction: .forward),
           calendar.isDate(start, inSameDayAs: midnight),
           calendar.component(.hour, from: start) * 60 + calendar.component(.minute, from: start) == startMinutes {
            return start
        }
        // Foundation can skip straight to tomorrow for a partial-hour gap
        // such as Australia/Lord_Howe. Use the transition itself in that case.
        if let jump = calendar.timeZone.nextDaylightSavingTimeTransition(after: midnight),
           calendar.isDate(jump, inSameDayAs: midnight) {
            return jump
        }
        return midnight
    }

    func dayStart(containing date: Date) -> Date {
        let start = boundary(on: date)
        return date < start ? previousDay(before: start) : start
    }

    private func previousDay(before start: Date) -> Date {
        boundary(on: calendar.startOfDay(for: start).addingTimeInterval(-1))
    }

    func nextDay(after start: Date) -> Date {
        boundary(on: calendar.dateInterval(of: .day, for: start)!.end)
    }

    /// Pass dayStart(containing: now) for the live month, so a 2 am feed on
    /// January 1 can still belong to December. Month navigation uses civil dates.
    func monthStart(containing day: Date) -> Date {
        calendar.dateInterval(of: .month, for: day)!.start
    }

    private func index(at date: Date, strictlyAfter: Bool = false) -> Int {
        var low = 0
        var high = sessions.count
        while low < high {
            let middle = low + (high - low) / 2
            let start = sessions[middle].start
            if start < date || (strictlyAfter && start == date) {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }

    func lastCompleted(at now: Date) -> Feed? {
        let upper = index(at: now, strictlyAfter: true)
        return sessions[..<upper].last(where: { $0.feed != nil })?.feed
    }

    private func indices(from start: Date, to end: Date, now: Date) -> Range<Int> {
        guard start <= now else { return 0..<0 }
        // A session on the boundary belongs to the new day. A session that
        // just started at 'now' is already eligible, including an active one.
        let upper = now < end ? index(at: now, strictlyAfter: true) : index(at: end)
        return index(at: start)..<upper
    }

    private func day(start: Date, end: Date, now: Date) -> FeedingDay {
        // Tracking begins with the earliest remaining eligible session.
        // Thereafter empty days still contribute to the monthly divisor.
        let tracked = sessions.first.map { $0.start <= now && $0.start < end } ?? false
        return FeedingDay(start: start, end: end, count: indices(from: start, to: end, now: now).count,
                          isTracked: tracked && start <= now, isFuture: start > now,
                          isCurrent: start <= now && now < end)
    }

    func summary(at now: Date) -> FeedingSummary {
        let start = dayStart(containing: now)
        var week = [day(start: start, end: nextDay(after: start), now: now)]
        var end = start
        for _ in 0..<6 {
            let prior = previousDay(before: end)
            week.append(day(start: prior, end: end, now: now))
            end = prior
        }
        // This window uses elapsed seconds, including across 23- or 25-hour days.
        let cutoff = now.addingTimeInterval(-Self.window)
        let rolling = index(at: now, strictlyAfter: true) - index(at: cutoff, strictlyAfter: true)
        return FeedingSummary(dayStart: start, rolling: rolling, week: week.reversed())
    }

    func month(containing date: Date, now: Date) -> FeedingMonth {
        let month = calendar.dateInterval(of: .month, for: date)!
        var start = boundary(on: month.start)
        var days: [FeedingDay] = []
        while start < month.end {
            let end = nextDay(after: start)
            days.append(day(start: start, end: end, now: now))
            start = end
        }
        return FeedingMonth(start: month.start, days: days)
    }

    func sessions(on day: FeedingDay, now: Date) -> [FeedingSession] {
        sessions[indices(from: day.start, to: day.end, now: now)].map { item in
            guard let active = item.active else { return item }
            return FeedingSession(id: item.id, start: item.start, feed: nil, active: active,
                                  duration: active.elapsed(at: now))
        }
    }

    func duration(on day: FeedingDay, now: Date) -> TimeInterval {
        sessions(on: day, now: now).reduce(0) { $0 + $1.duration }
    }

    /// The next point when counts, graph dates or the "since yesterday"
    /// label change. Callers schedule only these events between history edits.
    func nextTransition(after now: Date) -> Date {
        let nextMidnight = calendar.dateInterval(of: .day, for: now)!.end
        let boundary = boundary(on: now)
        var next = boundary > now ? boundary : nextMidnight
        let future = index(at: now, strictlyAfter: true)
        if future < sessions.count { next = min(next, sessions[future].start) }
        let oldest = index(at: now.addingTimeInterval(-Self.window), strictlyAfter: true)
        if oldest < future {
            next = min(next, sessions[oldest].start.addingTimeInterval(Self.window))
        }
        return next
    }

    /// Ordered, unique events in (now, end]. Widget providers add reminder
    /// transitions and apply their own timeline horizon and reload policy.
    func transitionDates(after now: Date, through end: Date) -> [Date] {
        guard end > now else { return [] }
        var events = Set<Date>()
        for offset in [0, Self.window] {
            let first = index(at: now.addingTimeInterval(-offset), strictlyAfter: true)
            let last = index(at: end.addingTimeInterval(-offset), strictlyAfter: true)
            for item in sessions[first..<last] { events.insert(item.start.addingTimeInterval(offset)) }
        }
        var date = calendar.startOfDay(for: now)
        while date <= end {
            if date > now { events.insert(date) }
            let start = boundary(on: date)
            if start > now && start <= end { events.insert(start) }
            date = calendar.dateInterval(of: .day, for: date)!.end
        }
        return events.sorted()
    }
}
