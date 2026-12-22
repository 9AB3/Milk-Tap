import CloudKit
import Foundation

enum InvitationStage: String, Equatable, Sendable {
    case queued, account, lookup, save, prepare, recover, cancel, accept

    var progress: String {
        switch self {
        case .queued: "Waiting for sync…"
        case .account: "Checking iCloud…"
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
}

/// Only fixed descriptions and CloudKit code numbers may leave this boundary.
/// Never retain an Error, lookup key, record, address, URL or server-supplied string.
struct InvitationFailure: Error, Equatable, Sendable {
    let stage: InvitationStage
    let message: String
    let details: String

    init(_ error: Error, stage: InvitationStage) {
        if let failure = error as? InvitationFailure {
            self = failure
            return
        }
        self.stage = stage
        let code = Self.serviceCode(error)
        let issue = Self.issue(for: error, code: code, stage: stage)
        message = issue.message
        let service = code.map { "CloudKit · CKError \($0.rawValue)\n" } ?? ""
        details = "Stage · \(stage.title)\n" + service + "Reason · \(issue.reason)"
    }

    /// Partial failures carry item identifiers as dictionary keys. Inspect
    /// only the error codes, preferring the cause over the batch rollback.
    private static func serviceCode(_ error: Error, depth: Int = 0) -> CKError.Code? {
        guard let ck = error as? CKError else { return nil }
        if ck.code == .partialFailure, depth < 3, let errors = ck.partialErrorsByItemID {
            for failure in errors.values {
                if let code = serviceCode(failure, depth: depth + 1),
                   code != .batchRequestFailed, code != .partialFailure { return code }
            }
        }
        return ck.code
    }

    static func isExistingShare(_ error: Error) -> Bool {
        guard let code = serviceCode(error) else { return false }
        return isExistingShare(code)
    }

    private static func isExistingShare(_ code: CKError.Code) -> Bool {
        if #available(iOS 26.0, *), code == .participantAlreadyInvited { return true }
        return [.alreadyShared, .serverRecordChanged, .tooManyParticipants].contains(code)
    }

    private typealias Issue = (reason: String, message: String)

    private static func issue(for error: Error, code: CKError.Code?, stage: InvitationStage) -> Issue {
        let missingZone = ("Private history unavailable",
                           "Your iCloud history is unavailable. Check iCloud and data in Settings, then try again.")
        let unavailable = ("iCloud unavailable", "iCloud is unavailable. Check your Apple Account in Settings and try again.")
        let wrongLink = ("Invitation unavailable",
                         "Check you’re using the invited Apple Account. Ask your partner to resend the private invitation.")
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
            case .invalidRecord, .conflict: return describe(.notReady)
            }
        }
        if let code {
            if isExistingShare(code) { return describe(.existing) }
            switch code {
            case .unknownItem, .invalidArguments:
                if stage == .lookup { return describe(code == .unknownItem ? .notFound : .invalidContact) }
                if stage == .accept { return wrongLink }
                if stage == .prepare || stage == .recover { return describe(.notReady) }
            case .notAuthenticated, .accountTemporarilyUnavailable, .serviceUnavailable, .zoneBusy, .requestRateLimited:
                return unavailable
            case .networkFailure, .networkUnavailable, .serverResponseLost:
                return ("Connection interrupted", "Couldn’t reach iCloud. Check your connection and try again.")
            case .quotaExceeded:
                return ("Storage full", "Your iCloud storage is full. Free some space and try again.")
            case .badContainer, .badDatabase, .missingEntitlement, .incompatibleVersion:
                return describe(.configuration)
            case .zoneNotFound, .userDeletedZone:
                return stage == .accept ? wrongLink : missingZone
            case .participantMayNeedVerification, .permissionFailure, .managedAccountRestricted:
                if stage == .accept { return wrongLink }
                return ("Permission denied",
                        "iCloud denied permission to share. Check this Apple Account’s iCloud access and sharing restrictions.")
            case .operationCancelled: return describe(.interrupted)
            default: break
            }
        }
        switch stage {
        case .queued: return describe(.interrupted)
        case .account: return unavailable
        case .lookup:
            return ("Lookup failed", "Couldn’t check this Apple Account. Confirm the email or phone number and try again.")
        case .save:
            return ("Save failed", "Couldn’t confirm the private invitation was created. Check for an existing invitation and try again.")
        case .prepare, .recover: return describe(.notReady)
        case .cancel: return ("Removal unconfirmed", "Couldn’t confirm that access ended. Check iCloud and try again.")
        case .accept: return wrongLink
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
            ("Existing share", "A partner or invitation already exists. Check sharing before sending another invitation.")
        case .noInvitation:
            ("No invitation", "No current invitation was found in iCloud. You can invite your partner again.")
        case .missingURL:
            ("Link unavailable", "iCloud hasn’t provided an invitation link yet. Wait a moment and try again.")
        case .notReady:
            ("Share unavailable", "Couldn’t verify the invitation with iCloud. Wait a moment and try again.")
        case .invalidShare:
            ("Share validation failed", "Couldn’t verify private access for one partner. Check sharing before trying again.")
        case .interrupted:
            ("Interrupted", "The request was interrupted. Check your connection and try again.")
        case .accountChanged:
            ("Account changed", "Your Apple Account changed. Reconnect with the original account before trying again.")
        case .configuration:
            ("Configuration error", "Sharing is unavailable in this build. Update Milk Tap or report the technical details in TestFlight.")
        case .paused:
            ("Sync paused", "Enable iCloud sync on this iPhone before inviting your partner.")
        case .timedOut:
            ("Timed out", "iCloud took too long to respond. Check your connection and try again.")
        }
    }
}
