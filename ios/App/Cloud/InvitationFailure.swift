import CloudKit
import Foundation

enum InvitationStage: String, Equatable, Sendable {
    case queued, account, zone, lookup, save, prepare, recover, cancel, accept, sync

    var progress: String {
        switch self {
        case .queued: "Waiting for sync…"
        case .account: "Checking iCloud…"
        case .zone: "Checking private history…"
        case .sync: "Synchronising…"
        case .lookup: "Finding Apple Account…"
        case .save: "Creating private invitation…"
        case .prepare: "Preparing invitation…"
        case .recover: "Checking existing invitation…"
        case .cancel: "Cancelling invitation…"
        case .accept: "Accepting invitation…"
        }
    }

    var title: String {
        switch self {
        case .queued: "Waiting for sync"
        case .account: "iCloud access"
        case .zone: "Check record zone"
        case .sync: "Synchronise history"
        case .lookup: "Apple Account lookup"
        case .save: "Create invitation"
        case .prepare: "Prepare link"
        case .recover: "Recover invitation"
        case .cancel: "End access"
        case .accept: "Accept invitation"
        }
    }
}

enum InvitationContact: Equatable, Sendable {
    case email(String), phone(String)

    /// Check the shape only. Apple resolves the identity, including aliases.
    /// Never guess a country code or change the user's original text field.
    init(_ raw: String) throws {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, input.utf8.count <= 254 else { throw InvitationProblem.invalidContact }
        if input.contains("@") {
            let parts = input.split(separator: "@", omittingEmptySubsequences: false)
            let local = parts[0]
            guard parts.count == 2, !local.isEmpty, local.utf8.count <= 64,
                  local.first != ".", local.last != ".", !local.contains(".."),
                  local.allSatisfy({ $0.isLetter || $0.isNumber || ".!#$%&'*+-/=?^_`{|}~".contains($0) })
            else { throw InvitationProblem.invalidContact }
            let labels = parts[1].split(separator: ".", omittingEmptySubsequences: false)
            guard labels.count >= 2, let suffix = labels.last, suffix.count >= 2, suffix.contains(where: \.isLetter),
                  labels.allSatisfy({ label in
                      (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-" &&
                      label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
                  }) else { throw InvitationProblem.invalidContact }
            self = .email(input)
        } else {
            let international = input.first == "+"
            let number = input.dropFirst(international ? 1 : 0)
            let digits = number.filter { !" ().-\u{00A0}\u{202F}\u{2011}".contains($0) }
            guard (7...15).contains(digits.count), digits.allSatisfy({ $0.isASCII && $0.isNumber }),
                  !international || digits.first != "0" else { throw InvitationProblem.invalidContact }
            self = .phone((international ? "+" : "") + digits)
        }
    }
}

enum InvitationProblem: Error, Equatable, Sendable {
    case invalidContact, notFound, myself, existing, noInvitation, missingURL, notReady, invalidShare
    case interrupted, accountChanged, configuration, paused, timedOut
    case invalidZone, incorrectOwner, sharingUnsupported, invalidParticipant, invalidConfiguration, hierarchyConflict
}

/// Only fixed labels and recognised service codes leave this boundary. Neither
/// the UI nor the clipboard receives an Error, a dictionary key or a server string.
struct InvitationFailure: Error, Equatable, Sendable {
    enum Scope: String, Sendable {
        case privateDatabase = "Private", sharedDatabase = "Shared", container = "Container"
    }
    enum Record: String, Sendable {
        case share = "cloudkit.share", session = "MilkTapSession", head = "MilkTapHead"
        case feedingDay = "MilkTapFeedingDay", unspecified = ""
    }

    let stage: InvitationStage
    private(set) var message: String
    private(set) var details: String
    private(set) var isUnexplainedInvalidArguments = false
    private(set) var participantAccessDenied = false
    private(set) var needsAccountCheck = false

    /// Called only when an independent read found an existing record share.
    /// The original rejection and its diagnostic codes remain visible.
    func withHierarchyConflict() -> Self {
        guard isUnexplainedInvalidArguments else { return self }
        var result = self
        result.isUnexplainedInvalidArguments = false
        result.message = Self.describe(.hierarchyConflict).message
        result.details += "\nAdditional evidence · Existing shared hierarchy in the private zone"
        return result
    }

