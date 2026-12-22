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
            LaunchView().tint(.milkSage)
        }
    }
}

private struct LaunchView: View {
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
                    Dashboard(model: model)
                }
                #else
                Dashboard(model: model)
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
                ProgressView("Opening Milk Tap").onAppear(perform: open)
            }
        }
        .onChange(of: phase) { _, phase in
            if phase == .active && model == nil { open() }
        }
    }
}

private struct Dashboard: View {
    @ObservedObject var model: TrackerModel
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if model.readable {
                HomeView(model: model)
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
            Text("Anyone nearby may see sides, durations and time since the feed started, including on your Lock Screen. For shared feeds this also allows active timers and controls. Change this in Settings.")
        }
        .modifier(InvitationPresenter(model: model))
    }
}
