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

struct SyncRows: View {
    @ObservedObject var model: TrackerModel
    @ObservedObject var cloud: CloudCoordinator
    @State private var confirm = false

    var body: some View {
        Toggle("iCloud sync", isOn: Binding(
            get: { model.state.syncEnabled },
            set: { if $0 { confirm = true } else { cloud.pause() } }
        ))
        .disabled(!cloud.configured || cloud.busy)
        .confirmationDialog("Enable iCloud sync for fictional feeds?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Enable sync") { cloud.enable(snapshot: model.state) }
        } message: {
            Text(model.state.isSample
                 ? "Apple will store generated samples and test actions in iCloud. A connected partner can read, edit and delete samples. Personal records are never included."
                 : "This combines your fictional test feeds with the current account’s history. Any partner already connected there can read, edit and delete them.")
        }
        .modifier(ExistingShareReview(cloud: cloud))
        if cloud.missingZone {
            RecreateButton(model: model, cloud: cloud)
        }
        if model.state.binding != nil && !model.state.syncEnabled {
            Text("Paused. Edits stay on this iPhone until you resume. Access checks continue. Pausing doesn’t revoke a partner’s access.")
                .font(.footnote)
        }
        if model.state.quarantinedChangeCount > 0 {
            Text("Unsent shared updates are set aside on this iPhone. Rejoin that same history with the original Apple Account to recover them.")
                .font(.footnote)
        }
        if model.state.isSample {
            Text("Only generated examples sync. Pausing keeps the connection. Remove your partner or leave to end access.")
                .font(.footnote).foregroundStyle(Color.milkSecondary)
        } else {
            Text("Use fictional records only. Sync includes deletions. Keep an independent export for recovery.")
                .font(.footnote).foregroundStyle(Color.milkSecondary)
        }
    }
}

private struct ExistingShareReview: ViewModifier {
    @ObservedObject var cloud: CloudCoordinator
    func body(content: Content) -> some View {
        content
        .alert("Share these fictional feeds too?", isPresented: Binding(
            get: { cloud.existingShare != nil },
            set: { if !$0 { cloud.existingShare = nil } }
        ), presenting: cloud.existingShare) { existing in
            Button("Keep separate", role: .cancel) {}
            Button("Share these feeds") {
                cloud.enable(snapshot: existing.snapshot, approved: existing)
            }
        } message: { existing in
            Text("Your test history is already shared with \(existing.name ?? "a partner"). They can read and change all \(existing.snapshot.feeds.count) local examples and any test timer. Personal feeds stay private. Keep separate to leave sync off.")
        }
    }
}

private struct RecreateButton: View {
    @ObservedObject var model: TrackerModel
    @ObservedObject var cloud: CloudCoordinator
    @State private var confirm = false