    init(_ error: Error, stage: InvitationStage, configuration: CloudConfiguration = .current,
         scope: Scope? = nil, record: Record? = nil) {
        if let failure = error as? InvitationFailure {
            self = failure
            return
        }
        self.stage = stage
        let context: (Scope, Record) = switch stage {
        case .queued, .account, .lookup: (.container, .unspecified)
        case .zone: (.privateDatabase, .unspecified)
        case .save, .prepare, .recover, .cancel: (.privateDatabase, .share)
        case .accept: (.sharedDatabase, .share)
        case .sync: (.sharedDatabase, .unspecified)
        }
        let environment: String = switch configuration.transport {
        case .production: "Production"
        case .development: "Development"
        case .none: "Offline"
        }
        let evidence = CloudEvidence(error)
        participantAccessDenied = evidence.participantAccessDenied
        needsAccountCheck = evidence.needsAccountCheck
        let issue = Self.issue(for: error, evidence: evidence, stage: stage, configuration: configuration)
        message = issue.message
        var lines = ["Stage · \(stage.title)", "Environment · \(environment)",
                     "Database · \((scope ?? context.0).rawValue)"]
        let type = record ?? context.1
        isUnexplainedInvalidArguments = stage == .save && type == .share &&
            (scope ?? context.0) == .privateDatabase && evidence.primary == .invalidArguments &&
            evidence.signature == nil && !evidence.networkFailure && !evidence.truncated
        if type != .unspecified { lines.append("Record type · \(type.rawValue)") }
        lines.append(contentsOf: evidence.codeLines)
        lines.append("Reason · \(issue.reason)")
        details = lines.joined(separator: "\n")
    }

    static func isExistingShare(_ error: Error) -> Bool {
        let evidence = CloudEvidence(error)
        guard !evidence.truncated, evidence.signature == nil, !evidence.networkFailure,
              let code = evidence.primary else { return false }
        return isExistingShare(code)
    }

    private static func isExistingShare(_ code: CKError.Code) -> Bool {
        if #available(iOS 26.0, *), code == .participantAlreadyInvited { return true }
        return [.alreadyShared, .serverRecordChanged, .tooManyParticipants].contains(code)
    }

    private typealias Issue = (reason: String, message: String)

