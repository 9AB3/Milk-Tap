import CloudKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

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
                        Text("iCloud also stores the feeding day start and reporting time zone. Partners share the same day and can both change its start.")
                        Text("A connected partner can read, edit, export and delete shared feeds. Your reminders and display settings stay on this iPhone.")
                        Text("Pausing sync keeps existing iCloud records and partner access. You can end access in Manage sharing.")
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
            .tint(.milkPurple)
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
            Text("Edits stay here until you resume. Pausing keeps existing iCloud data and partner access. Use Manage sharing to end access.")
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
        .sheet(item: Binding(
            get: { cloud.invitation.delivery },
            set: { if $0 == nil { cloud.dismissDelivery() } }
        )) { item in
            InvitationActivitySheet(url: item.url) { completed in
                cloud.completeDelivery(id: item.id, completed: completed)
            }
        }
    }
}

struct SyncStatus: View {
    @ObservedObject var model: TrackerModel
    @ObservedObject var cloud: CloudCoordinator

    var body: some View {
        if let failure = cloud.syncFailure {
            InvitationFailureView(failure: failure, syncMessage: cloud.issue ?? cloud.feedingDayIssue)
        } else if let issue = cloud.issue {
            Label(issue, systemImage: "icloud.slash").font(.subheadline)
        }
        if let warning = cloud.backgroundIssue, model.state.syncEnabled {
            Text(warning).font(.footnote)
        }
        if cloud.busy {
            if cloud.invitation.stage == nil { ProgressView("Synchronising…") }
        } else if model.state.binding != nil {
            if model.state.syncEnabled {
                Button("Sync now") { cloud.request() }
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
                        cloud.backgroundIssue == nil && model.state.syncEnabled &&
                        cloud.invitation.stage == nil && cloud.invitation.failure == nil &&
                        cloud.acceptanceFailure == nil && !model.state.feedingDayPending &&
                        cloud.feedingDayIssue == nil && cloud.syncFailure == nil {
                        Text("Up to date on this iPhone")
                    }
                    if recent { Text("Last successful sync · just now") }
                    else { Text("Last successful sync · \(date.formatted(date: .abbreviated, time: .shortened))") }
                }
                .font(.footnote)
                .foregroundStyle(Color.milkSecondary)
            }
        }
    }
}

