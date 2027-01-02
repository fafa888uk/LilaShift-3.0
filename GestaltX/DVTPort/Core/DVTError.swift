// SPDX-License-Identifier: GPL-3.0-only
// DVT error taxonomy (audit §5, B's M1–M16 table is authoritative).
//
// FOUR STATES (M16)
// -----------------
// Every mechanism reports one of four outcomes, and the UI must
// be able to show them distinctly:
//   .success          — advance to the next step.
//   .failed           — show the reason + the next action.
//   .timedOut         — "device / VPN did not respond" + retry.
//   .needsRePairing   — only for M6 PairVerifyFailed, M3
//                       InvalidHostID, and M8 alt_irk loss; the
//                       button goes straight to the pairing page.
// Three failure kinds MUST have different copy (M12): VPN not
// connected ≠ pairing invalid ≠ version incompatible. Merging
// them into one "pairing failed" string is forbidden.
//
// FFI ERROR MAPPING
// -----------------
// The FFI returns `(code, sub_code, message)` where `message` is
// the Rust `Debug` rendering of the error (variant name first).
// The code table below was verified against the pinned upstream
// `idevice` commit (c8fff6d7): `idevice/src/lib.rs`
// `IdeviceError::code()` / `sub_code()`, and
// `idevice/src/remote_pairing/errors.rs` `RemotePairingError::sub_code()`.
// Unknown (code, sub_code) pairs fall through to `.underlying`
// with the raw values — never to a guessed specific case.
import Foundation

/// The 16 matching mechanisms (audit §5.1). The engine reports
/// status per mechanism; the UI renders the four states.
enum DVTMechanism: String, Sendable, CaseIterable {
    case m1DiscoveryAuthTag = "M1"
    case m2UDIDMatch = "M2"
    case m3LockdownRecord = "M3"
    case m4LockdownPair = "M4"
    case m5HandshakeVersion = "M5"
    case m6PairVerify = "M6"
    case m7PairSetup = "M7"
    case m8PairableHostBroadcast = "M8"
    case m9TLSPSKTunnel = "M9"
    case m10RSDService = "M10"
    case m11DVTChannel = "M11"
    case m12VPNReturnRecheck = "M12"
    case m13KeepAliveRecovery = "M13"
    case m14Timeouts = "M14"
    case m15RecordDeviceMatch = "M15"
    case m16FourStateMapping = "M16"
}

/// The four states every mechanism must be able to report (M16).
enum DVTOutcome: String, Sendable {
    case success
    case failed
    case timedOut
    case needsRePairing
}

/// One mechanism's status: which mechanism, which of the four
/// states, and the localisation keys the UI renders for it.
/// Keys are defined in `DVTStrings.swift` (contract with
/// implementer two); no user-facing text lives in the engine.
struct DVTMechanismStatus: Sendable {
    let mechanism: DVTMechanism
    let outcome: DVTOutcome
    /// `dvt.*` key for the status line.
    let messageKey: String
    /// `dvt.*` key for the next-action line (button / hint).
    let recoveryKey: String
    /// The underlying engine error, if any (never contains
    /// secrets; see `DVTLogger`).
    let underlying: DVTError?
}

