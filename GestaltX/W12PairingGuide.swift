// SPDX-License-Identifier: GPL-3.0-only
// W12 pairing & capture guides (LilaShift 5.0.0; rewritten
// 55000020).
//
// These guides now describe LilaShift's OWN flows. Pairing is
// performed by this app: the DVTPort subsystem broadcasts
// LilaShift as the RemotePairing host (DVTPairableHost), the
// user finishes in Settings → Developer Mode, and the record
// is persisted by DVTPairingStore in the device-only Keychain.
// Capture lives in this app too: the capture page in the App
// Audio Library runs the pairing-record, tunnel and
// log-service checks through the same DVTPort chain
// (NotificationSoundCapture.swift). One honest limit remains
// and the capture guide states it in its own steps: the
// bundled idevice FFI cannot open the device log channel yet,
// so a capture run ends at that check with the reason shown —
// nothing is recorded and nothing pretends otherwise.
//
// Historical note: the original guide text mirrored the
// upstream GestaltX v1.1.1 flow by huamidev (GPL-3.0) —
// DeviceConnectionView / NotificationCaptureView — back when
// LilaShift had no pairing or capture backend of its own.
// That is no longer true for pairing, tunnel and checks, so
// the steps were rewritten; no step sends the user to another
// app except LocalDevVPN, whose loopback tunnel the device
// services genuinely run over (flagged needsExternalTool).
//
// Title and body strings are localization keys (English
// sentences); the view resolves them with L(_:) at render time.
// Keys are data, not L() literals, so the L()-literal scan in
// tests/LocalizationTests.py cannot see them; instead
// test_w12_guide_keys_exist in that file pins every key used
// here against Localizable.xcstrings.
import Foundation

/// One numbered step in a W12 guide.
struct W12GuideStep: Identifiable, Equatable, Sendable {
    let id: String
    let titleKey: String
    let bodyKey: String
    /// True when the step cannot be done inside LilaShift and
    /// needs another app or tool (LocalDevVPN). Tapping through
    /// Settings on this iPhone is not flagged: it is a step the
    /// user does by hand, not a tool.
    let needsExternalTool: Bool
}

/// One guide: device pairing or notification-sound capture,
/// both in LilaShift's own flow.
struct W12Guide: Identifiable, Equatable, Sendable {
    let id: String
    let titleKey: String
    let introKey: String
    let steps: [W12GuideStep]
    let footerKey: String
}

enum W12PairingGuide {
    /// Pairing IS performed by LilaShift (DVTPort: pairable
    /// host broadcast + DVTPairingStore). Pinned by
    /// W12PairingGuideTests so the guide can never drift back
    /// into claiming otherwise.
    static let performsPairing = true

    /// Capture is NOT end-to-end yet: the capture page runs
    /// the pairing, tunnel and log-service checks in this app,
    /// but the bundled idevice FFI exposes no device log
    /// channel, so no sound has ever been captured by it. This
    /// stays false until `openLogStream` really opens the
    /// channel — see NotificationSoundCapture.swift.
    static let performsCapture = false

    static let all: [W12Guide] = [pairing, capture]

