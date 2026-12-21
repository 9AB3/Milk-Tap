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
            model = try TrackerModel(store: store)
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    var body: some View {
        Group {
            if let model {
                Dashboard(model: model)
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
        HomeView(model: model)
            .alert("Milk Tap", isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.errorMessage ?? "")
            }
            .task(id: phase) {
                guard phase == .active else { return }
                model.activate()
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(180)) } catch { return }
                    model.cloud.sync()
                }
            }
    }
}
