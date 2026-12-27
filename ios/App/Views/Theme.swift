import SwiftUI

extension Side {
    var displayName: String { self == .left ? "Left" : "Right" }
}

enum FeedFormat {
    static func sinceStart(_ feed: Feed, now: Date) -> String {
        let elapsed = Int(feed.elapsed(sinceStartAt: now))
        if elapsed < 60 { return "Less than a minute ago" }
        let rounded = Duration.seconds(elapsed / 60 * 60)
        let value = rounded.formatted(.units(
            allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 2
        ))
        return "\(value) ago"
    }

    static func timer(_ seconds: TimeInterval) -> String {
        let interval = Duration.seconds(max(0, Int(seconds)))
        return interval.formatted(.time(pattern: seconds >= 3_600
            ? .hourMinuteSecond : .minuteSecond(padMinuteToLength: 2)))
    }

    static func reminder(_ due: Date, now: Date, shortToday: Bool = false) -> String {
        let calendar = Calendar.current
        let date = due.notificationInstant
        if calendar.isDate(date, inSameDayAs: now) {
            return shortToday ? time(date) : "Today at \(time(date))"
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow at \(time(date))"
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    static func duration(_ seconds: TimeInterval, spoken: Bool = false) -> String {
        if seconds < 1 { return spoken ? "less than a second" : "<1 sec" }
        return Duration.seconds(Int(seconds)).formatted(.units(
            allowed: [.hours, .minutes, .seconds],
            width: spoken ? .wide : .abbreviated,
            maximumUnitCount: 2
        ))
    }

    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    static func day(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}