/// Every error the DVT engine can throw. Cases carry only
/// non-secret diagnostics (codes, service names, stage names).
/// Pairing bytes, PINs, private keys and full pairing
/// dictionaries NEVER appear in any case.
enum DVTError: Error, Sendable {
    /// M6: pair-verify signature rejected (FFI code 103,
    /// sub-code 5). The stored record no longer matches the
    /// device: re-pairing is required, and the old record must
    /// be kept until the new one is persisted (M7 order).
    case pairVerifyFailed
    /// M6: SRP authentication failed — wrong 6-digit code
    /// (FFI code 103, sub-code 6).
    case srpAuthFailed
    /// M6: device rejected the pairing (FFI code 103,
    /// sub-code 3).
    case pairingRejected
    /// M6: malformed pairing data (FFI code 103, sub-codes
    /// 1/2/4/7: bad TLV, bad base64, ChaCha failure).
    case malformedPairingData
    /// M3: the device does not recognise this host's HostID
    /// (FFI code 18, InvalidHostID). Needs a fresh trust
    /// pairing; in the on-device flow this surfaces as
    /// "record does not match this device".
    case hostIdentityMismatch
    /// M10: the RSD service table has no
    /// `com.apple.instruments.dtservicehub` (FFI code 21).
    /// On iOS 27.0.1 this may mean the DDI question (U-2):
    /// the service may not exist without a developer disk
    /// image. The UI must say the service was not found, not
    /// that pairing failed.
    case dvtServiceNotFound
    /// M10/U-2: the old-line developer disk image is not
    /// mounted (FFI code 29, ImageNotMounted).
    case developerDiskImageMissing
    /// M11: Developer Mode is off on the device (FFI code 24).
    /// The UI must point at Settings → Privacy & Security →
    /// Developer Mode. The app cannot read that switch itself.
    case developerModeNotEnabled
    /// M5: the handshake failed with no version-specific error.
    /// The library performs NO version check, so a version
    /// mismatch only ever shows up as a vague handshake failure
    /// or a hang (turned into a timeout by the call layer).
    /// This case is kept separate from pairing failures on
    /// purpose: the guidance is "may need a newer LilaShift /
    /// iOS version is incompatible", never "re-pair".
    case versionHandshakeFailed
    /// M9: TLS-PSK tunnel / CDTunnel failure (FFI code 101, or
    /// a socket error while the tunnel was being built).
    /// A tunnel failure is generally NOT a pairing expiry:
    /// the pairing record must NOT be deleted on this path.
    case tunnelFailed
    /// M12 step 1 / connect stage: the loopback service is not
    /// reachable at all (TCP refused / timed out at
    /// 10.7.0.1:49152). This is "VPN not connected", never
    /// "pairing invalid".
    case vpnUnreachable
    /// M13: the live session dropped (keep-alive re-set failed
    /// or the connection broke). Recovery is a full rebuild
    /// from M6, never a silent resume.
    case sessionLost
    /// M11: DVT channel failure (FFI code 105, e.g.
    /// UnknownChannel) or a channel open that never answered.
    case dvtChannelFailed
    /// The user cancelled (FFI code 27, or the pairing
    /// countdown expired and signalled the cancel token).
    case userCancelled
    /// A retry was refused because the previous pairing
    /// attempt's FFI call has not returned yet (fix14, E).
    /// The split accept has no cancel token: a call already in
    /// flight runs to completion, and starting a second accept
    /// on the same serial FFI queue would only queue behind it
    /// while the old broadcast is still up. The UI must say
    /// "the previous pairing is still winding down" and offer
    /// a re-check, never silently retry.
    case pairingRetryBlocked
    /// Bonjour publication failed before the device connected.
    case pairingPublication(DVTPairingPublishFailure)
    /// No pairing record is stored at all. Distinct from
    /// `pairVerifyFailed`: there is nothing to verify.
    case noPairingRecord
    /// A Swift call-layer timeout (audit §5.3): the FFI call
    /// never returned within the stage budget. The underlying
    /// call may still complete late; its result is discarded.
    case timedOut(stage: DVTStage, after: TimeInterval)
    /// A programming error (FFI codes 33/34: null or invalid
    /// argument passed to the FFI). Not a device state.
    case invalidArgument
    /// Anything else, with the raw FFI codes and the Rust
    /// `Debug` message. The message is an error description,
    /// never key material; it is logged at error level only.
    case underlying(code: Int32, subCode: Int32, message: String)

    /// Maps one FFI error to the engine taxonomy. `stage`
    /// disambiguates errors whose meaning depends on where they
    /// happened (a socket error before the tunnel exists is
    /// "VPN unreachable"; the same error on a live session is
    /// "session lost"). `serviceName` is only used for the
    /// service-not-found message context and is never a secret.
    static func fromFFI(
        code: Int32,
        subCode: Int32,
        message: String,
        stage: DVTStage
    ) -> DVTError {
        switch code {
        case 109: // IdeviceError::Timeout (FFI-side TCP connect)
            return .timedOut(stage: stage, after: stage.timeout)
        case 103: // IdeviceError::RemotePairing
            switch subCode {
            case 5: return .pairVerifyFailed
            case 6: return .srpAuthFailed
            case 3: return .pairingRejected
            case 1, 2, 4, 7: return .malformedPairingData
            default: return .underlying(code: code, subCode: subCode, message: message)
            }
        case 21: // ServiceNotFound
            return .dvtServiceNotFound
        case 29: // ImageNotMounted
            return .developerDiskImageMissing
        case 24: // DeveloperModeNotEnabled
            return .developerModeNotEnabled
        case 27: // CanceledByUser
            return .userCancelled
        case 18: // InvalidHostID
            return .hostIdentityMismatch
        case 13: // UnexpectedResponse — at handshake stages this is M5
            switch stage {
            case .rsdHandshake, .dtxHandshake, .openChannel:
                return .versionHandshakeFailed
            default:
                return .underlying(code: code, subCode: subCode, message: message)
            }
        case 105: // Dvt
            return .dvtChannelFailed
        case 101: // CdTunnel
            return .tunnelFailed
        case 1, 22: // Socket / DeviceNotFound
            switch stage {
            case .pairVerify, .tunnelCreate, .loopbackProbe:
                return .vpnUnreachable
            default:
                return .sessionLost
            }
        case 17, 19: // SessionInactive / NoEstablishedConnection
            switch stage {
            case .pairVerify, .tunnelCreate:
                return .vpnUnreachable
            default:
                return .sessionLost
            }
        case 33, 34: // FfiInvalidArg / FfiInvalidString
            return .invalidArgument
        default:
            return .underlying(code: code, subCode: subCode, message: message)
        }
    }

