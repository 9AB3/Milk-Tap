import Foundation
import WidgetKit

enum SharedTracker {
    static let widgetKind = "MilkTapTracker"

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
        return TrackerStore(fileURL: directory.appendingPathComponent("tracker.json"))
    }

    static func refreshWidget() {
        WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
    }
}
