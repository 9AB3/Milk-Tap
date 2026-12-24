import Charts
import SwiftUI

struct MonthlyFeedChart: View {
    let page: FeedingMonth
    let calendar: Calendar
    let selected: FeedingDay
    let select: (FeedingDay) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private func number(_ day: FeedingDay) -> Double {
        Double(calendar.component(.day, from: day.start))
    }

    private var maximum: Int {
        let peak = page.days.map(\.count).max() ?? 0
        return max(4, ((peak + 3) / 4) * 4)
    }

    private var selection: Binding<Double?> {
        Binding(get: { number(selected) }, set: { value in
            // Ignore the nil when the gesture ends. Keep the last date
            // selected for reading, including empty days but never the future.
            guard let value, value.isFinite,
                  let day = page.days.first(where: { number($0) == value.rounded() }),
                  !day.isFuture, day != selected else { return }
            select(day)
        })
    }

    var body: some View {
        let top = maximum
        let last = page.days.last.map(number) ?? 31
        let yTicks = stride(from: 0, through: top, by: top / 4).map { Double($0) }
        let xTicks: [Double] = typeSize.isAccessibilitySize ? [1, 15, last] : [1, 7, 14, 21, last]
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    title
                    Spacer()
                    legend
                }
                .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading) {
                    title
                    legend
                }
            }
            Chart {
                RectangleMark(xStart: .value("From", number(selected) - 0.48),
                              xEnd: .value("To", number(selected) + 0.48),
                              yStart: .value("Baseline", 0.0), yEnd: .value("Top", Double(top)))
                    .foregroundStyle(Color.milkInk.opacity(0.12))
                    .accessibilityHidden(true)
                ForEach(page.days.filter(\.isTracked)) { day in
                    bar(day)
                }
                if let average = page.average {
                    RuleMark(y: .value("Daily average", average))
                        .lineStyle(StrokeStyle(lineWidth: 1.4, dash: [4, 4]))
                        .foregroundStyle(Color.milkInk.opacity(0.72))
                        .accessibilityLabel("Daily average")
                        .accessibilityValue(average.formatted(.number.precision(.fractionLength(1))))
                }
            }
            // Leave a full day of room at each end for two-digit tick labels.
            .chartXScale(domain: 0.0...(last + 1))
            .chartYScale(domain: 0.0...Double(top))
            .chartXAxis {
                AxisMarks(values: xTicks) { value in
                    AxisValueLabel(centered: false, anchor: .top) {
                        if let day = value.as(Double.self) { Text(Int(day).formatted()).fixedSize() }
                    }
                    .foregroundStyle(Color.milkSecondary)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: yTicks) { value in
                    AxisGridLine().foregroundStyle(Color.milkSecondary.opacity(0.14))
                    AxisValueLabel {
                        if let count = value.as(Double.self) { Text(Int(count).formatted()) }
                    }
                    .foregroundStyle(Color.milkSecondary)
                }
            }
            .chartXSelection(value: selection)
            .chartGesture { proxy in
                DragGesture(minimumDistance: 0).onChanged { value in
                    proxy.selectXValue(at: value.location.x)
                }
            }
            .frame(height: typeSize.isAccessibilitySize ? 230 : 172)
            .accessibilityIdentifier("trends.chart")
            if let first = page.days.first(where: \.isTracked), number(first) > 1 {
                Text("Tracking began on \(ReportingFormat.date(first.start, calendar: calendar)).")
                    .font(.footnote).foregroundStyle(Color.milkSecondary)
            }
        }
    }

    private var title: some View {
        Text("Daily feeds").font(.headline).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var legend: some View {
        if page.days.contains(where: \.isCurrent) {
            Label {
                Text("Current day so far")
            } icon: {
                Image(systemName: "drop.fill").accessibilityHidden(true)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(Color.milkBerry)
        }
    }

    @ChartContentBuilder
    private func bar(_ day: FeedingDay) -> some ChartContent {
        let color: Color = day.isCurrent ? .milkBerry : day == selected ? .milkInk : .milkPurple
        let label = ReportingFormat.date(day.start, calendar: calendar)
        let value = ReportingFormat.count(day.count) + (day.isCurrent ? " so far" : "")
        if day.count > 0 {
            // A continuous numeric scale has no categorical bands. Express
            // each bar's width in days so sparse and dense months both render.
            RectangleMark(xStart: .value("From", number(day) - 0.36),
                          xEnd: .value("To", number(day) + 0.36),
                          yStart: .value("Baseline", 0.0), yEnd: .value("Feeds", Double(day.count)))
                .cornerRadius(4)
                .foregroundStyle(color)
                .accessibilityLabel(label)
                .accessibilityValue(value)
        } else {
            PointMark(x: .value("Feeding day", number(day)), y: .value("Feeds", 0.0))
                .symbolSize(17)
                .foregroundStyle(color)
                .accessibilityLabel(label)
                .accessibilityValue(value)
        }
    }
}