    /// Which mechanism this error belongs to, for the four-state
    /// reporting (M16). Used by the session to build
    /// `DVTMechanismStatus` values.
    var mechanism: DVTMechanism {
        switch self {
        case .pairVerifyFailed, .srpAuthFailed, .pairingRejected,
             .malformedPairingData, .noPairingRecord:
            return .m6PairVerify
        case .hostIdentityMismatch:
            return .m3LockdownRecord
        case .dvtServiceNotFound, .developerDiskImageMissing:
            return .m10RSDService
        case .developerModeNotEnabled, .dvtChannelFailed:
            return .m11DVTChannel
        case .versionHandshakeFailed:
            return .m5HandshakeVersion
        case .tunnelFailed:
            return .m9TLSPSKTunnel
        case .vpnUnreachable:
            return .m12VPNReturnRecheck
        case .sessionLost:
            return .m13KeepAliveRecovery
        case .userCancelled:
            return .m7PairSetup
        case .pairingRetryBlocked, .pairingPublication:
            return .m7PairSetup
        case .timedOut:
            return .m14Timeouts
        case .invalidArgument, .underlying:
            return .m16FourStateMapping
        }
    }

    /// The four-state outcome for this error (M16).
    var outcome: DVTOutcome {
        switch self {
        case .timedOut:
            return .timedOut
        case .pairVerifyFailed, .hostIdentityMismatch:
            return .needsRePairing
        default:
            return .failed
        }
    }

    var isPairingPublicationFailure: Bool {
        if case .pairingPublication = self { return true }
        return false
    }

    /// Localisation keys for the status line / next action.
    /// Defined in `DVTStrings.swift`; implementer two owns the
    /// localised values.
    var messageKey: String {
        switch self {
        case .pairVerifyFailed: return DVTStrings.Error.pairVerifyFailed
        case .srpAuthFailed: return DVTStrings.Error.srpAuthFailed
        case .pairingRejected: return DVTStrings.Error.pairingRejected
        case .malformedPairingData: return DVTStrings.Error.malformedPairingData
        case .hostIdentityMismatch: return DVTStrings.Error.hostIdentityMismatch
        case .dvtServiceNotFound: return DVTStrings.Error.dvtServiceNotFound
        case .developerDiskImageMissing: return DVTStrings.Error.developerDiskImageMissing
        case .developerModeNotEnabled: return DVTStrings.Error.developerModeNotEnabled
        case .versionHandshakeFailed: return DVTStrings.Error.versionHandshakeFailed
        case .tunnelFailed: return DVTStrings.Error.tunnelFailed
        case .vpnUnreachable: return DVTStrings.Error.vpnUnreachable
        case .sessionLost: return DVTStrings.Error.sessionLost
        case .dvtChannelFailed: return DVTStrings.Error.dvtChannelFailed
        case .userCancelled: return DVTStrings.Error.userCancelled
        case .pairingRetryBlocked: return DVTStrings.Error.pairingRetryBlocked
        case let .pairingPublication(failure):
            return failure.isPermissionDenied ? DVTStrings.Error.pairingNetworkDenied : DVTStrings.Error.pairingPublishFailed
        case .noPairingRecord: return DVTStrings.Error.noPairingRecord
        case .timedOut: return DVTStrings.Error.timedOut
        case .invalidArgument: return DVTStrings.Error.invalidArgument
        case .underlying: return DVTStrings.Error.underlying
        }
    }

    var recoveryKey: String {
        switch self {
        case .pairVerifyFailed: return DVTStrings.Recovery.pairVerifyFailed
        case .srpAuthFailed: return DVTStrings.Recovery.srpAuthFailed
        case .pairingRejected: return DVTStrings.Recovery.pairingRejected
        case .malformedPairingData: return DVTStrings.Recovery.malformedPairingData
        case .hostIdentityMismatch: return DVTStrings.Recovery.hostIdentityMismatch
        case .dvtServiceNotFound: return DVTStrings.Recovery.dvtServiceNotFound
        case .developerDiskImageMissing: return DVTStrings.Recovery.developerDiskImageMissing
        case .developerModeNotEnabled: return DVTStrings.Recovery.developerModeNotEnabled
        case .versionHandshakeFailed: return DVTStrings.Recovery.versionHandshakeFailed
        case .tunnelFailed: return DVTStrings.Recovery.tunnelFailed
        case .vpnUnreachable: return DVTStrings.Recovery.vpnUnreachable
        case .sessionLost: return DVTStrings.Recovery.sessionLost
        case .dvtChannelFailed: return DVTStrings.Recovery.dvtChannelFailed
        case .userCancelled: return DVTStrings.Recovery.userCancelled
        case .pairingRetryBlocked: return DVTStrings.Recovery.pairingRetryBlocked
        case let .pairingPublication(failure):
            if failure.isMissingConfiguration { return DVTStrings.Recovery.pairingBonjourConfiguration }
            return DVTStrings.Recovery.pairingLocalNetwork
        case .noPairingRecord: return DVTStrings.Recovery.noPairingRecord
        case .timedOut: return DVTStrings.Recovery.timedOut
        case .invalidArgument: return DVTStrings.Recovery.invalidArgument
        case .underlying: return DVTStrings.Recovery.underlying
        }
    }