    var body: some View {
        Button("Recreate missing iCloud history") { confirm = true }
            .disabled(cloud.busy)
            .confirmationDialog("Upload this iPhone’s fictional history again?", isPresented: $confirm,
                                titleVisibility: .visible) {
                Button("Upload again") { cloud.enable(snapshot: model.state, recreate: true) }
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
        } else if let binding = model.state.binding {
            if model.state.syncEnabled {
                Button("Sync Now") { cloud.request() }
                    .accessibilityIdentifier("sharing.sync")
            } else {
                Text("Sharing paused").font(.subheadline.weight(.medium))
                if binding.shared { Text("Access is still checked when this phone reconnects.").font(.footnote) }
            }
        }
        let changes = model.state.pendingChanges.count
        if changes > 0 { Text("Changes pending · \(changes)").font(.footnote) }
        if let date = model.state.lastSync {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let recent = (0..<60).contains(context.date.timeIntervalSince(date))
                VStack(alignment: .leading, spacing: 4) {
                    if recent && cloud.confirmedSync == date && !cloud.busy && changes == 0 &&
                        cloud.issue == nil && cloud.backgroundIssue == nil && model.state.syncEnabled {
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
    private var sample: Bool { model.state.isSample }
    private var removeLabel: String {
        if participant { return "Leave Sharing" }
        return cloud.partner?.accepted == false ? "Cancel Invitation" : "Remove Partner"
    }

    var body: some View {
        if sample {
            Text("Generated samples only").font(.headline)
            Text("Try a handover with your partner. Personal feeds, imports and timers stay on this iPhone.")
                .font(.subheadline).foregroundStyle(Color.milkSecondary)
        }
        if let person = cloud.partner {
            Label(person.accepted ? "Connected to \(person.name ?? "your partner")" : "Invitation pending",
                  systemImage: "person.2.fill")
        }
        if participant || cloud.partner != nil {
            management
        } else {
            if !sample {
                Text("Share feeding history").font(.headline)
                Text("Connect your partner so either of you can record a feed and see when your baby was last fed.")
                    .font(.subheadline)
            }
            if sample { invitation.modifier(ExistingShareReview(cloud: cloud)) }
            else { invitation }
            join
        }
        SyncStatus(model: model, cloud: cloud)
        if sample {
            NavigationLink {
                SampleSharingView(model: model, cloud: cloud)
            } label: {
                Label("Open sample tracker", systemImage: "timer")
            }
            .accessibilityIdentifier("sharing.openSamples")
        }
    }

    private var invitation: some View {
        DisclosureGroup("Invite Partner") {
            if !model.state.syncEnabled {
                Button("Enable test sync") { enabling = true }
                    .confirmationDialog("Sync fictional feeds with this Apple Account?", isPresented: $enabling,
                                        titleVisibility: .visible) {
                        Button("Enable test sync") { cloud.enable(snapshot: model.state) }
                    } message: {
                        Text(sample
                             ? "Apple stores existing and future generated examples and test step times. A connected partner can see, edit and delete samples. Personal feeds stay private."
                             : "Any partner already connected there can read and change these feeds. Only use fictional feeds.")
                    }
            } else {
                Text("Use the email address or phone number for your partner’s Apple Account. Apple looks it up to restrict the link to that person.")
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
                        Text("Both of you can view, edit and delete current and future fictional feeds, including active timers. Removing your partner stops access once detected. You keep the test history.")
                    }
            }
        }
        .disabled(!cloud.configured || cloud.busy)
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
                 ? "Leaving hides the shared examples here and returns your earlier history. The owner keeps the shared examples."
                 : "You keep the test history when sharing ends. Your partner loses access once their phone receives the change.")
                .font(.footnote)
            Button(removeLabel, role: .destructive) { removing = true }
                .disabled(cloud.busy)
                .confirmationDialog(removeLabel + "?", isPresented: $removing, titleVisibility: .visible) {
                    Button(removeLabel, role: .destructive) { cloud.stopSharing() }
                } message: {
                    Text("The link will no longer grant access. Unsent participant changes are set aside for an authorised rejoin. Personal feeds won’t change.")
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
    @State private var submitted = false
    @State private var completed = false

    var body: some View {
        NavigationStack {
            Group {
                if completed, model.state.binding?.shared == true, cloud.partner != nil, model.state.isSample {
                    SampleSharingView(model: model, cloud: cloud)
                } else {
                    review
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(submitted ? "Done" : "Cancel") { dismiss() } }
            }
        }
        .tint(.milkSage)
    }

    private var review: some View {
        Form {
            Section("Shared test history") {
                if let name = metadata?.ownerIdentity.nameComponents {
                    Text("From \(PersonNameComponentsFormatter.localizedString(from: name, style: .default))")
                }
                Text("Both parents can see, edit and delete all shared examples, including earlier samples, sides, times and test timers. The owner keeps them when you leave.")
                Text("Joining enables sync and resumes unsent work from this same share. Each phone keeps its own reminder and display preferences.")
                if model.state.isSample {
                    Text("Apple stores generated examples and the start time of each active test step. Your personal history stays on this iPhone. Local samples are set aside until you leave.")
                }
            }
            if model.state.active != nil && model.state.binding?.shared != true {
                Text("Finish the active test feed before joining. Your personal timer can keep running.")
            } else if !model.state.isSample && !model.state.feeds.isEmpty && model.state.binding?.shared != true {
                Section("Your development history") {
                    Text("Your own test history returns when you leave. Your private sync will pause.")
                    Toggle("Also copy my \(model.state.feeds.count) completed test feeds to the shared history", isOn: $include)
                    if include { Text("These copies remain with the owner even after you leave.") }
                }
            }
            if cloud.busy { ProgressView("Connecting…") }
            if let issue = cloud.issue { Text(issue) }
            if completed && model.state.binding?.shared == true && cloud.partner != nil {
                Text("Connected")
            } else {
                Button(metadata == nil ? "Reconnect" : "Accept invitation") {
                    submitted = true
                    cloud.join(metadata, snapshot: model.state, includeLocal: include) { completed = true }
                }
                .disabled(cloud.busy || !cloud.configured ||
                          (model.state.active != nil && model.state.binding?.shared != true))
            }
        }
        .navigationTitle("Join Partner")
        .navigationBarTitleDisplayMode(.inline)
    }
}
