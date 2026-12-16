// SPDX-License-Identifier: GPL-3.0-only
// Shared diagnostic discipline for the non-DVT chains (OTA and
// GestaltManager), generalised from the DVT engine's existing
// stage + mapping + four-state rules (see DVTError.swift and
// DVTTimeouts.swift). This file adds a mapping layer only: it
// does not change DVT behaviour, and it does not change any
// user-visible copy — OTA keeps rendering `OTAError`'s
// localised `errorDescription`, GestaltManager keeps rendering
// the failure's own message.
//
// THE DISCIPLINE (same rules as the DVT engine)
// ---------------------------------------------
// - Every failure carries a stage token, a semantic category,
//   and a four-state outcome.
// - A raw numeric code is preserved only when it is safe to
//   show: it must pass `LilaRawCode.validated` (optional minus
//   sign + ASCII digits, at most 12 characters). Server text,
//   URLs, response bodies and arbitrary exception strings are
//   never copied into a diagnostic record.
// - Unmapped failures are marked `isMapped == false` and keep
//   only the validated raw code; no semantic category is
//   invented for them.
// - Diagnostic records never carry pairing bytes, PINs,
//   private keys, device identifiers or tokens: the fields
//   below are the complete set, by construction.
//
// MAPPING TABLE (OTA)
// -------------------
//   invalidManifest        manifestVerify  failed     none
//   staleManifest          manifestFetch   failed     retry
//   downgradeBlocked       installPrepare  failed     none
//   unsignedManifest       manifestVerify  failed     none
//   signatureInvalid       manifestVerify  failed     none
//   checksumMismatch       packageVerify   failed     retry
//   packageIdentityMismatch packageVerify  failed     none
//   httpStatus(code)       manifestFetch   failed     retry   rawCode = code
//   network                manifestFetch   failed     checkNetwork
//   insufficientStorage    installPrepare  failed     freeStorage
//   fileTooLarge           download        failed     none
//   cancelled              download        cancelled  none
//   notOnWiFi              download        failed     connectWiFi
//   resourceCorrupted      packageVerify   failed     retry
//   io                     installPrepare  failed     retry
//
// GestaltManager failures (`GestaltFailure`) are free-form by
// design, so they map as unmapped records tagged with the
// caller's stage; the failure's own localisation key is kept
// as the message key and nothing else is copied across.
import Foundation

/// Four-state outcome shared by the non-DVT chains. Mirrors the
/// DVT engine's four-state rule (M16) with the states these
/// chains can actually produce.
enum LilaDiagnosticOutcome: String, Sendable, Equatable {
    case success
    case failed
    case timedOut
    case cancelled
}

/// One stage-tagged diagnostic record. All fields are safe to
/// log or display: stage/category/recovery are fixed tokens,
/// `messageKey` is a localisation key (never rendered server
/// text), and `rawCode` has passed numeric validation.
struct LilaDiagnostic: Sendable, Equatable {
    /// Stage token (an `OTAStage` / `GestaltStage` raw value).
    var stage: String
    /// Semantic category token, or the chain's generic
    /// unmapped category.
    var category: String
    /// Validated raw numeric code, when one exists.
    var rawCode: Int?
    /// False when the failure had no semantic mapping; the
    /// record then carries only stage + raw code.
    var isMapped: Bool
    var outcome: LilaDiagnosticOutcome
    /// Localisation key for the status line, when the chain
    /// uses key-based copy (GestaltManager). OTA renders its
    /// `errorDescription` directly and leaves this nil.
    var messageKey: String?
    /// Recovery-action token: retry / checkNetwork /
    /// connectWiFi / freeStorage / none.
    var recoveryAction: String

    /// Single-line, log-safe rendering: tokens and the numeric
    /// code only, never message text.
    var logLine: String {
        let code = rawCode.map(String.init) ?? "-"
        return "stage=\(stage) category=\(category) code=\(code) "
            + "mapped=\(isMapped) outcome=\(outcome.rawValue) recovery=\(recoveryAction)"
    }
}

/// Validation for raw numeric codes that may be shown to a
/// user or written to a log. Anything that is not a plain
/// integer token is rejected wholesale — never trimmed into
/// shape, never partially kept.
enum LilaRawCode {
    static func validated(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.count <= 12 else { return nil }
        var digits = trimmed
        if digits.hasPrefix("-") { digits.removeFirst() }
        guard !digits.isEmpty,
              digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(trimmed)
    }
}

