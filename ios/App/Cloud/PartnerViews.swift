import CloudKit
import SwiftUI

struct LabNotice: View {
    @ObservedObject var model: TrackerModel
    @ObservedObject var cloud: CloudCoordinator

    var body: some View {
        NavigationLink {
            SettingsView(model: model)
        } label: {
            VStack(alignment: .leading) {
                Label("Cloud lab · Fictional feeds only", systemImage: "testtube.2").bold()
                if let issue = cloud.issue { Text(issue) }
                else if cloud.busy { Text("Syncing…") }
                else if !model.state.pendingChanges.isEmpty { Text("Changes pending") }
            }
            .font(.footnote)
            .multilineTextAlignment(.leading)
        }
    }
}

private struct SyncConsent: ViewModifier {
    @ObservedObject var model: TrackerModel
    @Binding var reviewing: Bool

    func body(content: Content) -> some View {
        content.sheet(isPresented: $reviewing) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Label("Store feeding history in iCloud?", systemImage: "icloud")
                            .font(.title2.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        if model.state.binding?.shared == true {
                            Text("Resume syncing this shared history and pending changes to your partner’s iCloud. Your original log stays separate.")
                        } else {
                            Text("Your Apple Account will store all past and future feeds, start and finish times, breast sides, durations, active timers, edits and deletions.")
                            Text("Sync combines this phone’s log with your existing iCloud history. If someone already has access, you’ll confirm before sharing with them.")
                        }
                        Text("A connected partner can read, edit, export and delete shared feeds. Your reminders and display settings stay on this iPhone.")
                        Text("Pausing sync keeps existing iCloud records and partner access. You can end access in Manage Sharing.")
                            .font(.subheadline).foregroundStyle(Color.milkSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(22)
                }
                .safeAreaInset(edge: .bottom) {
                    VStack(spacing: 8) {
                        Button {
                            reviewing = false
                            model.cloud.enable(snapshot: model.state)
                        } label: {
                            Text("Enable sync").font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.cloud.configured || model.cloud.busy)
                        .accessibilityIdentifier("sharing.confirm")
                        Button("Keep offline") { reviewing = false }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("sharing.decline")
                    }
                    .padding(.horizontal, 22).padding(.vertical, 10)
                    .background(Color.milkBackground)
                }
                .background(Color.milkBackground)
                .navigationTitle("iCloud sync")
                .navigationBarTitleDisplayMode(.inline)
            }
            .tint(.milkSage)
        }
    }
}

struct SyncRows: View {
    @ObservedObject var model: TrackerModel
    @ObservedObject var cloud: CloudCoordinator
    @State private var confirm = false
    @State private var recreate = false

    var body: some View {
        Toggle("iCloud sync", isOn: Binding(
            get: { model.state.syncEnabled },
            set: { if $0 { confirm = true } else { cloud.pause() } }
        ))
        .accessibilityIdentifier("sharing.syncEnabled")
        .disabled(!cloud.configured || cloud.busy)
        .modifier(SyncConsent(model: model, reviewing: $confirm))
        if cloud.missingZone {
            Button("Recreate missing iCloud history") { recreate = true }
                .disabled(cloud.busy)
                .confirmationDialog("Upload this iPhone’s history again?", isPresented: $recreate,
                                    titleVisibility: .visible) {
                    Button("Upload again") { cloud.enable(snapshot: model.state, recreate: true) }
                } message: {
                    Text("This will store the feeds, edits, deletions and current timer on this phone in a new private iCloud history.")
                }
        }
        if model.state.binding != nil && !model.state.syncEnabled {
            Text("Edits stay here until you resume. Pausing keeps existing iCloud data and partner access. Use Manage Sharing to end access.")
                .font(.footnote)
        }
        if model.state.quarantinedChangeCount > 0 {
            Text("Unsent shared updates are set aside on this iPhone. Rejoin the same history with the original Apple Account to recover them.")
                .font(.footnote)
        }
    }
}

struct ExistingShareReview: ViewModifier {
    @ObservedObject var cloud: CloudCoordinator

    func body(content: Content) -> some View {
        content.alert("This history already has a partner", isPresented: Binding(
            get: { cloud.existingShare != nil },
            set: { if !$0 { cloud.existingShare = nil } }
        ), presenting: cloud.existingShare) { existing in
            Button("Keep separate", role: .cancel) {}
            Button("Sync and share") {
                cloud.enable(snapshot: existing.snapshot, approved: existing)
            }
        } message: { existing in
            Text("Your iCloud history is shared with \(existing.name ?? "an invited partner"). They can see, edit, export and delete all \(existing.snapshot.feeds.count) local feeds, any active timer and future feeds. Choose Keep separate to leave sync off.")
        }
    }
}

