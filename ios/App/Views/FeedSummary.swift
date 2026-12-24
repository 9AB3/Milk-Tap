import SwiftUI
import UserNotifications

struct FeedSummary: View {
    @ObservedObject var model: TrackerModel
    let openTrends: () -> Void
    @State private var discardRevision: UUID?
    @Environment(\.dynamicTypeSize) private var typeSize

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
        .background(Color.milkSurface)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(Color.milkInk.opacity(0.12), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private func frequency(_ index: FeedingStatistics, now: Date) -> some View {
        let summary = index.summary(at: now)
        let since = ReportingFormat.since(summary.dayStart, now: now, calendar: index.calendar)
        return VStack(spacing: 0) {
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
                .foregroundStyle(Color.milkPurple)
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
            } else {
                HStack(spacing: 4) {
                    VStack(alignment: .leading, spacing: 7) {
                        idleStatus(last: last, now: now)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // Keep the full width for larger text and never overlay the timer.
                    if typeSize <= .large {
                        MilkDrop(size: 76)
                    }
                }
                if let last {
                    Text("Started at \(FeedFormat.time(last.start)) · \(FeedFormat.duration(last.duration)) feed")
                        .font(.subheadline)
                        .foregroundStyle(Color.milkSecondary)
                } else {
                    Text("Tap Left or Right to start the timer.")
                        .font(.body)
                }
            }
        }
        .foregroundStyle(Color.milkInk)
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 144, alignment: .leading)
        .background(model.state.active?.isPaused == true ? Color.milkBlush : .milkButter)
    }

    @ViewBuilder
    private func idleStatus(last: Feed?, now: Date) -> some View {
        if let last {
            Text("Last feed · \(last.lastSide.displayName)")
                .font(.subheadline.bold())
                .foregroundStyle(last.lastSide == .left ? Color.milkPurple : .milkBerry)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Color.milkSurface, in: Capsule())
                .accessibilityLabel("Last side used, \(last.lastSide.displayName)")
            Text(FeedFormat.sinceStart(last, now: now))
                .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                .monospacedDigit()
                .accessibilityLabel("Last feed started \(FeedFormat.sinceStart(last, now: now))")
                .accessibilityIdentifier("summary.sinceStart")
        } else {
            Text("Ready to feed")
                .font(.system(.title, design: .rounded, weight: .heavy))
        }
    }

    @ViewBuilder
    private func activeStatus(_ active: ActiveFeed, now: Date) -> some View {
        HStack {
            if !active.isPaused {
                Circle().fill(Color.milkCoral)
                    .frame(width: 10, height: 10)
                    .accessibilityHidden(true)
            }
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
            .font(.system(.largeTitle, design: .rounded, weight: .heavy))
            .monospacedDigit()
            .accessibilityLabel("Total feeding time")
            .accessibilityValue(totalTimer(active))
            .accessibilityIdentifier("summary.total")
        Text("Started at \(FeedFormat.time(active.start))")
            .font(.subheadline)
        if let pausedAt = active.pausedAt {
            Label("Paused at \(FeedFormat.time(pausedAt)) · Break excluded", systemImage: "pause.fill")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.milkPurple)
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
                        .foregroundStyle(Color.milkBerry)
                        .multilineTextAlignment(.leading)
                }
            }
            .font(.subheadline)
            .foregroundStyle(Color.milkInk)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .background(Color.milkTint)
        }
        .accessibilityHint("Opens settings")
        .accessibilityIdentifier("home.reminder")
    }

    private var reminderLabel: some View {
        Label("Next reminder", systemImage: "bell.fill")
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
