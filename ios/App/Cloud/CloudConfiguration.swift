import Foundation

/// The signed environment, the eligible local dataset and consent are three
/// independent checks. There is deliberately no personal upload policy.
enum CloudConfiguration: String, Sendable {
    case offline, developmentLab, productionSamples

    static let containerID = "iCloud.com.spectatore.MilkTap"
    static let labZone = "MilkTapFamilyV1"

    enum Transport: Sendable { case none, development, production }
    enum Eligibility: Sendable { case none, fictionalLab, generatedOnly }

    var transport: Transport {
        switch self {
        case .offline: .none
        case .developmentLab: .development
        case .productionSamples: .production
        }
    }

    var eligibility: Eligibility {
        switch self {
        case .offline: .none
        case .developmentLab: .fictionalLab
        case .productionSamples: .generatedOnly
        }
    }

    var zoneName: String {
        switch self {
        case .offline: ""
        case .developmentLab: Self.labZone
        case .productionSamples: SampleClock.zoneName
        }
    }

    static var compiled: Self {
        #if MILKTAP_PRODUCTION_CLOUD
        .productionSamples
        #elseif DEBUG && MILKTAP_CLOUD_LAB
        .developmentLab
        #else
        .offline
        #endif
    }

    static var current: Self { resolve(compiled: compiled, info: Bundle.main.infoDictionary ?? [:]) }

    static func resolve(compiled: Self, info: [String: Any]) -> Self {
        guard compiled != .offline,
              info["MilkTapCloudMode"] as? String == compiled.rawValue,
              info["MilkTapCloudContainer"] as? String == containerID,
              info["MilkTapAppGroup"] as? String == "group.com.spectatore.MilkTap",
              info["CKSharingSupported"] as? Bool == true,
              (info["UIBackgroundModes"] as? [String])?.contains("remote-notification") == true
        else { return .offline }
        return compiled
    }

    func permits(_ store: TrackerStore) -> Bool {
        switch eligibility {
        case .none: false
        case .fictionalLab: !store.samples && store.fileURL.lastPathComponent == "fictional-lab.json"
        case .generatedOnly: store.samples && store.fileURL.lastPathComponent == SampleClock.fileName
        }
    }

    func authorize(_ store: TrackerStore, binding: SyncBinding) throws {
        guard permits(store), binding.zoneName == zoneName else { throw CloudFailure.ineligible }
        try binding.validate()
    }

    func check(_ records: [SyncRecord]) throws {
        switch eligibility {
        case .none: throw CloudFailure.ineligible
        case .fictionalLab: try records.forEach { try $0.validate(samples: false) }
        case .generatedOnly: try records.forEach { try $0.validateSample() }
        }
    }
}