struct SyncStatus: View {
    @ObservedObject var model: TrackerModel
    @ObservedObject var cloud: CloudCoordinator

    var body: some View {
        if let issue = cloud.issue {
            Label(issue, systemImage: "icloud.slash").font(.subheadline)
        }
        if let warning = cloud.backgroundIssue, model.state.syncEnabled {
            Text(warning).font(.footnote)
        }
        if cloud.busy {
            ProgressView("Syncing…")
        } else if model.state.binding != nil {
            if model.state.syncEnabled {
                Button("Sync Now") { cloud.request() }
                    .accessibilityIdentifier("sharing.sync")
            } else {
                Text("Sharing paused").font(.subheadline.weight(.medium))
            }
        } else if cloud.issue == nil {
            Label("iCloud sync off · On this iPhone", systemImage: "iphone")
                .foregroundStyle(Color.milkSecondary).font(.footnote)
        }
        if model.state.awaitingHistoryMerge {
            Text("Waiting for the shared history before adding your completed feeds.").font(.footnote)
        }
        let changes = model.state.pendingChanges.count
        if changes > 0 { Text("Changes pending · \(changes)").font(.footnote) }
        if let date = model.state.lastSync {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let recent = (0..<60).contains(context.date.timeIntervalSince(date))
                VStack(alignment: .leading, spacing: 4) {
                    if recent && cloud.confirmedSync == date && !cloud.busy && changes == 0 &&
                        !model.state.awaitingHistoryMerge && cloud.issue == nil &&
                        cloud.backgroundIssue == nil && model.state.syncEnabled {
                        Text("Up to date on this iPhone")
                    }
                    if recent { Text("Last synced just now") }
                    else { Text("Last synced \(date.formatted(date: .abbreviated, time: .shortened))") }
                }
                .font(.footnote)
                .foregroundStyle(Color.milkSecondary)
            }
        }
    }
}

struct SharingRows: View {
    @ObservedObject var model: TrackerModel
    @ObservedObject var cloud: CloudCoordinator
    @State private var contact = ""
    @State private var url = ""
    @State private var removing = false
    @State private var inviting = false
    @State private var recovering = false
    @State private var enabling = false
    private var participant: Bool { model.state.binding?.shared == true }
    private var removeLabel: String {
        if participant { return "Leave Sharing" }
        return cloud.partner?.accepted == false ? "Cancel Invitation" : "Remove Partner"
    }

    var body: some View {
        if let person = cloud.partner {
            Label(person.accepted ? "Connected to \(person.name ?? "your partner")" : "Invitation pending",
                  systemImage: "person.2.fill")
        } else if participant {
            Label("Shared history", systemImage: "person.2")
        }
        if participant || cloud.partner != nil {
            management
        } else {
            Text("Share feeding history").font(.headline)
                .accessibilityIdentifier("sharing.title")
            Text("Connect your partner so either of you can record a feed and see when your baby was last fed.")
                .font(.subheadline).foregroundStyle(Color.milkSecondary)
            invitation
            join
        }
        SyncStatus(model: model, cloud: cloud)
    }

    private var invitation: some View {
        DisclosureGroup("Invite Partner") {
            if !model.state.syncEnabled {
                Button("Enable iCloud sync") { enabling = true }
                    .accessibilityIdentifier("sharing.enable")
                    .modifier(SyncConsent(model: model, reviewing: $enabling))
            } else {
                Text("Enter your partner’s Apple Account email or phone. Apple looks it up so only that person can join.")
                    .font(.footnote)
                TextField("Email or phone", text: $contact)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("sharing.contact")
                Button("Create private invitation") { inviting = true }
                    .disabled(contact.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .confirmationDialog("Invite \(contact)?", isPresented: $inviting, titleVisibility: .visible) {
                        Button("Invite Partner") {
                            cloud.invite(contact)
                            contact = ""
                        }
                    } message: {
                        Text("You’ll both be able to read, edit, export and delete all earlier and future feeds, including breast sides, start and finish times and the active timer. Removing access keeps your history. Outside copies cannot be recalled.")
                    }
            }
        }
        .disabled((!cloud.configured && !SharedTracker.previewSharing) || cloud.busy)
    }

    private var join: some View {
        DisclosureGroup("Join Partner") {
            Text("The TestFlight invitation installs Milk Tap. Open your partner’s separate iCloud link or paste it here to connect.")
                .font(.footnote)
            TextField("iCloud invitation link", text: $url)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Review invitation") {
                cloud.openLink(url)
                url = ""
            }
            .disabled(url.isEmpty)
            Button("Reconnect to an accepted share") { recovering = true }
                .sheet(isPresented: $recovering) { JoinReview(model: model, cloud: cloud, metadata: nil) }
        }
        .disabled(!cloud.configured || cloud.busy)
    }

