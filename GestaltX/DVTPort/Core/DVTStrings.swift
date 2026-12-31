// SPDX-License-Identifier: GPL-3.0-only
// `dvt.*` localisation key contract (implementer two owns the values).
//
// The engine never contains user-facing text: every message and
// recovery hint it can produce is a `dvt.*` key listed here.
// Implementer two MUST define all of these keys in
// `localization/*.json` + `GestaltX/Localizable.xcstrings`
// (via `scripts/generate_localization.py`, twice-run idempotent)
// before the DVT page ships; the localisation tests fail on a
// missing key. Key names are fixed by this file: rename a key
// only by updating this file and the JSON together.
//
// Key naming rules (audit §6.4 + D §1): `dvt.` prefix, all
// literals, no format placeholders built by string
// interpolation in the engine (the UI composes values with
// `String(format:)` at the call site, as the rest of the app
// does — `L()` has no format variant).
import Foundation

/// The `dvt.*` keys the DVT engine references. Values are key
/// names, not localised text.
enum DVTStrings {
    /// Status-line keys, one per `DVTError` case.
    enum Error {
        static let pairVerifyFailed = "dvt.error.pair_verify_failed"
        static let srpAuthFailed = "dvt.error.srp_auth_failed"
        static let pairingRejected = "dvt.error.pairing_rejected"
        static let malformedPairingData = "dvt.error.malformed_pairing_data"
        static let hostIdentityMismatch = "dvt.error.host_identity_mismatch"
        static let dvtServiceNotFound = "dvt.error.dvt_service_not_found"
        static let developerDiskImageMissing = "dvt.error.developer_disk_image_missing"
        static let developerModeNotEnabled = "dvt.error.developer_mode_not_enabled"
        static let versionHandshakeFailed = "dvt.error.version_handshake_failed"
        static let tunnelFailed = "dvt.error.tunnel_failed"
        static let vpnUnreachable = "dvt.error.vpn_unreachable"
        static let sessionLost = "dvt.error.session_lost"
        static let dvtChannelFailed = "dvt.error.dvt_channel_failed"
        static let userCancelled = "dvt.error.user_cancelled"
        static let pairingRetryBlocked = "dvt.error.pairing_retry_blocked"
        static let pairingPublishFailed = "dvt.error.pairing_publish_failed"
        static let pairingNetworkDenied = "dvt.error.pairing_network_denied"
        static let noPairingRecord = "dvt.error.no_pairing_record"
        static let timedOut = "dvt.error.timed_out"
        static let invalidArgument = "dvt.error.invalid_argument"
        static let underlying = "dvt.error.underlying"
    }

    /// Next-action / recovery keys, one per `DVTError` case.
    /// The recovery line is what the button or hint under the
    /// status line says (e.g. "go to pairing", "open
    /// LocalDevVPN", "retry"). The three failure kinds MUST
    /// stay distinct here: VPN-not-connected, pairing-invalid
    /// and version-incompatible have different recovery keys.
    enum Recovery {
        static let pairVerifyFailed = "dvt.recovery.pair_verify_failed"
        static let srpAuthFailed = "dvt.recovery.srp_auth_failed"
        static let pairingRejected = "dvt.recovery.pairing_rejected"
        static let malformedPairingData = "dvt.recovery.malformed_pairing_data"
        static let hostIdentityMismatch = "dvt.recovery.host_identity_mismatch"
        static let dvtServiceNotFound = "dvt.recovery.dvt_service_not_found"
        static let developerDiskImageMissing = "dvt.recovery.developer_disk_image_missing"
        static let developerModeNotEnabled = "dvt.recovery.developer_mode_not_enabled"
        static let versionHandshakeFailed = "dvt.recovery.version_handshake_failed"
        static let tunnelFailed = "dvt.recovery.tunnel_failed"
        static let vpnUnreachable = "dvt.recovery.vpn_unreachable"
        static let sessionLost = "dvt.recovery.session_lost"
        static let dvtChannelFailed = "dvt.recovery.dvt_channel_failed"
        static let userCancelled = "dvt.recovery.user_cancelled"
        static let pairingRetryBlocked = "dvt.recovery.pairing_retry_blocked"
        static let pairingLocalNetwork = "dvt.recovery.pairing_local_network"
        static let pairingBonjourConfiguration = "dvt.recovery.pairing_bonjour_configuration"
        static let noPairingRecord = "dvt.recovery.no_pairing_record"
        static let timedOut = "dvt.recovery.timed_out"
        static let invalidArgument = "dvt.recovery.invalid_argument"
        static let underlying = "dvt.recovery.underlying"
    }