    /// Compact, non-secret label for logs (the page uses the
    /// trimmed `pageDiagnosticLabel` below). The `.underlying`
    /// case keeps the raw FFI codes and the Rust `Debug`
    /// message (an error description, never key material —
    /// see the file header), so a failure seen on a real
    /// device can be attributed without a debugger attached.
    var diagnosticLabel: String {
        switch self {
        case .pairVerifyFailed: return "pairVerifyFailed"
        case .srpAuthFailed: return "srpAuthFailed"
        case .pairingRejected: return "pairingRejected"
        case .malformedPairingData: return "malformedPairingData"
        case .hostIdentityMismatch: return "hostIdentityMismatch"
        case .dvtServiceNotFound: return "dvtServiceNotFound"
        case .developerDiskImageMissing: return "developerDiskImageMissing"
        case .developerModeNotEnabled: return "developerModeNotEnabled"
        case .versionHandshakeFailed: return "versionHandshakeFailed"
        case .tunnelFailed: return "tunnelFailed"
        case .vpnUnreachable: return "vpnUnreachable"
        case .sessionLost: return "sessionLost"
        case .dvtChannelFailed: return "dvtChannelFailed"
        case .userCancelled: return "userCancelled"
        case .pairingRetryBlocked: return "pairingRetryBlocked"
        case .pairingPublication: return "pairingPublication"
        case .noPairingRecord: return "noPairingRecord"
        case let .timedOut(stage, after):
            return "timedOut(stage: \(stage), after: \(after)s)"
        case .invalidArgument: return "invalidArgument"
        case let .underlying(code, subCode, message):
            return "ffi \(code)/\(subCode): \(message)"
        }
    }

    /// The page-safe form of `diagnosticLabel`: identical for
    /// the named cases, but `.underlying` shows only the raw
    /// FFI codes. The full Rust `Debug` message stays in the
    /// error-level log (its original contract — see the case
    /// comment above); a screenshot of the page must not become
    /// a second channel for text this side cannot audit.
    var pageDiagnosticLabel: String {
        switch self {
        case let .underlying(code, subCode, _):
            // Negative codes are the unknown sentinel for
            // errors that never crossed the FFI boundary.
            if code < 0 { return "ffi unknown" }
            return "ffi \(code)/\(subCode)"
        default:
            // Named cases that `fromFFI` maps from one fixed
            // FFI code (or one fixed code family) carry that
            // code here too, so a page screenshot attributes
            // the failure to the same code the log line names.
            // Stage-dependent cases (vpnUnreachable /
            // sessionLost / timedOut) and purely local cases
            // keep the bare name — no single code is honest
            // for them.
            if let ffi = Self.fixedFFICode(for: self) {
                return "\(diagnosticLabel) (ffi \(ffi))"
            }
            return diagnosticLabel
        }
    }

    /// The fixed FFI code (or code family) a named case is
    /// built from in `fromFFI`, for `pageDiagnosticLabel`.
    /// Keep this table in step with `fromFFI` above.
    private static func fixedFFICode(for error: DVTError) -> String? {
        switch error {
        case .pairVerifyFailed: return "103/5"
        case .srpAuthFailed: return "103/6"
        case .pairingRejected: return "103/3"
        case .malformedPairingData: return "103/1|2|4|7"
        case .hostIdentityMismatch: return "18"
        case .dvtServiceNotFound: return "21"
        case .developerDiskImageMissing: return "29"
        case .developerModeNotEnabled: return "24"
        case .versionHandshakeFailed: return "13"
        case .tunnelFailed: return "101"
        case .dvtChannelFailed: return "105"
        case .userCancelled: return "27"
        case .invalidArgument: return "33|34"
        default: return nil
        }
    }

    /// Builds the per-mechanism status for this error.
    func status() -> DVTMechanismStatus {
        DVTMechanismStatus(
            mechanism: mechanism,
            outcome: outcome,
            messageKey: messageKey,
            recoveryKey: recoveryKey,
            underlying: self)
    }
}