    @ViewBuilder
    private var management: some View {
        if let partner = cloud.partner, !participant, !partner.accepted, let link = partner.url {
            ShareLink(item: link) { Label("Send private invitation", systemImage: "square.and.arrow.up") }
        }
        DisclosureGroup("Manage Sharing") {
            if !participant, let partner = cloud.partner, !partner.accepted, let link = partner.url {
                ShareLink(item: link) { Label("Resend Invitation", systemImage: "paperplane") }
            }
            Text(participant
                 ? "Leaving returns your original history to this iPhone. Your partner keeps the shared feeds."
                 : "You keep the feeds in your private iCloud history. Your partner loses access once their phone receives the change.")
                .font(.footnote)
            Button(removeLabel, role: .destructive) { removing = true }
                .disabled(cloud.busy)
                .confirmationDialog(participant ? "Leave this shared history?" : removeLabel + "?",
                                    isPresented: $removing, titleVisibility: .visible) {
                    Button(participant || cloud.partner?.accepted == false ? removeLabel : "Stop Sharing",
                           role: .destructive) { cloud.stopSharing() }
                } message: {
                    Text("The link will no longer grant access. Unsent partner changes are set aside for an authorised rejoin. Previously exported copies remain outside Milk Tap.")
                }
        }
    }
}

struct InvitationPresenter: ViewModifier {
    @ObservedObject var model: TrackerModel
    @ObservedObject private var inbox = InvitationInbox.shared

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(
            get: { inbox.pending != nil },
            set: { if !$0 { inbox.pending = nil } }
        )) {
            if let metadata = inbox.pending, let target = model.sharingModel {
                JoinReview(model: target, cloud: target.cloud, metadata: metadata)
                    .id(metadata.share.recordID)
            } else {
                ContentUnavailableView("Sharing unavailable", systemImage: "icloud.slash",
                                       description: Text("Open the invitation again after you unlock this iPhone."))
            }
        }
    }
}

private struct JoinReview: View {
    @ObservedObject var model: TrackerModel
    @ObservedObject var cloud: CloudCoordinator
    let metadata: CKShare.Metadata?
    @Environment(\.dismiss) private var dismiss
    @State private var include = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Shared feeding history") {
                    if let name = metadata?.ownerIdentity.nameComponents {
                        Text("From \(PersonNameComponentsFormatter.localizedString(from: name, style: .default))")
                    }
                    Text("Both of you can read, edit, export and delete past and future feeds, including breast sides, times, durations and the running timer.")
                    Text("Joining stores updates in your partner’s iCloud history and resumes unsent work for this same connection. You keep your own display and reminder settings.")
                    Text("Leaving brings your original history back. Your partner keeps shared feeds and copies. Removal takes effect when a phone receives it.")
                }
                if model.state.binding?.shared != true {
                    if model.state.active != nil {
                        Text("Finish the current feed before joining. Your timer will keep running.")
                    } else if !model.state.feeds.isEmpty {
                        Section {
                            Picker("Local feeds", selection: $include) {
                                Text("Keep separate").tag(false)
                                Text("Merge copies").tag(true)
                            }
                            .pickerStyle(.segmented)
                            Text(include
                                 ? "Add copies of \(model.state.feeds.count) completed feeds once the shared log arrives. Copies stay with your partner after you leave. Duplicates are skipped."
                                 : "Your \(model.state.feeds.count) local feeds will be set aside on this phone. They won’t be sent to your partner.")
                                .font(.subheadline)
                        } header: {
                            Text("Your existing history")
                        }
                    }
                }
                if cloud.busy { ProgressView("Connecting…") }
                if let issue = cloud.issue { Text(issue) }
                Button(metadata == nil ? "Reconnect" : "Accept invitation") {
                    cloud.join(metadata, snapshot: model.state, includeLocal: include) { dismiss() }
                }
                .disabled(cloud.busy || !cloud.configured ||
                          (model.state.active != nil && model.state.binding?.shared != true))
            }
            .onChange(of: model.state.contentRevision) { include = false }
            .navigationTitle("Join Partner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .tint(.milkSage)
    }
}
