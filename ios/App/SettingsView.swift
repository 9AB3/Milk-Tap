import SwiftUI
import UserNotifications

struct SettingsView: View {
    @ObservedObject var model: TrackerModel
    @State private var requestingPermission = false
    @Environment(\.openURL) private var openURL

    private var settings: Preferences { model.state.settings }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(
                    get: { settings.remindersEnabled },
                    set: { enabled in
                        requestingPermission = true
                        Task {
                            await model.setReminders(enabled)
                            requestingPermission = false
                        }
                    }
                )) {
                    Label("Remind me on this iPhone", systemImage: "bell")
                }
                .accessibilityIdentifier("settings.reminders")
                .disabled(requestingPermission)
                if settings.remindersEnabled {
                    interval
                    Picker("Count from", selection: preference(\.anchor)) {
                        Text("Feed start").tag(ReminderAnchor.start)
                        Text("Feed end").tag(ReminderAnchor.end)
                    }
                    Text("Counting from the first start keeps the same interval even when you switch sides.")
                        .font(.footnote)
                        .foregroundStyle(Color.milkSecondary)
                    reminderStatus
                }
            } header: {
                Text("Feeding reminder")
            } footer: {
                Text("Choose your own interval. Milk Tap schedules one alert with sound after a feed. Starting a new feed cancels it. Focus, Silent Mode and your notification settings can silence or delay it.")
            }
            .listRowBackground(Color.milkSurface)

            Section {
                Toggle(isOn: preference(\.showLastOnWidget)) {
                    Label("Show last feed", systemImage: "eye")
                }
                .accessibilityIdentifier("settings.lastFeed")
                NavigationLink {
                    WidgetGuide()
                } label: {
                    Label("Add the widget", systemImage: "rectangle.dashed.badge.record")
                }
                .accessibilityIdentifier("settings.widgetGuide")
            } header: {
                Text("Lock Screen")
            } footer: {
                Text("When enabled, the widget shows the last side and how long ago the feed ended. The current side and timer appear during a feed. iOS may hide details until you unlock.")
            }
            .listRowBackground(Color.milkSurface)

            Section {
                NavigationLink {
                    AccountView(cloud: model.cloud)
                } label: {
                    Label("Account and backup", systemImage: "person.crop.circle")
                }
                .accessibilityIdentifier("settings.account")
                NavigationLink {
                    PrivacyNotice()
                } label: {
                    Label("Privacy", systemImage: "hand.raised")
                }
            } footer: {
                Text("Your history stays on this iPhone until you choose to sign in and sync. Reminder and widget preferences stay on each device.")
            }
            .listRowBackground(Color.milkSurface)
        }
        .scrollContentBackground(.hidden)
        .background(Color.milkBackground)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.refreshPermissions() }
    }

    private func preference<T>(_ key: WritableKeyPath<Preferences, T>) -> Binding<T> {
        Binding(get: { settings[keyPath: key] }, set: { value in
            var updated = settings
            updated[keyPath: key] = value
            model.perform(.settings(updated))
        })
    }

    private var interval: some View {
        let minutes = settings.intervalMinutes
        let hoursBinding = Binding<Int>(get: { minutes / 60 }, set: { hours in
            var updated = settings
            updated.intervalMinutes = min(1440, max(1, hours * 60 + minutes % 60))
            model.perform(.settings(updated))
        })
        let minutesBinding = Binding<Int>(get: { minutes % 60 }, set: { value in
            var updated = settings
            updated.intervalMinutes = (minutes / 60) * 60 + value
            model.perform(.settings(updated))
        })
        return Group {
            Picker("Hours", selection: hoursBinding) {
                ForEach(0...24, id: \.self) { Text("\($0) hr").tag($0) }
            }
            if minutes < 1440 {
                Picker("Minutes", selection: minutesBinding) {
                    ForEach((minutes < 60 ? 1 : 0)..<60, id: \.self) { Text("\($0) min").tag($0) }
                }
            }
        }
    }

    @ViewBuilder private var reminderStatus: some View {
        if model.notificationAccess == .denied || !model.soundsAllowed {
            Button {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                    openURL(url)
                }
            } label: {
                Label("Enable notifications and sound in Settings", systemImage: "speaker.slash")
            }
        } else if model.schedulingFailed {
            Button("Retry reminder") { model.activate() }
        } else {
            TimelineView(.everyMinute) { context in
                if let next = model.state.nextReminder(now: context.date) {
                    LabeledContent("Next reminder", value: next.notificationInstant.formatted(date: .abbreviated, time: .standard))
                } else if model.state.active != nil || model.state.feeds.isEmpty {
                    Text("Your next reminder will be scheduled when you finish feeding.")
                } else {
                    Text("The interval has passed. No reminder is scheduled.")
                }
            }
            .font(.callout)
        }
    }
}

