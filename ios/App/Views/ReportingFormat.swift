import SwiftUI

enum ReportingFormat {
    static func count(_ value: Int) -> String {
        value == 1 ? "1 feed" : "\(value.formatted()) feeds"
    }

    static func time(_ date: Date, calendar: Calendar) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    static func since(_ start: Date, now: Date, calendar: Calendar) -> String {
        let time = time(start, calendar: calendar)
        let zone = calendar.timeZone.secondsFromGMT(for: now) == TimeZone.current.secondsFromGMT(for: now)
            ? "" : " " + (calendar.timeZone.abbreviation(for: start) ?? calendar.timeZone.identifier)
        return calendar.isDate(start, inSameDayAs: now)
            ? "Since \(time)\(zone)" : "Since yesterday, \(time)\(zone)"
    }

    static func date(_ date: Date, calendar: Calendar, monthOnly: Bool = false) -> String {
        var style = monthOnly ? Date.FormatStyle().month(.wide).year()
            : Date.FormatStyle().weekday(.wide).month(.wide).day()
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }
}

/// Keep the count and its unit together, even when a caption takes two lines.
struct FeedMetric: View {
    let value: String
    var single = false
    let caption: String

    var body: some View {
        VStack(spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(.title, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                if value != "—" {
                    Text(single ? "feed" : "feeds").font(.subheadline.weight(.medium))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .foregroundStyle(Color.milkInk)
            Text(caption)
                .font(.subheadline)
                .foregroundStyle(Color.milkSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