    /// Session / pairing status lines (not errors).
    enum Status {
        static let idle = "dvt.status.idle"
        static let pairing = "dvt.status.pairing"
        static let verifying = "dvt.status.verifying"
        static let connecting = "dvt.status.connecting"
        static let handshaking = "dvt.status.handshaking"
        static let openingChannel = "dvt.status.opening_channel"
        static let simulating = "dvt.status.simulating"
        static let clearing = "dvt.status.clearing"
        static let disconnected = "dvt.status.disconnected"
        /// Shown while the session rebuilds after a disconnect
        /// (stage 7, §8.4): the automatic once-only rebuild or a
        /// manual rebuild, not a fresh start.
        static let recovering = "dvt.status.recovering"
        /// Shown while the session-level confirmation is pending.
        static let confirmationPending = "dvt.status.confirmation_pending"
        /// Shown when the own-location-manager read-back did not
        /// confirm the simulated coordinate. Must NOT claim the
        /// map moved.
        static let confirmationUnconfirmed = "dvt.status.confirmation_unconfirmed"
        static let confirmationConfirmed = "dvt.status.confirmation_confirmed"
    }

    /// Pairing-flow copy (code display, countdown, Settings steps).
    enum Pairing {
        static let codeTitle = "dvt.pairing.code_title"
        static let codeHint = "dvt.pairing.code_hint"
        static let countdown = "dvt.pairing.countdown"
        static let cancel = "dvt.pairing.cancel"
        static let startTitle = "dvt.pairing.start_title"
        static let startHint = "dvt.pairing.start_hint"

        /// fix14 (5.1.1), F: the four pairing phases, each with
        /// its own copy — never one shared "waiting" line.
        static let phaseWaiting = "dvt.pairing.phase_waiting"
        static let phaseConnected = "dvt.pairing.phase_connected"
        static let phaseUnresponsive = "dvt.pairing.phase_unresponsive"
        static let phaseUnresponsiveHint = "dvt.pairing.phase_unresponsive_hint"
        static let timeoutNoConnection = "dvt.pairing.timeout_no_connection"
        static let timeoutConnected = "dvt.pairing.timeout_connected"
        static let timeoutCodeDelivered = "dvt.pairing.timeout_code_delivered"
        /// fix14 (5.1.1), C: shown when notification banners
        /// were refused, so the user knows to use the in-app
        /// code or the clipboard instead.
        static let notificationDenied = "dvt.pairing.notification_denied"
        /// fix14 (5.1.1), E: shown when a retry is refused
        /// because the previous accept has not returned yet.
        static let retryBlocked = "dvt.pairing.retry_blocked"
        static let retryBlockedRecheck = "dvt.pairing.retry_blocked_recheck"
        static let retryButton = "dvt.pairing.retry_button"
        /// fix14 (5.1.1), D: in-app diagnostics viewer/export.
        static let diagnosticsTitle = "dvt.pairing.diagnostics_title"
        static let diagnosticsEmpty = "dvt.pairing.diagnostics_empty"
        static let diagnosticsExport = "dvt.pairing.diagnostics_export"
        /// fix16 (5.1.1): BGContinuedProcessingTaskRequest
        /// title/subtitle (the iOS 26 SDK requires them); shown
        /// by the system while the pairing keep-alive runs in
        /// the background.
        static let keepaliveTitle = "dvt.pairing.keepalive_title"
        static let keepaliveSubtitle = "dvt.pairing.keepalive_subtitle"
        /// The pairing host exists only while an attempt is open;
        /// the pairing page states which side of that window it
        /// is on, so the leftover Settings entry (next constant)
        /// is never mistaken for a live endpoint.
        static let hostIdle = "dvt.pairing.host_idle"
        static let hostWaiting = "dvt.pairing.host_waiting"
        /// After-pairing note for the completion card: the
        /// Settings → Developer Mode entry is inert outside the
        /// pairing window and its interruption message is normal.
        static let settingsEntryNote = "After pairing, Settings → Developer Mode keeps a LilaShift entry: it only works while LilaShift is waiting for a pairing connection inside the app. Tapping it at any other time shows a connection-interrupted message — that is normal, ignore it; every device service starts from inside LilaShift."
    }

    /// Honesty copy the DVT page must show (audit §6.3/§11):
    /// developer simulation is detectable, and some apps refuse it.
    enum Honesty {
        static let simulatedBySoftware = "dvt.honesty.simulated_by_software"
        static let appsMayRefuse = "dvt.honesty.apps_may_refuse"
        static let mapNotProof = "dvt.honesty.map_not_proof"
    }
}
