import Foundation
import WidgetKit

#if MILKTAP_CLOUD_LAB && (!DEBUG || MILKTAP_PRODUCTION_CLOUD)
#error("The local CloudKit lab is available only in a separate Debug build.")
#endif
#if MILKTAP_PRODUCTION_CLOUD && DEBUG
#error("Do not mix the production transport and DEBUG.")
#endif

enum SharedTracker {
    static let widgetKind = "MilkTapTracker"
    static let leftPanelKind = "MilkTapTracker.Left"
    static let rightPanelKind = "MilkTapTracker.Right"
    static let sampleWidgetKind = "MilkTapTracker.Samples"

    static var isCloudLab: Bool {
        #if DEBUG && MILKTAP_CLOUD_LAB
        true
        #else
        false
        #endif
    }

    // The test harness can exercise the real disclosure and Cancel path.
    // It cannot create a container, confirm consent or enable sync.
    static var previewSharing: Bool {
        #if DEBUG && targetEnvironment(simulator) && !MILKTAP_CLOUD_LAB
        let env = ProcessInfo.processInfo.environment
        return env["MILK_TAP_PARTNER_UI_TEST"] == "1" && UUID(uuidString: env["MILK_TAP_UI_TEST"] ?? "") != nil
        #else
        return false
        #endif
    }

    // Exercise an actual failed confirmation without ever enabling cloud
    // access or changing the temporary store’s consent or account binding.
    static var previewInvitationForm: Bool {
        #if DEBUG && targetEnvironment(simulator) && !MILKTAP_CLOUD_LAB
        previewSharing && ProcessInfo.processInfo.environment["MILK_TAP_INVITATION_UI_TEST"] == "1"
        #else
        false
        #endif
    }

    static var samplesAvailable: Bool {
        #if DEBUG && targetEnvironment(simulator) && !MILKTAP_CLOUD_LAB
        // The UI test only opens a temporary sample store. It never changes
        // the transport selected by the signed build.
        simulationID != nil
        #else
        false
        #endif
    }

    #if DEBUG && targetEnvironment(simulator)
    private static var simulationID: UUID? {
        let environment = ProcessInfo.processInfo.environment
        guard environment["MILK_TAP_SAMPLE_UI_TEST"] == "1",
              let run = environment["MILK_TAP_UI_TEST"] else { return nil }
        return UUID(uuidString: run)
    }
    #endif

    enum ConfigurationError: LocalizedError {
        case missingContainer
        var errorDescription: String? {
            "Milk Tap can’t open its shared storage. Check the App Group and signing for both targets."
        }
    }

    private static func directory() throws -> URL {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "MilkTapAppGroup") as? String,
              let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { throw ConfigurationError.missingContainer }
        return directory
    }

    // Installed personal widgets and ordinary controls always use this entry point.
    static func open() throws -> TrackerStore {
        let fileName = isCloudLab ? "fictional-lab.json" : "tracker.json"
        return try TrackerStore(fileURL: directory().appendingPathComponent(fileName))
    }

    static func openSamples() throws -> TrackerStore {
        guard samplesAvailable else { throw ConfigurationError.missingContainer }
        #if DEBUG && targetEnvironment(simulator)
        if let simulationID {
            return TrackerStore(fileURL: FileManager.default.temporaryDirectory
                .appendingPathComponent(simulationID.uuidString)
                .appendingPathComponent(SampleClock.fileName), samples: true)
        }
        #endif
        return try TrackerStore(fileURL: directory().appendingPathComponent(SampleClock.fileName), samples: true)
    }

    static func refreshSamples() {
        WidgetCenter.shared.reloadTimelines(ofKind: sampleWidgetKind)
    }

    static func refreshWidget() {
        for kind in [widgetKind, leftPanelKind, rightPanelKind] {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
        if #available(iOS 18.0, *) { ControlCenter.shared.reloadAllControls() }
    }
}
