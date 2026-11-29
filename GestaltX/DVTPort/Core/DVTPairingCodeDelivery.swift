// SPDX-License-Identifier: GPL-3.0-only
// Pairing-code delivery: how the 6-digit code stays visible
// while the user is outside the app (audit §3.3).
//
// THE PROBLEM
// -----------
// Pairing happens in Settings, not in LilaShift: the user must
// leave the app to go to Settings → Privacy & Security →
// Developer Mode → Pair with <App>, and type the code there.
// A code that only exists inside the app is useless.
//
// THE CHOICE (this implementer, per the task's three options)
// ----------------------------------------------------------
// **Local-notification banner + auto-copy to clipboard**
// (plus the in-app code view that implementer two renders from
// the `onPIN` callback).
//
// Why this pair, and not the alternatives:
// - Live Activity / Dynamic Island: needs an ActivityKit
//   widget extension (a new target, validator work) and
//   `NSUserActivity` / ActivityKit plumbing. Stronger UX, but
//   out of scope for the engine implementer; the delivery
//   protocol below lets implementer two upgrade to it later
//   without touching the engine.
// - Picture-in-Picture code window: needs an
//   `AVPictureInPictureController` video pipeline for what is
//   really a static 6-digit string — heavy for the value.
// - Notification banner: the code is visible on the Lock
//   Screen and as a banner over Settings; no new entitlement
//   or capability is needed (local notifications only need the
//   user's one-time authorization, requested when pairing
//   starts; if denied, the clipboard + in-app view still work).
// - Clipboard: the user can paste the code into Settings
//   without memorising it (GeoPort's precedent). iOS shows the
//   system "pasted from" banner, so the copy is visible, not
//   silent. The clipboard is NOT cleared by the engine —
//   clearing the user's clipboard unasked would destroy
//   unrelated content; the code expires by itself (it is only
//   valid for this one pairing attempt) and is never persisted.
//
// The notification body is the six digits and nothing else:
// no device name, no account, no secret. The notification is
// withdrawn the moment pairing ends, whatever the outcome.
import Foundation
import UIKit
import UserNotifications

/// Delivers a live pairing code outside the app. The engine
/// calls `deliver` once per code (normally once per attempt)
/// and `withdraw` when the attempt ends.
protocol DVTPairingCodeDelivery: Sendable {
    func deliver(_ code: DVTPairingCode) async
    func withdraw() async
}

/// The default delivery: clipboard + local notification.
struct DVTDefaultCodeDelivery: DVTPairingCodeDelivery {
    private static let notificationID = "com.huami.gestultx.dvt.pairing-code"

    func deliver(_ code: DVTPairingCode) async {
        // Clipboard first: it works even when notifications
        // are denied, and it is what lets the user paste.
        await MainActor.run {
            UIPasteboard.general.string = code.displayString
        }
        // Notification banner: best effort. If the user has
        // not granted notification authorization, this silently
        // does nothing — the clipboard + in-app view remain.
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(
            options: [.alert, .sound])) ?? false
        guard granted else { return }
        let content = UNMutableNotificationContent()
        content.title = L(DVTStrings.Pairing.codeTitle)
        // The body is the code itself: visible on the Lock
        // Screen without opening anything.
        content.body = code.displayString
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: Self.notificationID,
            content: content,
            trigger: nil)
        try? await center.add(request)
    }

    func withdraw() async {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [Self.notificationID])
        center.removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
    }
}
