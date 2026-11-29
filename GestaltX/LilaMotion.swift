// SPDX-License-Identifier: GPL-3.0-only
// W11 Liquid Glass UI (LilaShift 5.0.0 Wave 2): the one source of
// truth for animation, haptics and transitions. Before W11 every
// view picked its own durations (0.15 here, 0.2 there) and no view
// gave haptic feedback at all; the glass styles now read these
// tokens so a press feels the same on every page. Reduce Motion
// is honored by the callers (the styles pass `nil` animation when
// it is on); these tokens only define the moving values.
//
// No force-try, no force unwrap, no trailing whitespace (SwiftLint).
import Foundation
import SwiftUI
import UIKit

/// Animation durations and transitions for the whole app. The
/// durations are plain numbers so tests can assert their order
/// and values; the `Animation` values are built from them.
enum LilaMotion {
    /// Quick press feedback (button press scale, opacity dip).
    static let quickDuration: TimeInterval = 0.15
    /// The default for state changes (status badge, row expand).
    static let standardDuration: TimeInterval = 0.25
    /// Slow, deliberate movement (page-level transitions).
    static let slowDuration: TimeInterval = 0.4
    /// Press scale shared by every button style (was 0.97 in the
    /// glass primary style only).
    static let pressScale: CGFloat = 0.97

    static var quick: Animation { .easeOut(duration: quickDuration) }
    static var standard: Animation { .easeInOut(duration: standardDuration) }
    static var slow: Animation { .easeInOut(duration: slowDuration) }

    /// Runs `body` inside the standard animation transaction and
    /// returns its value. For programmatic state changes that
    /// should animate exactly like the styles do.
    static func withStandardAnimation<Result>(_ body: () throws -> Result) rethrows -> Result {
        try withAnimation(standard, body)
    }

    /// Runs `body` inside the quick animation transaction and
    /// returns its value.
    static func withQuickAnimation<Result>(_ body: () throws -> Result) rethrows -> Result {
        try withAnimation(quick, body)
    }
}

/// The app's transitions. Views use these instead of inventing a
/// per-page `.move` / `.opacity` combination.
enum LilaTransition {
    /// New content slides in from the trailing edge while fading.
    static let slide: AnyTransition = .move(edge: .trailing).combined(with: .opacity)
    /// Fade only, for content that swaps in place.
    static let fade: AnyTransition = .opacity
    /// Slight shrink + fade, for sheets and popovers.
    static let scale: AnyTransition = .scale(scale: 0.95).combined(with: .opacity)
}

/// Haptics, behind one entry point so the style (light impact on
/// press, notification feedback on success / failure) never drifts
/// per view. Feedback generators must run on the main thread; calls
/// from anywhere else are bounced there instead of crashing.
/// On the simulator these are no-ops, so tests can call them.
enum LilaHaptics {
    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        runOnMain {
            let generator = UIImpactFeedbackGenerator(style: style)
            generator.prepare()
            generator.impactOccurred()
        }
    }

    static func selection() {
        runOnMain {
            let generator = UISelectionFeedbackGenerator()
            generator.prepare()
            generator.selectionChanged()
        }
    }

    static func success() {
        runOnMain { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    }

    static func warning() {
        runOnMain { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    }

    static func error() {
        runOnMain { UINotificationFeedbackGenerator().notificationOccurred(.error) }
    }

    private static func runOnMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }
}
