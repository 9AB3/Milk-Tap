import SwiftUI
import UIKit
import UserNotifications

final class NotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

@main
struct MilkTapApp: App {
    @UIApplicationDelegateAdaptor(NotificationDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            LaunchView()
                .fontDesign(.rounded)
                .tint(.milkPurple)
        }
    }
}

enum AppRoute: Hashable {
    case trends

    init?(url: URL) {
        guard url.absoluteString.lowercased() == "milktap://trends" else { return nil }
        self = .trends
    }
}

private struct LaunchView: View {
    @State private var route: AppRoute?
    @State private var model: TrackerModel?
    @State private var problem: String?
    @Environment(\.scenePhase) private var phase

    private func open() {
        do {
            let store: TrackerStore
            #if DEBUG && targetEnvironment(simulator)
            if let run = ProcessInfo.processInfo.environment["MILK_TAP_UI_TEST"],
               let runID = UUID(uuidString: run) {
                // UI tests never delete or modify the shared tracker.
                store = TrackerStore(fileURL: FileManager.default.temporaryDirectory
                    .appendingPathComponent(runID.uuidString).appendingPathComponent("tracker.json"))
                if ProcessInfo.processInfo.environment["MILK_TAP_SCREENSHOTS"] == "1" {
                    try DemoHistory.populate(store)
                }
            } else {
                store = try SharedTracker.open()
            }
            #else
            store = try SharedTracker.open()
            #endif
            model = try TrackerModel.shared(store)
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    var body: some View {
        Group {
            if let model {
                #if DEBUG && targetEnvironment(simulator)
                if let scene = DemoHistory.scene, scene != "active" {
                    DemoScreen(model: model, scene: scene)
                } else {
                    Dashboard(route: $route, model: model)
                }
                #else
                Dashboard(route: $route, model: model)
                #endif
            } else if let problem {
                ContentUnavailableView {
                    Label("History unavailable", systemImage: "lock")
                } description: {
                    Text(problem)
                } actions: {
                    Button("Try again", action: open).buttonStyle(.borderedProminent)
                }
            } else {
                ZStack {
                    Color.milkBackground.ignoresSafeArea()
                    VStack(spacing: 14) {
                        MilkDrop(size: 84)
                        ProgressView("Opening Milk Tap")
                            .foregroundStyle(Color.milkInk)
                    }
                }
                .onAppear(perform: open)
            }
        }
        .onOpenURL { url in
            if let destination = AppRoute(url: url) { route = destination }
        }
        .onChange(of: phase) { _, phase in
            if phase == .active && model == nil { open() }
        }
    }
}

private struct Dashboard: View {
    private struct ClockEvent: Equatable {
        let date: Date?
        let revision: Int
    }
    @State private var clockRevision = 0
    @Binding var route: AppRoute?
    @ObservedObject var model: TrackerModel
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let transition = phase == .active && model.readable ? model.statistics.nextTransition(after: Date()) : nil
        Group {
            if model.readable {
                HomeView(model: model, route: $route)
                    .disabled(phase != .active)
                    .opacity(phase == .background ? 0 : 1)
            } else {
                ContentUnavailableView {
                    Label("History unavailable", systemImage: "lock")
                } description: {
                    Text("Unlock this iPhone to access saved feeds.")
                } actions: {
                    Button("Try again") { model.activate() }
                }
            }
        }
        .background(Color.milkBackground.ignoresSafeArea())
        // Wake once for the next eligibility, expiry, midnight or feeding
        // boundary. No polling or per-second work on historical sessions.
        .task(id: ClockEvent(date: transition, revision: clockRevision)) {
            guard let transition else { return }
            do {
                while transition.timeIntervalSinceNow > 0 {
                    try await Task.sleep(for: .seconds(max(0.001, transition.timeIntervalSinceNow)))
                }
                try Task.checkCancellation()
                model.objectWillChange.send()
            } catch { return }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            clockRevision += 1
            model.reportingClockChanged()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            clockRevision += 1
            model.reportingClockChanged()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            model.reload()
        }
        .onChange(of: phase, initial: true) { _, stage in
            if stage == .active { model.activate() }
        }
        .alert("Milk Tap", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
        .alert("Show feed details on this iPhone’s widgets?", isPresented: Binding(
            get: { model.state.needsPrivacyChoice && model.errorMessage == nil && phase == .active },
            set: { _ in }
        )) {
            Button("Keep hidden", role: .cancel) { model.choosePrivacy(false) }
            Button("Show details") { model.choosePrivacy(true) }
        } message: {
            Text("Anyone nearby may see counts, trends, sides, durations and time since the feed started, including on your Lock Screen. For shared feeds this also allows active timers and controls. Change this in Settings.")
        }
        .modifier(InvitationPresenter(model: model))
    }
}