    /// Device pairing, LilaShift's own DVTPort flow: start
    /// pairing on the DVT Virtual Location page, open
    /// Developer Mode, tap Pair with App and choose LilaShift,
    /// enter the 6-digit code, and check the saved pairing
    /// record.
    static let pairing = W12Guide(
        id: "pairing",
        titleKey: "Device Pairing Guide",
        introKey: "Pairing connects this iPhone to LilaShift itself, so LilaShift can open the device services it needs over the selected local loopback. Pairing runs in LilaShift: start it on the DVT Virtual Location page, finish it in Settings, and the record is saved in the Keychain.",
        steps: [
            W12GuideStep(
                id: "pairing-1",
                titleKey: "Start pairing in LilaShift",
                bodyKey: "In LilaShift, open the DVT Virtual Location page and tap Pair with This Device. LilaShift broadcasts as the pairing host and waits for this iPhone to connect.",
                needsExternalTool: false),
            W12GuideStep(
                id: "pairing-2",
                titleKey: "Privacy & Security → Developer Mode",
                bodyKey: "On this iPhone, go to Settings, then Privacy & Security → Developer Mode.",
                needsExternalTool: false),
            W12GuideStep(
                id: "pairing-3",
                titleKey: "Tap Pair with App and choose LilaShift",
                bodyKey: "In Developer Mode, tap Pair with App and choose LilaShift.",
                needsExternalTool: false),
            W12GuideStep(
                id: "pairing-4",
                titleKey: "Enter the 6-digit code",
                bodyKey: "Enter the 6-digit code shown in LilaShift, in the Dynamic Island, or in the notification.",
                needsExternalTool: false),
            W12GuideStep(
                id: "pairing-5",
                titleKey: "Check the pairing record",
                bodyKey: "When pairing finishes, the DVT page shows this device's name and model and saves the pairing record in the Keychain. If the saved pairing record is missing, pair this iPhone again.",
                needsExternalTool: false),
        ],
        footerKey: "Pair once: LilaShift reuses the saved record whenever a device service needs the tunnel, including notification-sound capture. To remove it, use Forget Pairing on the DVT Virtual Location page. After pairing, Settings → Developer Mode keeps a LilaShift entry: it only works while LilaShift is waiting for a pairing connection inside the app. Tapping it at any other time shows a connection-interrupted message — that is normal, ignore it; every device service starts from inside LilaShift.")

    /// Notification-sound capture, LilaShift's own flow: pair
    /// first, check the selected local loopback, open
    /// Capture Notification Sounds from the App Audio Library,
    /// start capture, trigger a notification while capturing,
    /// then stop and review the captured sounds. The intro and
    /// the Start Capture step state the current log-channel
    /// limit plainly.
    static let capture = W12Guide(
        id: "capture",
        titleKey: "Notification Sound Capture Guide",
        introKey: "Capture listens to the device system log while a notification sound plays, and records which app played which sound file for the App Audio Library. The checks run in LilaShift; on this build the device log channel is not yet available, so the capture page runs the pairing, tunnel and service checks and then stops with that reason shown — it never pretends a sound was captured.",
        steps: [
            W12GuideStep(
                id: "capture-1",
                titleKey: "Pair this iPhone once",
                bodyKey: "Pair this iPhone in LilaShift first (see the Device Pairing Guide). Capture reads the saved pairing record, and it cannot start without it.",
                needsExternalTool: false),
            W12GuideStep(
                id: "capture-2",
                titleKey: "Check the local loopback",
                bodyKey: "In DVT Virtual Location, start the built-in loopback if available, or connect your selected loopback. Capture checks RSD port 49152; an ordinary proxy VPN is not enough.",
                needsExternalTool: false),
            W12GuideStep(
                id: "capture-3",
                titleKey: "Open Capture Notification Sounds",
                bodyKey: "In LilaShift, open the App Audio Library and tap the capture button in the toolbar to open Capture Notification Sounds.",
                needsExternalTool: false),
            W12GuideStep(
                id: "capture-4",
                titleKey: "Start Capture",
                bodyKey: "Tap Start Capture. The page checks the pairing record, the tunnel and the device log service in order; if the log channel is not available it stops and shows why, and records nothing.",
                needsExternalTool: false),
            W12GuideStep(
                id: "capture-5",
                titleKey: "Stop Capture",
                bodyKey: "While capture is running, let the app send you a notification so its sound plays, then tap Stop Capture and review the list. Each entry shows the app and the sound file name with its location, such as Library/Sounds. A system default tone has no file to replace.",
                needsExternalTool: false),
        ],
        footerKey: "Apps that are not shown in the audio library can use this capture to obtain their notification-sound paths once the log channel is available.")
}
