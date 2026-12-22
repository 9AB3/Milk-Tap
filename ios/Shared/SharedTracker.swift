import Foundation
import WidgetKit

enum SharedTracker {
    static let widgetKind = "MilkTapTracker" // Preserve installed compact widgets.
    static let leftPanelKind = "MilkTapTracker.Left"
    static let rightPanelKind = "MilkTapTracker.Right"

    static var isCloudLab: Bool {
        #if DEBUG && MILKTAP_CLOUD_LAB
        true
        #else
        false
        #endif
    }

    enum ConfigurationError: LocalizedError {
        case missingContainer
        var errorDescription: String? {
            "Milk Tap can’t open its shared storage. Check the App Group and signing for both targets."
        }
    }

    static func open() throws -> TrackerStore {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "MilkTapAppGroup") as? String,
              let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { throw ConfigurationError.missingContainer }
        let fileName = isCloudLab ? "fictional-lab.json" : "tracker.json"
        return TrackerStore(fileURL: directory.appendingPathComponent(fileName))
    }

    static func refreshWidget() {
        for kind in [widgetKind, leftPanelKind, rightPanelKind] {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
        if #available(iOS 18.0, *) {
            ControlCenter.shared.reloadAllControls()
        }
    }
}
