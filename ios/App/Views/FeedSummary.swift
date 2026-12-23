import SwiftUI
import UserNotifications

struct FeedSummary: View {
    @ObservedObject var model: TrackerModel
    let openTrends: () -> Void
    @State private var discardRevision: UUID?

    var body: some View {
        // The timeline only invalidates the text. Re-read the clock instead of
        // rounding an immediately completed feed down to the previous minute.
        let index = model.statistics
        let now = Date()
        let last = index.lastCompleted(at: now)
        VStack(alignment: .leading, spacing: 0) {
            TimelineView(.periodic(from: last?.start ?? now, by: 60)) { _ in
                status(last: last, now: Date())
            }
            frequency(index, now: now)
            TimelineView(.everyMinute) { _ in
                reminder(now: Date())
            }
        }
        .background(LinearGradient(
            colors: [.milkTint, .milkTint.opacity(0.65)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        ))
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: Color.milkInk.opacity(0.045), radius: 10, y: 3)
    }

    private func frequency(_ index: FeedingStatistics, now: Date) -> some View {
        let summary = index.summary(at: now)
        let since = ReportingFormat.since(summary.dayStart, now: now, calendar: index.calendar)
        return VStack(spacing: 0) {
            Divider()
            HStack(alignment: .top, spacing: 10) {
                metric(summary.today, caption: since, id: "today")
                Divider().padding(.vertical, 14)
                metric(summary.rolling, caption: "Last 24 hours", id: "rolling")
            }
            .fixedSize(horizontal: false, vertical: true)
            Divider()
            Button(action: openTrends) {
                HStack {
                    Label("View feeding trends", systemImage: "chart.bar.fill")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold()).accessibilityHidden(true)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.milkSage)
                .frame(minHeight: 46)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.trends")
        }
        .padding(.horizontal, 20)
    }

    private func metric(_ count: Int, caption: String, id: String) -> some View {
        Button(action: openTrends) {
            FeedMetric(value: count.formatted(), single: count == 1, caption: caption)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(caption)
        .accessibilityValue(ReportingFormat.count(count))
        .accessibilityHint("Opens Feeding Trends")
        .accessibilityIdentifier("home." + id)
    }

    @ViewBuilder
    private func status(last: Feed?, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if let active = model.state.active {
                activeStatus(active, now: now)
            } else if let last {
                Text("Last feed · \(last.lastSide.displayName)")
                    .font(.headline)
                    .accessibilityLabel("Last side used, \(last.lastSide.displayName)")
                Text(FeedFormat.sinceStart(last, now: now))
                    .font(.system(.largeTitle, design: .serif, weight: .medium))
                    .accessibilityLabel("Last feed started \(FeedFormat.sinceStart(last, now: now))")
                    .accessibilityIdentifier("summary.sinceStart")
                Text("Started at \(FeedFormat.time(last.start)) · \(FeedFormat.duration(last.duration)) feed")
                    .font(.subheadline)
            } else {
                Text("Ready to feed")
                    .font(.system(.largeTitle, design: .serif, weight: .medium))
                Text("Tap Left or Right to start the timer.")
                    .font(.body)
            }
        }
        .foregroundStyle(Color.milkInk)
        .padding(22)
        .frame(maxWidth: .infinity, minHeight: 144, alignment: .leading)
        .background(alignment: .bottomTrailing) {
            Sprig().frame(width: 105, height: 144).accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func activeStatus(_ active: ActiveFeed, now: Date) -> some View {
        HStack {
            Text(active.isPaused ? "Paused on the \(active.side.rawValue)" : "Feeding on the \(active.side.rawValue)")
                .font(.headline)
            Spacer()
            Button {
                discardRevision = active.revision
            } label: {
                Image(systemName: "trash")
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Discard active feed")
            .accessibilityIdentifier("feed.discard")
            .confirmationDialog("Discard this feed without saving?", isPresented: Binding(
                get: { discardRevision != nil }, set: { if !$0 { discardRevision = nil } }
            ), titleVisibility: .visible) {
                if let revision = discardRevision {
                    Button("Discard feed", role: .destructive) {
                        model.perform(.discard(revision))
                    }
                }
                Button("Keep feeding", role: .cancel) {}
            }
        }
        totalTimer(active)
            .font(.system(.largeTitle, design: .rounded, weight: .semibold))
            .monospacedDigit()
            .accessibilityLabel("Total feeding time")
            .accessibilityValue(totalTimer(active))
            .accessibilityIdentifier("summary.total")
        Text("Started at \(FeedFormat.time(active.start))")
            .font(.subheadline)
        if let pausedAt = active.pausedAt {
            Label("Paused at \(FeedFormat.time(pausedAt)) · Break excluded", systemImage: "pause.fill")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.milkSage)
        }
        if !active.segments.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 26) { sideTimers(active, now: now) }.fixedSize()
                VStack(alignment: .leading, spacing: 6) { sideTimers(active, now: now) }
            }
            .font(.subheadline.weight(.medium))
        }
        if model.state.settings.liveActivities && model.state.allowsActiveDetails &&
            FeedActivities.areEnabled && !FeedActivities.isVisible(for: active.id) {
            Button("Show Live Activity", systemImage: "waveform.path.ecg.rectangle") {
                model.enableLiveActivity()
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
            .accessibilityIdentifier("summary.showActivity")
        }
    }

