import Foundation

/// Entitlements select an environment. A personal store still needs an
/// explicit account and zone binding, and the user's current sync consent.
enum CloudConfiguration: String, Sendable {
    case offline, developmentLab, productionPersonal

    static let containerID = "iCloud.com.spectatore.MilkTap"
    static let labZone = "MilkTapFamilyV1"

    enum Transport: Sendable { case none, development, production }

    var transport: Transport {
        switch self {
        case .offline: .none
        case .developmentLab: .development
        case .productionPersonal: .production
        }
    }

    var zoneName: String {
        switch self {
        case .offline: ""
        case .developmentLab: Self.labZone
        case .productionPersonal: SyncBinding.personalZone
        }
    }

    static var compiled: Self {
        #if MILKTAP_PRODUCTION_CLOUD
        .productionPersonal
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
        guard !store.samples else { return false }
        switch self {
        case .offline: return false
        case .developmentLab: return store.fileURL.lastPathComponent == "fictional-lab.json"
        case .productionPersonal: return store.fileURL.lastPathComponent == "tracker.json"
        }
    }

    // Preparing or accepting a share is possible before this device binds.
    // Only a bound, opted-in store may exchange session records.
    func authorize(_ store: TrackerStore, binding: SyncBinding) throws {
        guard permits(store), binding.zoneName == zoneName else { throw CloudFailure.ineligible }
        try binding.validate()
    }

    func requireConsent(_ store: TrackerStore, binding: SyncBinding) throws {
        try authorize(store, binding: binding)
        let state = try store.read()
        guard !state.isSample, state.syncEnabled, state.ownerAccountID == binding.accountID,
              state.binding == binding else { throw CloudFailure.interrupted }
    }

    func check(_ records: [SyncRecord]) throws {
        guard self != .offline else { throw CloudFailure.ineligible }
        for row in records { try row.validate(samples: false) }
    }
}
