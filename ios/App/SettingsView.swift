import SwiftUI
import UserNotifications

struct SettingsView: View {
    @ObservedObject var model: TrackerModel
    @State private var requestingPermission = false
    @Environment(\.openURL) private var openURL

    private var settings: Preferences { model.state.settings }

    var body: some View {
        Form {
            FeedingPreferences(model: model, cloud: model.cloud)
            reminderSection
            lockScreenSection
            PartnerSection(model: model)
            dataSection
            Section("Privacy") {
                NavigationLink {
                    PrivacyNotice()
                } label: {
                    Label("Privacy and data management", systemImage: "hand.raised")
                }
                .accessibilityIdentifier("settings.privacy")
            }
            .listRowBackground(Color.milkSurface)
        }
        .scrollContentBackground(.hidden)
        .background(Color.milkBackground)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(ExistingShareReview(cloud: model.cloud))
        .task { await model.refreshPermissions() }
    }

    private var reminderSection: some View {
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
                .accessibilityIdentifier("settings.anchor")
                Text(settings.anchor == .start
                     ? "Your reminder is calculated from when you first started feeding, including any side changes."
                     : "Your reminder is calculated from when you finish feeding.")
                    .font(.footnote)
                    .foregroundStyle(Color.milkSecondary)
                reminderStatus
            }
        } header: {
            Text("Feeding reminders")
        } footer: {
            Text("Starting a feed cancels the previous alert. Focus, Silent Mode and notification settings may silence the sound.")
            if model.state.binding != nil {
                Text("Each phone controls its own reminders. Offline, an earlier alert may still sound before your partner’s latest changes arrive.")
            }
        }
        .listRowBackground(Color.milkSurface)
    }

    private var lockScreenSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { model.state.allowsWidgetDetails },
                set: { model.choosePrivacy($0) }
            )) {
                Label("Show last feed", systemImage: "eye")
            }
            .accessibilityIdentifier("settings.lastFeed")
            if model.state.allowsActiveDetails {
                Toggle(isOn: preference(\.liveActivities)) {
                    Label("Live Activities", systemImage: "rectangle.inset.filled")
                }
                .accessibilityIdentifier("settings.liveActivities")
                if settings.liveActivities && !FeedActivities.areEnabled {
                    Button("Allow Live Activities in iPhone Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            }
            NavigationLink {
                WidgetGuide()
            } label: {
                Label("Widget setup", systemImage: "rectangle.dashed.badge.record")
            }
            .accessibilityIdentifier("settings.widgetGuide")
            if #available(iOS 18, *) {
                NavigationLink {
                    ControlGuide()
                } label: {
                    Label("Control Centre setup", systemImage: "switch.2")
                }
                .accessibilityIdentifier("settings.controlGuide")
            }
        } header: {
            Text("Lock Screen")
        } footer: {
            if model.state.requiresActivePrivacy {
                Text("Show last feed allows shared timers, sides, durations, feeding counts, trends and controls on your widgets and Lock Screen. Anyone nearby may see them. Keep it off to hide details on this phone.")
            } else {
                Text("Anyone nearby may see the last side, elapsed time, counts and trends. During a feed, the widget shows the current side and timer.")
            }
        }
        .listRowBackground(Color.milkSurface)
    }

    private var dataSection: some View {
        Section {
            CloudDataRows(model: model)
            NavigationLink {
                ArchiveTransfer(model: model, mode: .export)
            } label: {
                Label("Export Feeding History", systemImage: "square.and.arrow.up")
            }
            .accessibilityIdentifier("settings.export")
            .disabled(model.state.feeds.isEmpty)
            NavigationLink {
                ArchiveTransfer(model: model, mode: .restore)
            } label: {
                Label("Import Feeding History", systemImage: "square.and.arrow.down")
            }
            .accessibilityIdentifier("settings.import")
        } header: {
            Text("iCloud and data")
        } footer: {
            Text(SharedTracker.isCloudLab
                 ? "An export includes completed fictional feeds. Only import fictional data here."
                 : "Exports are separate encrypted copies of completed feeds. Imported feeds can sync when you enable iCloud.")
        }
        .listRowBackground(Color.milkSurface)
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
            TimelineView(.everyMinute) { _ in
                let now = Date()
                if let next = model.state.nextReminder(now: now) {
                    LabeledContent("Next reminder", value: FeedFormat.reminder(next, now: now))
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

struct PrivacyNotice: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                section("On your iPhone", "Milk Tap and its widgets share a protected local file. Device backups exclude this file. Export your history before deleting the app or changing phones.")
                section("On the Lock Screen", "Widgets can show counts and trends. Widgets and Live Activities can show sides and timers to people nearby. Change Show last feed and Live Activities in Milk Tap. You can also remove the widgets and control notifications on this iPhone.")
                if SharedTracker.isCloudLab {
                    section("Fictional data only", "This development build uses a separate history to test optional iCloud sync and partner invitations. Only use fictional feeds. Never import real history here.")
                    section("Partner access", "With your permission, your partner can see and change feeds and active timers. Deletions sync too. Removing a partner stops future access once detected. Copies they already exported remain outside Milk Tap.")
                } else {
                    section("Optional iCloud sync", "Feeds stay on this iPhone unless you enable sync or join a partner. Sync stores your feeding times, breast sides, breaks, durations, active timer, changes and deletion markers in a private iCloud history. iCloud also stores the feeding day start and reporting time zone. Counts and graphs are calculated on your iPhone. Turning off sync leaves existing copies in iCloud.")
                    section("Partner access", "Apple looks up your partner’s Apple Account to restrict the invitation. Both of you can read, edit, export and delete previous and future shared feeds. Both partners can change the shared feeding day start. Each iPhone keeps its own notification and display preferences.")
                    section("Joining and leaving", "Keep your original log separate or add copies of completed feeds. When sharing ends the owner keeps the shared history. Your original history returns when your phone learns you’ve left. Unsent changes are set aside for an authorised rejoin.")
                    section("End access", "Use Manage Sharing to remove your partner or leave. Offline phones can show an older copy until they reconnect. Files, messages and screenshots already shared can’t be recalled.")
                }
                section("Manage your history", "Tap a feed in History to edit or delete it. Undo is available briefly. Import adds new records without replacing existing entries. Delete unwanted exports separately in Files.")
                section("Protect exports", "Keep your passphrase safe. Milk Tap can’t recover it. Choose secure local storage and keep health information out of iCloud Drive.")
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