    private func totalTimer(_ active: ActiveFeed) -> Text {
        if let paused = active.pausedAt { return Text(FeedFormat.timer(active.elapsed(at: paused))) }
        return timer(from: active.timerOrigin)
    }

    private func timer(from start: Date) -> Text {
        Text(timerInterval: start...max(start, .distantFuture), countsDown: false)
    }

    private func sideTimers(_ active: ActiveFeed, now: Date) -> some View {
        ForEach(Side.allCases, id: \.self) { side in
            HStack(spacing: 6) {
                Text(side.displayName)
                if side == active.side && !active.isPaused {
                    timer(from: active.timerStart(on: side))
                } else {
                    Text(FeedFormat.timer(active.duration(on: side, at: now)))
                }
            }
            .monospacedDigit()
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("summary.\(side.rawValue)")
        }
    }

    @ViewBuilder
    private func reminder(now: Date) -> some View {
        NavigationLink {
            SettingsView(model: model)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        reminderLabel
                        Spacer(minLength: 8)
                        reminderTime(now: now)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        reminderLabel
                        reminderTime(now: now)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let warning = reminderWarning {
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Color.milkRose)
                        .multilineTextAlignment(.leading)
                }
            }
            .font(.subheadline)
            .foregroundStyle(Color.milkInk)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .background(Color.milkSurface)
        }
        .accessibilityHint("Opens settings")
        .accessibilityIdentifier("home.reminder")
    }

    private var reminderLabel: some View {
        Label("Next reminder", systemImage: "bell")
    }

    private var reminderWarning: String? {
        guard model.state.settings.remindersEnabled else { return nil }
        if model.notificationAccess == .denied { return "Notifications are off in iPhone Settings." }
        if model.schedulingFailed { return "Couldn’t update the reminder. Check settings." }
        if !model.soundsAllowed { return "Notification sounds are off." }
        return nil
    }

    private func reminderTime(now: Date) -> some View {
        HStack(spacing: 6) {
            Text(reminderDescription(now: now)).fontWeight(.semibold)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .accessibilityHidden(true)
        }
    }

    private func reminderDescription(now: Date) -> String {
        guard model.state.settings.remindersEnabled else { return "Off" }
        guard model.state.active == nil else { return "After this feed" }
        guard model.statistics.lastCompleted(at: now) != nil else { return "After first feed" }
        guard let next = model.state.nextReminder(now: now) else { return "None scheduled" }
        return FeedFormat.reminder(next, now: now, shortToday: true)
    }
}

// A quiet, decorative leaf motif. Its mask keeps text legible when it wraps.
private struct Sprig: View {
    var body: some View {
        Canvas { context, _ in
            var stem = Path()
            stem.move(to: CGPoint(x: 96, y: 148))
            stem.addQuadCurve(to: CGPoint(x: 58, y: 42), control: CGPoint(x: 50, y: 98))
            context.stroke(stem, with: .color(.milkSage.opacity(0.25)), lineWidth: 1.5)
            context.fill(leaf(from: CGPoint(x: 58, y: 56), to: CGPoint(x: 92, y: 2)),
                         with: .color(.milkRose.opacity(0.26)))
            context.fill(leaf(from: CGPoint(x: 59, y: 86), to: CGPoint(x: 10, y: 28)),
                         with: .color(.milkSage.opacity(0.28)))
            context.fill(leaf(from: CGPoint(x: 66, y: 105), to: CGPoint(x: 113, y: 44)),
                         with: .color(.milkSage.opacity(0.21)))
            context.fill(leaf(from: CGPoint(x: 81, y: 132), to: CGPoint(x: 4, y: 91)),
                         with: .color(.milkSage.opacity(0.25)))
        }
        .mask(LinearGradient(colors: [.clear, .white], startPoint: .leading, endPoint: .trailing))
    }

    private func leaf(from base: CGPoint, to tip: CGPoint) -> Path {
        let dx = tip.x - base.x
        let dy = tip.y - base.y
        var path = Path()
        path.move(to: base)
        for sign: CGFloat in [1, -1] {
            path.addQuadCurve(to: sign > 0 ? tip : base, control: CGPoint(
                x: base.x + dx * 0.5 - sign * dy * 0.36,
                y: base.y + dy * 0.5 + sign * dx * 0.36
            ))
        }
        path.closeSubpath()
        return path
    }
}
