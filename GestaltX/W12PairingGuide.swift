// SPDX-License-Identifier: GPL-3.0-only
// W12 upstream pairing guides (LilaShift 5.0.0).
//
// Guidance only. LilaShift performs no device pairing and no
// notification-sound capture: there is no pairing backend and no
// device-console code in this app. The steps below mirror the
// upstream GestaltX v1.1.1 flow by huamidev (GPL-3.0) —
// DeviceConnectionView / DeviceConnectionModel for pairing and
// NotificationCaptureView / NotificationSoundCaptureModel for
// capture — so a user can follow them in the upstream app.
// Every step that needs another app or tool (the upstream app,
// LocalDevVPN) is flagged with needsExternalTool.
//
// Title and body strings are localization keys (English
// sentences); the view resolves them with L(_:) at render time.
// Keys are data, not L() literals, so the L()-literal scan in
// tests/LocalizationTests.py cannot see them; instead
// test_w12_guide_keys_exist in that file pins every key used
// here against Localizable.xcstrings.
import Foundation

/// One numbered step in a W12 upstream guide.
struct W12GuideStep: Identifiable, Equatable, Sendable {
    let id: String
    let titleKey: String
    let bodyKey: String
    /// True when the step cannot be done inside LilaShift and
    /// needs another app or tool: the upstream GestaltX app or
    /// LocalDevVPN. Tapping through Settings on this iPhone is
    /// not flagged: it is a step the user does by hand, not a tool.
    let needsExternalTool: Bool
}

/// One upstream guide: device pairing or notification-sound
/// capture.
struct W12Guide: Identifiable, Equatable, Sendable {
    let id: String
    let titleKey: String
    let introKey: String
    let steps: [W12GuideStep]
    let footerKey: String
}

enum W12PairingGuide {
    /// The upstream release these guides mirror. Bump only after
    /// re-checking every step against that release.
    static let upstreamVersion = "1.1.1"
    static let upstreamAuthor = "huamidev"

    /// LilaShift ships no pairing backend and no capture backend.
    static let performsPairing = false
    static let performsCapture = false

    static let all: [W12Guide] = [pairing, capture]

    /// Device pairing, mirroring upstream GestaltX v1.1.1
    /// DeviceConnectionView: Start Pairing in Tools → Device
    /// Pairing, open Developer Mode, tap Pair with GestaltX,
    /// enter the 6-digit code, and check the saved pairing record.
    static let pairing = W12Guide(
        id: "pairing",
        titleKey: "Device Pairing Guide",
        introKey: "Pairing connects this iPhone to the upstream app so it can obtain the paths it needs. LilaShift only explains the steps: pairing itself runs in upstream GestaltX v1.1.1, not in LilaShift.",
        steps: [
            W12GuideStep(
                id: "pairing-1",
                titleKey: "Start pairing in GestaltX",
                bodyKey: "In GestaltX v1.1.1, open Tools → Device Pairing and tap Start Pairing. The app broadcasts as GestaltX and waits for this iPhone to connect.",
                needsExternalTool: true),
            W12GuideStep(
                id: "pairing-2",
                titleKey: "Privacy & Security → Developer Mode",
                bodyKey: "On this iPhone, go to Settings, then Privacy & Security → Developer Mode.",
                needsExternalTool: false),
            W12GuideStep(
                id: "pairing-3",
                titleKey: "Tap Pair with GestaltX",
                bodyKey: "In Developer Mode, tap Pair with GestaltX.",
                needsExternalTool: false),
            W12GuideStep(
                id: "pairing-4",
                titleKey: "Enter the 6-digit code",
                bodyKey: "Enter the 6-digit code shown in the app, in the Dynamic Island, or in the notification.",
                needsExternalTool: false),
            W12GuideStep(
                id: "pairing-5",
                titleKey: "Check the pairing record",
                bodyKey: "When pairing finishes, the app shows this device's name and model and saves the pairing record. If the saved pairing file is missing, pair this iPhone again.",
                needsExternalTool: false),
        ],
        footerKey: "Pair once: the saved record is reused whenever the app needs the device console, including notification-sound capture. To remove it, use Forget Pairing in the upstream app.")

    /// Notification-sound capture, mirroring upstream GestaltX
    /// v1.1.1 NotificationCaptureView: pair first, connect the
    /// LocalDevVPN loopback tunnel, start capture from the App
    /// Audio Library, trigger a notification while capturing,
    /// then stop and review the captured sounds.
    static let capture = W12Guide(
        id: "capture",
        titleKey: "Notification Sound Capture Guide",
        introKey: "Capture listens to the device system log while a notification sound plays, and records which app played which sound file. LilaShift only explains the steps: capture itself runs in upstream GestaltX v1.1.1, not in LilaShift.",
        steps: [
            W12GuideStep(
                id: "capture-1",
                titleKey: "Pair this iPhone once",
                bodyKey: "Pair this iPhone first. Capture reads the saved pairing record, and it cannot start without it.",
                needsExternalTool: false),
            W12GuideStep(
                id: "capture-2",
                titleKey: "Open LocalDevVPN",
                bodyKey: "Open LocalDevVPN and wait until the loopback VPN tunnel connects. Capture checks the tunnel's RSD port (49152); an ordinary proxy VPN is not enough, and capture stops if the tunnel does not connect.",
                needsExternalTool: true),
            W12GuideStep(
                id: "capture-3",
                titleKey: "Start Capture",
                bodyKey: "In the upstream app, open Capture Notification Sounds from the App Audio Library, then tap Start Capture.",
                needsExternalTool: true),
            W12GuideStep(
                id: "capture-4",
                titleKey: "Trigger the notification",
                bodyKey: "While capture is running, let the app send you a notification so its sound plays. Only sounds that play while capturing are recorded.",
                needsExternalTool: false),
            W12GuideStep(
                id: "capture-5",
                titleKey: "Stop Capture",
                bodyKey: "Tap Stop Capture and review the list. Each entry shows the app and the sound file name with its location, such as Library/Sounds. A system default tone has no file to replace.",
                needsExternalTool: false),
        ],
        footerKey: "Apps that are not shown in the audio library can use this capture to obtain their notification-sound paths.")
}