private struct WidgetGuide: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Image(systemName: "lock.iphone").font(.largeTitle)
                    .foregroundStyle(Color.milkSage).accessibilityHidden(true)
                Text("One tap to start.\nOne tap to finish.")
                    .font(.system(.title, design: .serif, weight: .medium))
                step("1", "Touch and hold the Lock Screen. Unlock if asked, then choose Customize and Lock Screen.")
                step("2", "Tap the widget area below the clock. Choose Milk Tap and add the rectangular widget. Make space first if needed.")
                step("3", "Close the widget picker and tap Done. Keep this Lock Screen selected between feeds.")
                step("4", "Tap Left or Right to start. Switch keeps the same feed going. Stop saves it to your history.")
                Label {
                    Text("Apple requires authentication for widget buttons. Unlock when prompted. You can leave the app closed.")
                } icon: {
                    Image(systemName: "lock")
                }
                .font(.callout)
                .padding(18)
                .background(Color.milkTint, in: RoundedRectangle(cornerRadius: 20))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
            .foregroundStyle(Color.milkInk)
        }
        .background(Color.milkBackground)
        .navigationTitle("Lock Screen widget")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ number: String, _ title: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(number)
                .font(.headline.monospacedDigit())
                .foregroundStyle(Color.milkSage)
                .frame(minWidth: 32, minHeight: 32)
                .background(Color.milkTint, in: Circle())
            Text(title).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PrivacyNotice: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                section("On your iPhone", "The app and its widget share a protected file containing your feeds and settings. This history is excluded from device backups. If you delete the app without syncing first, your history may be lost.")
                section("On the Lock Screen", "The widget shows the current side and timer. Last feed details are off by default. Reminders are scheduled on this iPhone. You can change what appears in Milk Tap and in iPhone Settings.")
                section("Optional backup", "When you sign in, Apple verifies your identity. Milk Tap uses an account identifier to sync the sides, times and durations of completed feeds through a service hosted on Render. No name or email address is requested. Records are encrypted in transit and in storage. The service can read the records to sync them.")
                section("Your choices", "Sign out to pause backup on this iPhone. Delete a feed to remove it from synced history. A deletion marker prevents old copies from returning. Use Account and backup to delete your account and cloud records, or to erase a signed-out local copy. Other devices may keep local copies. Database backups may retain deleted data until they expire.")
                section("No tracking", "Milk Tap does not use advertising or analytics trackers.")
                if let address = Bundle.main.object(forInfoDictionaryKey: "MilkTapPrivacyURL") as? String,
                   let url = URL(string: address), url.scheme == "https", url.host != nil {
                    Link("Privacy policy and contact details", destination: url)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .background(Color.milkBackground)
        .navigationTitle("Privacy")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func section(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(.title3, design: .serif, weight: .semibold))
                .foregroundStyle(Color.milkInk)
                .accessibilityAddTraits(.isHeader)
            Text(body).foregroundStyle(Color.milkSecondary)
        }
    }
}
