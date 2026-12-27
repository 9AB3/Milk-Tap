import SwiftUI

/// Nil follows the current feeding day across a midnight or new month.
struct TrendSelection: Equatable {
    private(set) var month: Date?
    private(set) var day: Date?

    func page(in index: FeedingStatistics, now: Date) -> FeedingMonth {
        let live = index.monthStart(containing: index.dayStart(containing: now))
        return index.month(containing: min(month ?? live, live), now: now)
    }

    func selected(in page: FeedingMonth) -> FeedingDay? {
        if let day, let exact = page.days.first(where: { $0.start == day && !$0.isFuture }) { return exact }
        return page.days.first(where: \.isCurrent) ?? page.days.last(where: { $0.count > 0 }) ?? page.days.last
    }

    mutating func move(_ amount: Int, in index: FeedingStatistics, now: Date) {
        let live = index.monthStart(containing: index.dayStart(containing: now))
        guard let target = index.calendar.date(byAdding: .month, value: amount, to: month ?? live),
              target <= live, index.calendar.component(.era, from: target) > 0 else { return }
        month = target == live ? nil : target
        day = nil
    }

    mutating func select(_ candidate: FeedingDay) {
        guard !candidate.isFuture else { return }
        day = candidate.isCurrent ? nil : candidate.start
    }
}