// MARK: - OTA

/// Stages of the OTA chain, named after the work being done
/// when a failure surfaces.
enum OTAStage: String, Sendable, CaseIterable {
    case manifestFetch
    case manifestVerify
    case download
    case packageVerify
    case installPrepare
}

extension OTAError {
    /// The stage this error belongs to. Download-shaped errors
    /// raised during a manifest fetch still report their own
    /// shape; the stage names the phase whose failure the user
    /// is looking at for the common paths.
    var diagnosticStage: OTAStage {
        switch self {
        case .invalidManifest, .unsignedManifest, .signatureInvalid:
            return .manifestVerify
        case .staleManifest, .httpStatus, .network:
            return .manifestFetch
        case .checksumMismatch, .packageIdentityMismatch, .variantMismatch, .resourceCorrupted:
            return .packageVerify
        case .fileTooLarge, .cancelled, .notOnWiFi:
            return .download
        case .downgradeBlocked, .insufficientStorage, .io:
            return .installPrepare
        }
    }

    /// Semantic category token for this error (the case name).
    var diagnosticCategory: String {
        switch self {
        case .invalidManifest: return "invalidManifest"
        case .staleManifest: return "staleManifest"
        case .downgradeBlocked: return "downgradeBlocked"
        case .unsignedManifest: return "unsignedManifest"
        case .signatureInvalid: return "signatureInvalid"
        case .checksumMismatch: return "checksumMismatch"
        case .packageIdentityMismatch: return "packageIdentityMismatch"
        case .variantMismatch: return "variantMismatch"
        case .httpStatus: return "httpStatus"
        case .network: return "network"
        case .insufficientStorage: return "insufficientStorage"
        case .fileTooLarge: return "fileTooLarge"
        case .cancelled: return "cancelled"
        case .notOnWiFi: return "notOnWiFi"
        case .resourceCorrupted: return "resourceCorrupted"
        case .io: return "io"
        }
    }

    /// Recovery-action token for this error.
    var diagnosticRecoveryAction: String {
        switch self {
        case .staleManifest, .checksumMismatch, .httpStatus, .resourceCorrupted, .io:
            return "retry"
        case .network:
            return "checkNetwork"
        case .notOnWiFi:
            return "connectWiFi"
        case .insufficientStorage:
            return "freeStorage"
        default:
            return "none"
        }
    }

    /// The shared diagnostic record for this error. Only the
    /// HTTP status code is carried across as a raw code; the
    /// free-text payloads of `invalidManifest`, `network`,
    /// `resourceCorrupted` and `io` are deliberately dropped.
    var diagnostic: LilaDiagnostic {
        let rawCode: Int?
        if case .httpStatus(let code) = self {
            rawCode = code
        } else {
            rawCode = nil
        }
        let outcome: LilaDiagnosticOutcome
        if case .cancelled = self {
            outcome = .cancelled
        } else {
            outcome = .failed
        }
        return LilaDiagnostic(
            stage: diagnosticStage.rawValue,
            category: diagnosticCategory,
            rawCode: rawCode,
            isMapped: true,
            outcome: outcome,
            messageKey: nil,
            recoveryAction: diagnosticRecoveryAction)
    }
}

// MARK: - GestaltManager

/// Stages of the GestaltManager chain (document load, value
/// parsing, live read, lease-guarded write, artwork editing,
/// cache layout), plus `operation` for manager-level failures
/// reported through the generic failure funnel.
enum GestaltStage: String, Sendable, CaseIterable {
    case operation
    case documentLoad
    case valueParse
    case liveRead
    case leaseWrite
    case artworkEdit
    case cacheLayout
}

extension GestaltFailure {
    /// The shared diagnostic record for this failure.
    /// `GestaltFailure` is free-form, so the record is
    /// explicitly unmapped: it carries the caller's stage and
    /// the failure's own localisation key, and nothing else —
    /// in particular the rendered message is never copied in.
    func diagnostic(stage: GestaltStage, rawCode: Int? = nil) -> LilaDiagnostic {
        LilaDiagnostic(
            stage: stage.rawValue,
            category: "gestaltFailure",
            rawCode: rawCode,
            isMapped: false,
            outcome: .failed,
            messageKey: key,
            recoveryAction: "retry")
    }
}
