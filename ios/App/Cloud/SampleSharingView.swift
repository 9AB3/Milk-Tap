import SwiftUI

/// A separate test surface with a closed set of generated actions. It never
/// presents the personal editor, Files picker or notification permission flow.
struct SampleSharingView: View {
    @ObservedObject var model: TrackerModel
    @ObservedObject var cloud: CloudCoordinator
    @State private var discard: UUID?
    @State private var deleting: UUID?
    @State private var restoring: UUID?
    private var state: TrackerState { model.state }

    var body: some View {
        Group {
            if state.isSample && model.readable {
                Form {
                    exercise
                    history
                    Section("Sharing") {
                        SyncStatus(model: model, cloud: cloud)
                        SyncRows(model: model, cloud: cloud)
                    }
                    .listRowBackground(Color.milkSurface)
                    visibility
                    preview
                }
                .scrollContentBackground(.hidden)
                .background(Color.milkBackground)
                .safeAreaInset(edge: .bottom) { commands }
            } else {
                ContentUnavailableView("Sample history unavailable", systemImage: "lock",
                                       description: Text("Unlock this iPhone and reopen the sample tracker."))
            }
        }
        .navigationTitle("Sample tracker")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Sample tracker", isPresented: Binding(
            get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var exercise: some View {
        Section {
            VStack(alignment: .leading, spacing: 9) {
                Label("Generated samples only", systemImage: "testtube.2")
                    .font(.subheadline.weight(.semibold))
                if let timer = state.active, let start = state.sampleTimerStart {
                    Text("Feeding on the \(timer.side.rawValue)").font(.headline)
                        .accessibilityIdentifier("sample.side")
                    Text(timerInterval: start...max(start, .distantFuture), countsDown: false)
                        .font(.system(.largeTitle, design: .rounded, weight: .semibold)).monospacedDigit()
                    Text("Started at \(SampleClock.format(timer.start)) · Step at \(SampleClock.format(timer.sideStart))")
                        .font(.subheadline)
                    Button("Discard sample", role: .destructive) { discard = timer.revision }
                        .buttonStyle(.borderless)
                        .confirmationDialog("Discard this test timer?", isPresented: Binding(
                            get: { discard != nil }, set: { if !$0 { discard = nil } }
                        ), titleVisibility: .visible) {
                            if let discard {
                                Button("Discard sample", role: .destructive) { model.perform(.discard(discard)) }
                            }
                        }
                } else if let last = state.feeds.first {
                    Text("Last sample · \(last.lastSide.displayName)").font(.headline)
                    Text(FeedFormat.sinceStart(last, now: state.sampleNow))
                        .font(.system(.title, design: .serif, weight: .medium))
                        .accessibilityIdentifier("sample.elapsed")
                    Text("Sample clock \(SampleClock.format(state.sampleNow)) · Started \(SampleClock.format(last.start))")
                        .font(.subheadline)
                } else {
                    Text("Try a handover").font(.system(.title, design: .serif, weight: .medium))
                }
                Text("Each example starts at 02:00. Switch adds 10 minutes and Stop adds 15. The timer ticks between steps. These are simulated times.")
                    .font(.footnote).foregroundStyle(Color.milkSecondary)
                if state.binding == nil {
                    Text("Local practice only. Connect in Partner Sharing to try both phones.")
                        .font(.footnote.bold())
                } else if !state.syncEnabled || !state.pendingChanges.isEmpty || cloud.issue != nil {
                    Text(!state.syncEnabled ? "Sharing paused" : "Waiting for sync")
                        .font(.footnote.bold())
                }
            }
            .padding(.vertical, 6)
            .foregroundStyle(Color.milkInk)
        }
        .listRowBackground(Color.milkTint)
    }

    private var history: some View {
        Section("Sample history") {
            if state.feeds.isEmpty { Text("No completed samples").foregroundStyle(Color.milkSecondary) }
            SyncNotice(model: model)
            ForEach(state.feeds) { feed in
                DisclosureGroup {
                    Button("Swap example sides") { model.editSample(feed.id) }
                    Button("Delete sample", role: .destructive) { deleting = feed.id }
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Sample \((SampleClock.day(of: feed.id) ?? 0) + 1) · \(FeedFormat.duration(feed.duration))")
                            .font(.headline)
                        Text("\(SampleClock.format(feed.start))–\(SampleClock.format(feed.end)) · Last \(feed.lastSide.rawValue)")
                        Text("Left \(FeedFormat.duration(feed.duration(on: .left))) · Right \(FeedFormat.duration(feed.duration(on: .right)))")
                    }
                    .font(.footnote)
                    .foregroundStyle(Color.milkInk)
                }
                .accessibilityIdentifier("sample.record")
            }
            if !state.deletedSampleIDs.isEmpty {
                DisclosureGroup("Deleted examples") {
                    ForEach(state.deletedSampleIDs, id: \.self) { id in
                        Button("Restore sample \((SampleClock.day(of: id) ?? 0) + 1)") { restoring = id }
                    }
                }
            }
        }
        .listRowBackground(Color.milkSurface)
        .confirmationDialog("Delete this sample on connected phones?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible) {
            if let deleting {
                Button("Delete sample", role: .destructive) { model.perform(.delete(deleting)) }
            }
        }
        .confirmationDialog("Restore this sample to the current test history?", isPresented: Binding(
            get: { restoring != nil }, set: { if !$0 { restoring = nil } }
        ), titleVisibility: .visible) {
            if let restoring { Button("Restore sample") { model.editSample(restoring, restore: true) } }
        }
        .onChange(of: state.contentRevision) {
            deleting = nil
            restoring = nil
            discard = nil
        }
    }

