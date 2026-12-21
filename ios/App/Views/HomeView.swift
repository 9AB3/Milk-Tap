import SwiftUI

struct HomeView: View {
    @ObservedObject var model: TrackerModel
    @State private var editor: EditorRequest?
    @State private var lastChange: HistoryChange?
    @State private var feedbackTrigger = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let feeds = model.state.feeds
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        FeedSummary(model: model, last: feeds.first)
                            .id("summary")
                        historyHeader
                        HistoryList(feeds: feeds) { feed in
                            editor = EditorRequest(original: feed, mutation: model.state.mutationID(for: feed.id))
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
                }
                .onChange(of: model.state.active?.revision) {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        proxy.scrollTo("summary", anchor: .top)
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
            .background(Color.milkBackground)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 6) {
                        Image(systemName: "drop.fill")
                            .foregroundStyle(Color.milkSage)
                            .accessibilityHidden(true)
                        Text("Milk Tap")
                            .font(.system(.title2, design: .serif, weight: .semibold))
                            .foregroundStyle(Color.milkInk)
                            .accessibilityAddTraits(.isHeader)
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        SettingsView(model: model)
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                    .accessibilityIdentifier("home.settings")
                }
            }
        }
        .tint(.milkSage)
        .sensoryFeedback(.impact(weight: .light), trigger: feedbackTrigger)
        .sheet(item: $editor) { request in
            FeedEditor(original: request.original, feeds: model.state.feeds) { result in
                save(result, request: request)
            }
        }
        .onChange(of: model.state.accountID) {
            lastChange = nil
            editor = nil
        }
    }

    private var historyHeader: some View {
        HStack {
            Text("History")
                .font(.system(.title2, design: .serif, weight: .semibold))
                .foregroundStyle(Color.milkInk)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button {
                editor = EditorRequest(original: nil, mutation: nil)
            } label: {
                Label("Add feed", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            }
            .accessibilityLabel("Add a missed feed")
            .accessibilityIdentifier("feed.add")
        }
        .padding(.top, 8)
    }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            if let lastChange {
                undoBanner(lastChange)
            }
            HStack(spacing: 12) {
                if let active = model.state.active {
                    control("Switch", symbol: "arrow.triangle.2.circlepath", color: .milkSage,
                            hint: "Continue this feed on the \(active.side.opposite.rawValue)",
                            action: .switchSide(active.revision))
                    control("Stop", symbol: "stop.fill", color: .milkRose,
                            hint: "End this feed and save it in history",
                            action: .stop(active.revision))
                } else {
                    control("Left", symbol: "arrow.left", color: .milkSage,
                            hint: "Start feeding on the left", action: .start(.left))
                    control("Right", symbol: "arrow.right", color: .milkRose,
                            hint: "Start feeding on the right", action: .start(.right))
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Color.milkBackground.shadow(.drop(color: .black.opacity(0.04), radius: 10, y: -4)))
    }

    private func control(_ title: String, symbol: String, color: Color, hint: String,
                         action: TrackerAction) -> some View {
        Button {
            let previous = model.state.active
            guard model.perform(action) else { return }
            feedbackTrigger.toggle()
            lastChange = nil
            if case .stop = action, let previous {
                lastChange = HistoryChange(id: previous.id, mutation: model.state.mutationID(for: previous.id),
                                           before: nil, deleted: false)
            }
        } label: {
            ViewThatFits(in: .horizontal) {
                Label(title, systemImage: symbol).fixedSize(horizontal: true, vertical: false)
                Text(title).minimumScaleFactor(0.65).lineLimit(1)
            }
            .font(.system(.title3, design: .rounded, weight: .semibold))
            .foregroundStyle(Color.milkBackground)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 68)
            .background(color, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint(hint)
        .accessibilityIdentifier("feed.\(title.lowercased())")
    }

    private func undoBanner(_ change: HistoryChange) -> some View {
        HStack {
            Text(change.message)
                .font(.subheadline)
                .foregroundStyle(Color.milkInk)
            Spacer(minLength: 4)
            Button("Undo") {
                // A sync from another phone may have changed this feed since the save.
                guard model.state.mutationID(for: change.id) == change.mutation else {
                    lastChange = nil
                    model.errorMessage = "This feed changed. Review the latest version in history."
                    return
                }
                let action = change.before.map(TrackerAction.save) ?? .delete(change.id)
                if model.perform(action) { lastChange = nil }
            }
            .fontWeight(.semibold)
            .frame(minHeight: 44)
            .accessibilityIdentifier("feed.undo")
            Button {
                lastChange = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.subheadline)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Dismiss undo")
        }
        .padding(.leading, 16)
        .background(Color.milkTint, in: RoundedRectangle(cornerRadius: 16))
    }

    private func save(_ feed: Feed?, request: EditorRequest) -> String? {
        guard let id = request.original?.id ?? feed?.id else { return "Select a feed." }
        guard model.state.mutationID(for: id) == request.mutation else {
            return "This feed changed. Close the editor and check the latest version in history."
        }
        guard model.perform(feed.map(TrackerAction.save) ?? .delete(id)) else {
            let error = model.errorMessage
            model.errorMessage = nil
            return error ?? "Unable to save this change. Try again."
        }
        lastChange = HistoryChange(id: id, mutation: model.state.mutationID(for: id),
                                   before: request.original, deleted: feed == nil)
        feedbackTrigger.toggle()
        return nil
    }
}

private struct EditorRequest: Identifiable {
    let id = UUID()
    let original: Feed?
    let mutation: UUID?
}

private struct HistoryChange {
    let id: UUID
    let mutation: UUID?
    let before: Feed?
    let deleted: Bool

    var message: String {
        if deleted { return "Feed deleted" }
        return before == nil ? "Feed saved" : "Feed updated"
    }
}