    private static func issue(for error: Error, evidence: CloudEvidence, stage: InvitationStage,
                              configuration: CloudConfiguration) -> Issue {
        let missingZone = ("Invalid or missing record zone",
                           "Your iCloud history is unavailable. Check iCloud and data in Settings, then try again.")
        let unavailable = ("iCloud account unavailable", "iCloud is unavailable. Check your Apple Account in Settings and try again.")
        let wrongLink = ("Invitation unavailable",
                         "Check you’re using the invited Apple Account. Ask your partner to resend the private invitation.")
        let network = ("Network failure", "Couldn’t reach iCloud. Check your connection and try again.")
        if let problem = error as? InvitationProblem { return describe(problem) }
        if error is CancellationError { return describe(.interrupted) }
        if let failure = error as? CloudFailure {
            switch failure {
            case .wrongAccount: return describe(.accountChanged)
            case .signedOut, .unavailable: return unavailable
            case .ineligible: return describe(.configuration)
            case .privateZoneMissing: return missingZone
            case .alreadySharing: return describe(.existing)
            case .interrupted: return describe(.interrupted)
            case .removed, .invalidInvitation: return stage == .accept ? wrongLink : describe(.invalidShare)
            case .invalidRecord, .conflict:
                if stage == .sync {
                    return ("History exchange unconfirmed", "Couldn’t confirm the history update. Tap Sync now to try again.")
                }
                return describe(.notReady)
            }
        }

        // CKError 12 covers many kinds of invalid information. A missing
        // record type needs its own explicit signal from a CloudKit error.
        switch evidence.signature {
        case .shareType:
            return ("Missing cloudkit.share record type",
                    "iCloud reports that sharing isn’t set up for this build. Copy the technical details and send them to support.")
        case .schema:
            return (configuration == .productionPersonal ? "Missing production schema" : "Missing schema definition",
                    "iCloud reports that a required definition is unavailable. Copy the technical details and send them to support.")
        case .hierarchy: return describe(.hierarchyConflict)
        case .owner: return describe(.incorrectOwner)
        case .participant: return describe(.invalidParticipant)
        case .zone: return describe(.invalidZone)
        case .share: return describe(.invalidConfiguration)
        case nil: break
        }
        if let code = evidence.primary {
            if code == .serverRecordChanged && stage == .sync {
                return ("Record version conflict", "The history changed on another device. Tap Sync now to try again.")
            }
            if isExistingShare(code) { return describe(.existing) }
            switch code {
            case .unknownItem, .invalidArguments:
                if stage == .lookup {
                    if code == .unknownItem { return describe(.notFound) }
                    return ("Lookup rejected", describe(.invalidContact).message)
                }
                if stage == .accept { return wrongLink }
                if stage == .prepare || stage == .recover { return describe(.notReady) }
            case .notAuthenticated, .accountTemporarilyUnavailable: return unavailable
            case .serviceUnavailable, .zoneBusy, .requestRateLimited:
                return ("Service unavailable", "iCloud is busy. Wait a moment and try again.")
            case .networkFailure, .networkUnavailable, .serverResponseLost: return network
            case .quotaExceeded:
                return ("Storage full", "Your iCloud storage is full. Free some space and try again.")
            case .missingEntitlement:
                return ("Missing CloudKit entitlement", describe(.configuration).message)
            case .badContainer:
                return ("Unknown or unauthorised container", describe(.configuration).message)
            case .badDatabase, .incompatibleVersion:
                return describe(.configuration)
            case .zoneNotFound, .userDeletedZone:
                return stage == .accept ? (missingZone.0, wrongLink.1) : missingZone
            case .participantMayNeedVerification:
                return ("Participant verification required", wrongLink.1)
            case .permissionFailure, .managedAccountRestricted:
                return ("Permission failure", stage == .accept ? wrongLink.1 :
                        "iCloud denied permission to share. Check this Apple Account’s iCloud access and sharing restrictions.")
            case .operationCancelled: return describe(.interrupted)
            default: break
            }
        }
        if evidence.networkFailure { return network }
        let reason = evidence.hasCloudCode ? "Unknown CloudKit rejection" : "Unconfirmed operation"
        switch stage {
        case .queued: return describe(.interrupted)
        case .account: return (reason, unavailable.1)
        case .zone: return (reason, "Couldn’t verify the iCloud history. Check iCloud and try again.")
        case .lookup:
            return (reason, "Couldn’t check this Apple Account. Confirm the email or phone number and try again.")
        case .save:
            return (reason, "Couldn’t confirm the private invitation was created. Check for an existing invitation before retrying. If this continues, copy the technical details for support.")
        case .prepare, .recover: return (reason, describe(.notReady).message)
        case .cancel: return (reason, "Couldn’t confirm that access ended. Check iCloud and try again.")
        case .accept: return (reason, wrongLink.1)
        case .sync: return (reason, "Couldn’t sync the history. Check iCloud and tap Sync now.")
        }
    }

    private static func describe(_ problem: InvitationProblem) -> Issue {
        switch problem {
        case .invalidContact:
            ("Invalid contact", "Enter a valid Apple Account email address or phone number including the country code.")
        case .notFound:
            ("Account not found", "Apple Account not found. Check the email or phone number your partner uses for iCloud.")
        case .myself:
            ("Same account", "You can’t invite yourself. Enter your partner’s Apple Account email or phone number.")
        case .existing:
            ("Existing share conflict", "A partner or invitation already exists. Check sharing before sending another invitation.")
        case .noInvitation:
            ("No invitation", "No current invitation was found in iCloud. You can invite your partner again.")
        case .missingURL:
            ("Link unavailable", "iCloud hasn’t provided an invitation link yet. Wait a moment and try again.")
        case .notReady:
            ("Share unavailable", "Couldn’t verify the invitation with iCloud. Wait a moment and try again.")
        case .invalidShare, .invalidConfiguration:
            ("Invalid share configuration", "Couldn’t verify private access for one partner. Check sharing before trying again.")
        case .invalidParticipant:
            ("Invalid participant", "Couldn’t verify the invited partner. Confirm their Apple Account and try again.")
        case .hierarchyConflict:
            ("Existing shared hierarchy", "Part of this history is already shared separately. Copy the technical details for support before changing access.")
        case .incorrectOwner:
            ("Incorrect record owner", "Couldn’t verify the owner of this history. Check the Apple Account and sharing status.")
        case .invalidZone:
            ("Invalid record zone", "Couldn’t verify the iCloud history for sharing. Check iCloud and try again.")
        case .sharingUnsupported:
            ("Zone-wide sharing unavailable", "This iCloud history doesn’t support sharing. Copy the technical details for support.")
        case .interrupted:
            ("Interrupted", "The request was interrupted. Check your connection and try again.")
        case .accountChanged:
            ("Account changed", "Your Apple Account changed. Reconnect with the original account before trying again.")
        case .configuration:
            ("Configuration error", "Sharing is unavailable in this build. Update Milk Tap on both phones. If sharing still fails, contact support with the technical details.")
        case .paused:
            ("Sync paused", "Enable iCloud sync on this iPhone before inviting your partner.")
        case .timedOut:
            ("Timed out", "iCloud took too long to respond. Check your connection and try again.")
        }
    }
}

/// Read only specific NSError fields, including errors returned for individual
/// records. Retain no server strings. A generic numeric code alone cannot
/// distinguish missing schema, shared hierarchies or malformed arguments.
private struct CloudEvidence {
    enum Signature: Hashable {
        case shareType, schema, owner, participant, zone, share, hierarchy