    private var visibility: some View {
        Section {
            Toggle("Allow sample widget", isOn: Binding(
                get: { state.allowsWidgetDetails }, set: { model.choosePrivacy($0) }
            ))
            .disabled(state.binding == nil)
            .accessibilityIdentifier("sample.widget")
            if state.binding != nil && state.allowsWidgetDetails {
                Toggle("Sample Live Activities", isOn: preference(\.liveActivities))
                if state.settings.liveActivities, let active = state.active {
                    if !SampleActivities.areEnabled {
                        Text("Allow Live Activities in iPhone Settings to show this test timer.")
                    } else if !SampleActivities.isVisible(for: active.id) {
                        Button("Show Sample Live Activity") { model.enableLiveActivity() }
                    }
                }
            }
        } header: {
            Text("Test on this Lock Screen")
        } footer: {
            Text("After connecting, allow sample details here. Add Milk Tap — Sample below the clock. Anyone nearby may see these examples. Your personal widgets stay separate.")
        }
        .listRowBackground(Color.milkSurface)
    }

    private func preference<T>(_ key: WritableKeyPath<Preferences, T>) -> Binding<T> {
        Binding(get: { state.settings[keyPath: key] }, set: { value in
            var copy = state.settings
            copy[keyPath: key] = value
            model.perform(.settings(copy))
        })
    }

    private var preview: some View {
        Section {
            Toggle("Preview a reminder", isOn: preference(\.remindersEnabled))
            if state.settings.remindersEnabled {
                let hours = state.settings.intervalMinutes / 60
                Stepper(hours == 1 ? "Every hour" : "Every \(hours) hours",
                        value: preference(\.intervalMinutes), in: 60...1440, step: 60)
                Picker("Count from", selection: preference(\.anchor)) {
                    Text("Feed start").tag(ReminderAnchor.start)
                    Text("Feed end").tag(ReminderAnchor.end)
                }
                LabeledContent("Sample reminder", value: state.sampleReminder.map(SampleClock.format) ?? "None")
            }
        } header: {
            Text("Reminder preview")
        } footer: {
            Text("This preview uses the sample clock. It won’t send alerts or change your personal reminders.")
        }
        .listRowBackground(Color.milkSurface)
    }

    private var commands: some View {
        HStack(spacing: 12) {
            if let timer = state.active {
                action("Switch", id: "switch", command: .switchSide(timer.revision), tint: .milkSage)
                action("Stop", id: "stop", command: .stop(timer.revision), tint: .milkRose)
            } else {
                action("Left", id: "left", command: .start(.left), tint: .milkSage)
                action("Right", id: "right", command: .start(.right), tint: .milkRose)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(Color.milkBackground)
    }

    private func action(_ title: String, id: String, command: TrackerAction, tint: Color) -> some View {
        Button { model.perform(command) } label: {
            Text(title).font(.headline).foregroundStyle(Color.milkBackground)
                .frame(maxWidth: .infinity, minHeight: 58)
                .background(tint, in: RoundedRectangle(cornerRadius: 22))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Updates the generated sample only")
        .accessibilityIdentifier("sample." + id)
    }
}