struct FeedingTrends: View {
    @ObservedObject var model: TrackerModel
    let edit: (Feed) -> Void
    @State private var selection = TrendSelection()
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let now = Date()
        let index = model.statistics
        let page = selection.page(in: index, now: now)
        let current = page.days.contains(where: \.isCurrent)
        let selected = selection.selected(in: page)
        ScrollView {
            VStack(spacing: 14) {
                live(index: index, now: now)
                monthHeader(index: index, page: page, current: current)
                VStack(spacing: 16) {
                    monthlyMetrics(page, current: current)
                    Divider()
                    if page.trackedDays == 0 {
                        emptyMonth(current: current)
                    } else if let selected {
                        MonthlyFeedChart(page: page, calendar: index.calendar, selected: selected) { day in
                            selection.select(day)
                        }
                        averageNote(page, current: current)
                    }
                }
                .padding(16)
                .background(Color.milkSurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                if let selected {
                    dayHeader(day: selected, page: page, calendar: index.calendar)
                    DayBreakdown(day: selected, sessions: index.sessions(on: selected, now: now),
                                 calendar: index.calendar, edit: edit)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        #if DEBUG && targetEnvironment(simulator)
        .defaultScrollAnchor(DemoHistory.scene == "breakdown" ? .bottom : .top)
        .onAppear {
            if DemoHistory.scene == "breakdown" {
                let last = index.summary(at: now).week.dropLast().last
                if let last {
                    if last.start < page.start { selection.move(-1, in: index, now: now) }
                    selection.select(last)
                }
            }
        }
        #endif
        .background(Color.milkBackground)
        .foregroundStyle(Color.milkInk)
        .navigationTitle("Feeding Trends")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !current {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Current") { selection = TrendSelection() }
                        .accessibilityLabel("Return to current month")
                        .accessibilityIdentifier("trends.current")
                }
            }
        }
        .onChange(of: model.state.binding) { selection = TrendSelection() }
        .onChange(of: index.calendar.timeZone) { selection = TrendSelection() }
    }

    private func live(index: FeedingStatistics, now: Date) -> some View {
        let summary = index.summary(at: now)
        return VStack(spacing: 10) {
            HStack {
                Label("Live counts", systemImage: "clock")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.milkPurple)
                Spacer()
                if let zone = model.state.reportingTimeZone {
                    Text(zone.identifier.replacingOccurrences(of: "_", with: " "))
                        .font(.caption).foregroundStyle(Color.milkSecondary)
                }
            }
            metricPair(
                FeedMetric(value: summary.today.formatted(), single: summary.today == 1,
                           caption: ReportingFormat.since(summary.dayStart, now: now, calendar: index.calendar)),
                FeedMetric(value: summary.rolling.formatted(), single: summary.rolling == 1,
                           caption: "Last 24 hours")
            )
        }
        .padding(16)
        .background(Color.milkButter, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func monthlyMetrics(_ page: FeedingMonth, current: Bool) -> some View {
        let average = page.average?.formatted(.number.precision(.fractionLength(1))) ?? "—"
        return metricPair(
            FeedMetric(value: page.total.formatted(), single: page.total == 1,
                       caption: current ? "Month to date" : "Monthly total"),
            FeedMetric(value: average, single: page.average == 1, caption: "Daily average")
        )
    }

    @ViewBuilder
    private func metricPair(_ first: FeedMetric, _ second: FeedMetric) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 12) {
                first
                Divider()
                second
            }
        } else {
            HStack(alignment: .top, spacing: 10) {
                first
                Divider()
                second
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func monthHeader(index: FeedingStatistics, page: FeedingMonth, current: Bool) -> some View {
        HStack(spacing: 6) {
            arrow("Previous month", id: "previous", back: true) { move(-1, index: index) }
            Text(ReportingFormat.date(page.start, calendar: index.calendar, monthOnly: true))
                .font(.system(.title2, design: .rounded, weight: .bold))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("trends.month")
            arrow("Next month", id: "next", back: false) { move(1, index: index) }
                .disabled(current).opacity(current ? 0.35 : 1)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 35).onEnded { value in
            let delta = value.translation
            if abs(delta.width) > abs(delta.height) * 1.5 {
                move(delta.width > 0 ? -1 : 1, index: index)
            }
        })
    }

    private func move(_ amount: Int, index: FeedingStatistics) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            selection.move(amount, in: index, now: Date())
        }
    }

    private func averageNote(_ page: FeedingMonth, current: Bool) -> some View {
        let days = page.trackedDays == 1 ? "1 tracked day" : "\(page.trackedDays) tracked days"
        return DisclosureGroup {
            Text("The month’s total is divided by the number of tracked days in this month. We start with the first recorded feed and include days with no feeds. Future days are excluded." +
                 (current ? " The current feeding day counts even while it’s in progress." : ""))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
                .fixedSize(horizontal: false, vertical: true)
        } label: {
            HStack(spacing: 7) {
                Rectangle().stroke(style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                    .frame(width: 18, height: 0)
                Text("Average over \(days)")
            }
        }
        .font(.footnote)
        .foregroundStyle(Color.milkSecondary)
        .accessibilityIdentifier("trends.averageExplanation")
    }

    private func emptyMonth(current: Bool) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.bar").font(.title2).foregroundStyle(Color.milkPurple)
            Text(current ? "No feeds yet" : "Before tracking began").font(.headline)
                .accessibilityIdentifier("trends.empty")
            Text(current ? "Start a feed or add one from History to see the daily pattern."
                         : "No recorded feeds are available for this month.")
                .font(.subheadline)
                .foregroundStyle(Color.milkSecondary)
        }
        .multilineTextAlignment(.center)
        .padding(.vertical, 14)
    }

    private func dayHeader(day: FeedingDay, page: FeedingMonth, calendar: Calendar) -> some View {
        let previous = page.days.last { $0.start < day.start }
        let next = page.days.first { $0.start > day.start && !$0.isFuture }
        return HStack(spacing: 4) {
            arrow("Previous day", id: "previousDay", back: true) {
                if let previous { selection.select(previous) }
            }
            .disabled(previous == nil).opacity(previous == nil ? 0.35 : 1)
            VStack(spacing: 5) {
                Text(ReportingFormat.date(day.start, calendar: calendar))
                    .font(.system(.title3, design: .rounded, weight: .bold))
                    .accessibilityIdentifier("trends.day")
                    .accessibilityAddTraits(.isHeader)
                Text("\(ReportingFormat.time(day.start, calendar: calendar)) – \(ReportingFormat.time(day.end, calendar: calendar)) next day")
                    .font(.footnote)
                    .foregroundStyle(Color.milkSecondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            arrow("Next day", id: "nextDay", back: false) {
                if let next { selection.select(next) }
            }
            .disabled(next == nil).opacity(next == nil ? 0.35 : 1)
        }
        .padding(.top, 4)
    }

    private func arrow(_ name: String, id: String, back: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: back ? "chevron.backward" : "chevron.forward")
                .font(.callout.bold())
                .foregroundStyle(Color.milkPurple)
                .frame(width: 44, height: 44)
                .background(Color.milkSurface, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityIdentifier("trends." + id)
    }
}