        init?(_ text: String) {
            // Match whole diagnostics in known CloudKit fields. Never search
            // a dictionary dump or infer a problem just from "cloudkit.share".
            guard text.utf8.count < 1024 else { return nil }
            let line = text.lowercased().split { $0.isWhitespace || "'\":‘’“”".contains($0) }
                .joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: "."))
            switch line {
            case "invalid participant", "invalid share participant": self = .participant
            case "invalid record zone", "invalid zone id": self = .zone
            case "incorrect record owner", "invalid zone owner", "invalid record zone owner": self = .owner
            case "invalid share configuration", "invalid share record": self = .share
            case "record zone contains one or more shared hierarchies",
                 "cannot share a zone that contains shared hierarchies",
                 "record zone contains previously shared records": self = .hierarchy
            default:
                for type in ["cloudkit.share", "milktaphead", "milktapsession", "milktapfeedingday"] {
                    if ["did not find record type \(type)", "unknown record type \(type)",
                        "record type \(type) does not exist", "record type \(type) not found",
                        "cannot create new type \(type) in production schema",
                        "cannot create new record type \(type) in production schema"].contains(line) {
                        self = type == "cloudkit.share" ? .shareType : .schema
                        return
                    }
                }
                guard line.hasPrefix("cannot create new field "), line.hasSuffix(" in production schema") else { return nil }
                self = .schema
            }
        }
    }

    private var root: Int?
    private var codes = Set<Int>()
    private var otherCodes = Set<String>()
    private var signatures = Set<Signature>()
    private(set) var networkFailure = false
    private(set) var truncated = false

    var signature: Signature? { signatures.count == 1 ? signatures.first : nil }
    var hasCloudCode: Bool { !codes.isEmpty }
    var needsAccountCheck: Bool {
        codes.contains(CKError.Code.notAuthenticated.rawValue) &&
            !codes.contains(CKError.Code.accountTemporarilyUnavailable.rawValue)
    }
    var participantAccessDenied: Bool {
        // A batch rollback or outer partialFailure must never mask a denial
        // that would detach this participant on a single-record request.
        let access: [CKError.Code] = [.permissionFailure, .zoneNotFound, .userDeletedZone]
        return access.contains { codes.contains($0.rawValue) }
    }

    // Error dictionaries are unordered. Prefer a specific failure to the
    // rejection wrapper and transaction rollback, then break ties by code.
    var primary: CKError.Code? {
        func priority(_ code: CKError.Code) -> Int {
            switch code {
            case .partialFailure, .batchRequestFailed: 3
            case .serverRejectedRequest, .internalError: 2
            case .invalidArguments: 1
            default: 0
            }
        }
        return codes.compactMap { CKError.Code(rawValue: $0) }.min {
            (priority($0), $0.rawValue) < (priority($1), $1.rawValue)
        }
    }

    var codeLines: [String] {
        var lines: [String] = []
        let first = root ?? primary?.rawValue
        if let first { lines.append("CloudKit · " + Self.label(first)) }
        let remaining = codes.filter { $0 != first }.sorted().map(Self.label) + otherCodes.sorted()
        if !remaining.isEmpty { lines.append("Underlying · " + remaining.joined(separator: ", ")) }
        if truncated { lines.append("Additional errors omitted") }
        return lines
    }

    init(_ error: Error) {
        // Bound breadth and depth even for a cyclic or malformed error graph.
        // Skip an oversized collection as a whole rather than selecting a
        // random dictionary entry and presenting it as the sole failure.
        let limit = 256 // Includes nested failures for a batch of 80 sessions and its head.
        var queue = [(error as NSError, 0)]
        var visited = Set<ObjectIdentifier>()
        var index = 0
        while index < queue.count {
            let (item, depth) = queue[index]
            index += 1
            guard visited.insert(ObjectIdentifier(item)).inserted else { continue }
            inspect(item, isRoot: depth == 0)
            let info = item.userInfo
            var children: [Error] = []
            if let single = info[NSUnderlyingErrorKey] as? Error { children.append(single) }
            if let many = info[NSMultipleUnderlyingErrorsKey] as? [Error] {
                if many.count <= limit { children += many } else { truncated = true }
            }
            if let items = info[CKPartialErrorsByItemIDKey] as? [AnyHashable: Error] {
                if items.count <= limit { children += items.values } else { truncated = true }
            }
            guard !children.isEmpty else { continue }
            guard depth < 8, children.count + queue.count <= limit else {
                truncated = true
                continue
            }
            queue += children.map { ($0 as NSError, depth + 1) }
        }
    }

    private mutating func inspect(_ error: NSError, isRoot: Bool) {
        let code = error.code
        guard (-99_999...99_999).contains(code) else { return }
        switch error.domain {
        case CKErrorDomain:
            codes.insert(code)
            if isRoot { root = code }
        case "CKInternalErrorDomain":
            // The private numeric code can help Apple Support. Its meaning
            // is not a stable public API, so it never decides a diagnosis.
            otherCodes.insert("CKInternalError \(code)")
        case NSURLErrorDomain:
            otherCodes.insert("URLError \(code)")
            if [NSURLErrorTimedOut, NSURLErrorNotConnectedToInternet, NSURLErrorCannotFindHost,
                NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost,
                NSURLErrorDNSLookupFailed].contains(code) { networkFailure = true }
            return
        default: return
        }
        for key in [NSLocalizedDescriptionKey, NSLocalizedFailureReasonErrorKey, NSDebugDescriptionErrorKey,
                    "Server Description", "Server Message", "ServerErrorDescription", "CKErrorServerDescription"] {
            if let text = error.userInfo[key] as? String, let value = Signature(text) { signatures.insert(value) }
        }
    }

    private static func label(_ value: Int) -> String {
        let name = CKError.Code(rawValue: value).map(symbol) ?? "unknown"
        return "CKError \(value) (\(name))"
    }

    /// Explicit public symbols avoid interpolating CKError or NSError objects,
    /// whose descriptions may contain record values and account information.
    private static func symbol(_ code: CKError.Code) -> String {
        if #available(iOS 26.0, *), code == .participantAlreadyInvited { return "participantAlreadyInvited" }
        switch code {
        case .accountTemporarilyUnavailable: return "accountTemporarilyUnavailable"
        case .alreadyShared: return "alreadyShared"
        case .assetFileModified: return "assetFileModified"
        case .assetFileNotFound: return "assetFileNotFound"
        case .assetNotAvailable: return "assetNotAvailable"
        case .badContainer: return "badContainer"
        case .badDatabase: return "badDatabase"
        case .batchRequestFailed: return "batchRequestFailed"
        case .changeTokenExpired: return "changeTokenExpired"
        case .constraintViolation: return "constraintViolation"
        case .incompatibleVersion: return "incompatibleVersion"
        case .internalError: return "internalError"
        case .invalidArguments: return "invalidArguments"
        case .limitExceeded: return "limitExceeded"
        case .managedAccountRestricted: return "managedAccountRestricted"
        case .missingEntitlement: return "missingEntitlement"
        case .networkFailure: return "networkFailure"
        case .networkUnavailable: return "networkUnavailable"
        case .notAuthenticated: return "notAuthenticated"
        case .operationCancelled: return "operationCancelled"
        case .partialFailure: return "partialFailure"
        case .participantMayNeedVerification: return "participantMayNeedVerification"
        case .permissionFailure: return "permissionFailure"
        case .quotaExceeded: return "quotaExceeded"
        case .referenceViolation: return "referenceViolation"
        case .requestRateLimited: return "requestRateLimited"
        case .serverRecordChanged: return "serverRecordChanged"
        case .serverRejectedRequest: return "serverRejectedRequest"
        case .serverResponseLost: return "serverResponseLost"
        case .serviceUnavailable: return "serviceUnavailable"
        case .tooManyParticipants: return "tooManyParticipants"
        case .unknownItem: return "unknownItem"
        case .userDeletedZone: return "userDeletedZone"
        case .zoneBusy: return "zoneBusy"
        case .zoneNotFound: return "zoneNotFound"
        default: return "unknown"
        }
    }
}