private struct InvitationActivitySheet: UIViewControllerRepresentable {
    let url: URL
    let completion: @MainActor (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { [completion] _, completed, _, error in
            let handedOff = completed && error == nil
            Task { @MainActor in completion(handedOff) }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct InvitationFailureView: View {
    let failure: InvitationFailure
    var syncMessage: String? = nil
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(syncMessage != nil || failure.stage == .sync ? "Synchronisation failed" : "Invitation failed",
                  systemImage: "exclamationmark.triangle")
                .font(.headline)
                .accessibilityIdentifier("sharing.failed")
            Text(syncMessage ?? failure.message).font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            DisclosureGroup("Technical details") {
                Text(failure.details)
                    .font(.system(.footnote, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                Button {
                    UIPasteboard.general.setItems([[UTType.plainText.identifier: failure.details]],
                                                   options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
                    copied = true
                } label: {
                    Label("Copy technical details", systemImage: "doc.on.doc")
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                if copied {
                    Text("Details copied on this iPhone for five minutes.")
                        .task {
                            do { try await Task.sleep(for: .seconds(3)) } catch { return }
                            copied = false
                        }
                }
            }
            .font(.footnote)
            .onChange(of: failure) { copied = false }
        }
        .padding(.vertical, 4)
    }
}

struct SharingRows: View {
    @ObservedObject var model: TrackerModel
    @ObservedObject var cloud: CloudCoordinator
    @State private var url = ""
    @State private var removing = false
    @State private var inviting = false
    @State private var expanded = false
    @State private var recovering = false
    @State private var enabling = false
    @State private var copied = false
    @FocusState private var enteringContact: Bool
    private var participant: Bool { model.state.binding?.shared == true }
    private var pending: Bool { !participant && cloud.partner?.accepted == false }
    private var removeLabel: String {
        if participant { return "Leave sharing" }
        return pending ? "Cancel invitation" : "Remove partner"
    }

    var body: some View {
        if let step = cloud.invitation.stage {
            if step == .lookup || step == .save || step == .prepare {
                Text("Creating invitation").font(.headline)
            }
            ProgressView(step.progress)
                .accessibilityIdentifier("sharing.progress")
        }
        if let failure = cloud.invitation.failure {
            InvitationFailureView(failure: failure)
            if let result = cloud.invitation.checkResult { Text(result).font(.subheadline) }
            if cloud.partner?.usable == true {
                Button("Dismiss warning") { cloud.dismissInvitationWarning() }
            }
        }
        if let failure = cloud.acceptanceFailure, failure != cloud.syncFailure {
            InvitationFailureView(failure: failure)
        }
        if pending {
            pendingRows
        } else if participant || cloud.partner != nil {
            Label("Connected to partner", systemImage: "person.2.fill")
                .font(.headline)
            if let name = cloud.partner?.name { Text(name).font(.subheadline) }
            management
        } else {
            if cloud.invitation.status == .ready {
                if model.state.binding != nil && !cloud.ownerShareChecked {
                    Label(cloud.busy ? "Checking partner connection…" : "Partner connection unverified",
                          systemImage: "icloud")
                        .font(.subheadline).foregroundStyle(Color.milkSecondary)
                } else {
                    Label("Not connected", systemImage: "person.badge.plus")
                        .font(.subheadline).foregroundStyle(Color.milkSecondary)
                }
            }
            invitation
            if let failure = cloud.invitation.failure, model.state.syncEnabled,
               [.save, .recover, .prepare, .cancel].contains(failure.stage) {
                checkButton
            }
            join
        }
        SyncStatus(model: model, cloud: cloud)
    }

    private var invitation: some View {
        DisclosureGroup("Invite Partner", isExpanded: $expanded) {
            if !model.state.syncEnabled && !SharedTracker.previewInvitationForm {
                Button("Enable iCloud sync") { enabling = true }
                    .accessibilityIdentifier("sharing.enable")
                    .modifier(SyncConsent(model: model, reviewing: $enabling))
            } else {
                TextField("Apple Account email or phone number", text: $cloud.invitationContact)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .keyboardType(.emailAddress)
                    .focused($enteringContact)
                    .privacySensitive()
                    .accessibilityIdentifier("sharing.contact")
                Button {
                    enteringContact = false
                    inviting = true
                } label: {
                    Text("Invite Partner").font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("sharing.invite")
                .disabled(cloud.invitationContact.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .alert("Invite a partner?", isPresented: $inviting) {
                    Button("Invite Partner") { cloud.invite(cloud.invitationContact) }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Only \(cloud.invitationContact) can join with this private link. You’ll both be able to read, edit, export and delete all past and future feeds, including breast sides, times and the active timer. You’ll share a reporting time zone and can both change the feeding day start. Removing access can’t recall copies. Choose how to send the link next.")
                }
            }
        }
        .disabled(cloud.invitation.stage != nil)
        .onAppear { if !cloud.invitationContact.isEmpty { expanded = true } }
    }

    private var join: some View {
        DisclosureGroup("Join Partner") {
            Text("Open the private iCloud link from your partner or paste it here to review it.")
                .font(.footnote)
            TextField("iCloud invitation link", text: $url)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .privacySensitive()
            Button("Review invitation") { cloud.openLink(url) }
                .disabled(url.isEmpty)
            Button("Reconnect to an accepted share") { recovering = true }
                .sheet(isPresented: $recovering) { JoinReview(model: model, cloud: cloud, metadata: nil) }
        }
        .disabled(!cloud.configured || cloud.busy)
    }

    @ViewBuilder
    private var pendingRows: some View {
        Label(cloud.invitation.waitingForPartner ? "Waiting for partner" :
                (cloud.partner?.invitationURL == nil ? "Invitation pending" : "Invitation ready to send"),
              systemImage: "person.crop.circle.badge.clock")
            .font(.headline)
        if let name = cloud.partner?.name { Text(name).font(.subheadline) }
        if let link = cloud.partner?.invitationURL {
            Text(cloud.invitation.waitingForPartner
                 ? "Only your partner can accept. You can share the same link again."
                 : "Choose how to share this private link. iCloud won’t email it for you.")
                .font(.footnote)
            Button {
                cloud.sendInvitation()
            } label: {
                Label(cloud.invitation.waitingForPartner ? "Send invitation again" : "Send invitation",
                      systemImage: "square.and.arrow.up")
            }
            .disabled(cloud.invitation.stage != nil)
            Button {
                UIPasteboard.general.setItems([[UTType.url.identifier: link as NSURL]],
                                               options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
                copied = true
            } label: {
                Label("Copy invitation link", systemImage: "doc.on.doc")
            }
            .disabled(cloud.invitation.stage != nil)
            if copied {
                Text("Link copied on this iPhone for five minutes.").font(.footnote)
                    .task {
                        do { try await Task.sleep(for: .seconds(3)) } catch { return }
                        copied = false
                    }
            }
        }
        checkButton
        removeButton
    }

    private var checkButton: some View {
        Button("Check invitation") { cloud.checkInvitation() }
            .disabled(cloud.invitation.stage != nil)
    }

    private var management: some View {
        DisclosureGroup("Manage sharing") {
            Text(participant
                 ? "Leaving returns your original history to this iPhone. Your partner keeps the shared feeds."
                 : "You keep the feeds in your private iCloud history. Your partner loses access once their phone receives the change.")
                .font(.footnote)
            removeButton
        }
    }

    private var removeButton: some View {
        Button(removeLabel, role: .destructive) { removing = true }
            .disabled(cloud.invitation.stage != nil)
            .confirmationDialog(participant ? "Leave this shared history?" : removeLabel + "?",
                                isPresented: $removing, titleVisibility: .visible) {
                Button(participant || pending ? removeLabel : "Stop Sharing",
                       role: .destructive) { cloud.stopSharing() }
            } message: {
                Text("The link will no longer grant access. Unsent partner changes are set aside for an authorised rejoin. Previously exported copies remain outside Milk Tap.")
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
                    Text("You’ll use the owner’s reporting time zone. Either of you can change the shared feeding day start. Your original preference returns when you leave.")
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
                            .disabled(cloud.accepting)
                            Text(include
                                 ? "Add copies of \(model.state.feeds.count) completed feeds once the shared log arrives. Copies stay with your partner after you leave. Duplicates are skipped."
                                 : "Your \(model.state.feeds.count) local feeds will be set aside on this phone. They won’t be sent to your partner.")
                                .font(.subheadline)
                        } header: {
                            Text("Your existing history")
                        }
                    }
                }
                if cloud.busy {
                    ProgressView(model.state.binding?.shared == true ? "Synchronising…" : "Connecting…")
                }
                if let failure = cloud.acceptanceFailure { InvitationFailureView(failure: failure) }
                Button(model.state.binding?.shared == true ? "Sync now" :
                        (metadata == nil ? "Reconnect" : "Accept invitation")) {
                    cloud.join(metadata, snapshot: model.state, includeLocal: include) { dismiss() }
                }
                .disabled(cloud.busy || !cloud.configured ||
                          (model.state.active != nil && model.state.binding?.shared != true))
            }
            .onChange(of: model.state.contentRevision) { include = false }
            .navigationTitle("Join Partner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(cloud.accepting)
                }
            }
        }
        .interactiveDismissDisabled(cloud.accepting)
        .tint(.milkPurple)
    }
}
