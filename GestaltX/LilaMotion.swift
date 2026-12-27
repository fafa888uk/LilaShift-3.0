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
    /// Press scale for a full-width glass card: a large surface
    /// moving 3% reads as a layout jump, so cards settle less
    /// than buttons and let the brightness dip carry the press.
    static let cardPressScale: CGFloat = 0.985
    /// Entrance rise for list content (points). Transform and
    /// opacity only — no blur, so a staggered column of glass
    /// panels stays on the GPU at 120Hz.
    static let entranceOffset: CGFloat = 14
    /// Delay added per stagger step, and the step after which
    /// later items share the last delay instead of queueing up
    /// behind a long list.
    static let staggerStep: TimeInterval = 0.045
    static let staggerMaxIndex = 8
    /// Backdrop parallax is bucketed (see `backdropBucket`) so
    /// scrolling re-renders the page a handful of times over the
    /// first screenful, never once per frame.
    static let parallaxBucketHeight: CGFloat = 48
    static let parallaxMaxBucket = 8
    static let parallaxPerBucket: CGFloat = 4.5

    static var quick: Animation { .easeOut(duration: MotionPreferences.quick) }
    static var standard: Animation { .easeInOut(duration: MotionPreferences.page) }
    static var slow: Animation { .easeInOut(duration: min(slowDuration, MotionPreferences.page * 1.2)) }
    /// Press down fast, settle back with a hint of spring.
    static var press: Animation { .spring(duration: MotionPreferences.quick, bounce: MotionPreferences.bounce) }
    /// List entrance: a soft spring rise, no overshoot past rest.
    static var entrance: Animation { .spring(duration: MotionPreferences.page, bounce: MotionPreferences.bounce * 0.6) }

    /// Stagger delay for the item at `index`, clamped so items
    /// past the first screenful do not wait on the whole list.
    static func staggerDelay(index: Int) -> TimeInterval {
        TimeInterval(min(max(index, 0), staggerMaxIndex)) * staggerStep
    }

    /// Which parallax bucket a scroll offset falls in. The
    /// caller feeds `contentOffset.y + contentInsets.top`, so
    /// rest is 0 and overscroll stays in bucket 0.
    static func backdropBucket(offset: CGFloat) -> Int {
        guard offset > 0 else { return 0 }
        return min(Int(offset / parallaxBucketHeight), parallaxMaxBucket)
    }

    /// Backdrop drift for a bucket: the atmosphere moves up a
    /// few points per bucket while content scrolls past it,
    /// capped well inside the glow's fade so no edge shows.
    static func backdropParallax(bucket: Int) -> CGFloat {
        -CGFloat(min(max(bucket, 0), parallaxMaxBucket)) * parallaxPerBucket
    }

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
        guard MotionPreferences.feedback else { return }
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }
}

// MARK: - Press feedback

/// How a tappable surface answers a press. Cards settle and
/// dim; rows inside a panel wash with warm light instead of
/// scaling text against its dividers; plain keeps the system
/// behaviour for chrome that already highlights itself.
enum LilaPressKind {
    case card
    case row
    case plain
}

/// Card press: a slight settle, a brightness dip and a light
/// impact on touch-down. Reduce Motion keeps only the dip
/// (instant, no movement); lightweight drops the haptic too.
struct LilaCardPressStyle: ButtonStyle {
    var scale: CGFloat = LilaMotion.cardPressScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.lilaLightweightEffects) private var lightweight

    func makeBody(configuration: Configuration) -> some View {
        let animate = LilaEffectsPolicy.animateControls(reduceMotion: reduceMotion,
                                                         lightweight: lightweight)
        return configuration.label
            .scaleEffect(configuration.isPressed && animate ? scale : 1)
            .brightness(configuration.isPressed ? -0.02 : 0)
            .animation(animate ? LilaMotion.press : nil, value: configuration.isPressed)
            .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, pressed in
                pressed && !lightweight && MotionPreferences.feedback
            }
    }
}

/// Row press: a warm wash behind the row (the one amber tint
/// as light, per DESIGN.md) plus a selection tick. The wash
/// bleeds 10pt past the text column via negative padding so
/// layout, dividers and hit area do not move.
struct LilaRowPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.lilaLightweightEffects) private var lightweight

    func makeBody(configuration: Configuration) -> some View {
        let animate = LilaEffectsPolicy.animateControls(reduceMotion: reduceMotion,
                                                         lightweight: lightweight)
        return configuration.label
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(NativeDesign.glow.opacity(configuration.isPressed ? 0.22 : 0))
                    .padding(.horizontal, -10)
                    .padding(.vertical, -2)
            }
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(animate ? LilaMotion.quick : nil, value: configuration.isPressed)
            .sensoryFeedback(.selection, trigger: configuration.isPressed) { _, pressed in
                pressed && !lightweight && MotionPreferences.feedback
            }
    }
}

private struct LilaPressStyleModifier: ViewModifier {
    let kind: LilaPressKind

    @ViewBuilder
    func body(content: Content) -> some View {
        switch kind {
        case .card:
            content.buttonStyle(LilaCardPressStyle())
        case .row:
            content.buttonStyle(LilaRowPressStyle())
        case .plain:
            content.buttonStyle(.plain)
        }
    }
}

extension View {
    func lilaPressStyle(_ kind: LilaPressKind) -> some View {
        modifier(LilaPressStyleModifier(kind: kind))
    }
}

// MARK: - Entrance

/// Remembers which entrance keys already played this session,
/// so returning from a detail page does not replay the home
/// stagger. Keys are claimed once; later appearances render
/// at rest immediately.
private final class LilaEntranceLedger: @unchecked Sendable {
    static let shared = LilaEntranceLedger()
    private var seen: Set<String> = []
    private let lock = NSLock()

    /// Returns true the first time a key is claimed.
    func claim(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return seen.insert(key).inserted
    }
}

/// One-shot staggered entrance: fade plus a short rise,
/// delayed by `index`. Disabled entirely (renders at rest)
/// under Reduce Motion, lightweight effects, or when the
/// caller passes `enabled: false` — snapshot hosts do, so a
/// synchronous first-frame capture never sees hidden content.
/// True while the app is hosted by XCTest (unit or UI tests).
/// The entrance fade renders at rest there: it starts from
/// opacity 0, and a view the test runner never lets animate
/// stays invisible and untappable for the whole test. CI builds
/// 6b2c076/6b2c165 failed exactly that way — every home content
/// element (home is the only entrance-animated page) sat at a
/// normal frame yet never passed the hittable gate, while all
/// non-animated pages interacted fine. Snapshot hosts already
/// render at rest through `enabled: false`; real users are
/// unaffected, the fade still plays for them.
///
/// Detection accepts any of three signals, because CI proved
/// each one unreliable on its own: build 6b2c23f's gate stayed
/// shut with only the XCTestConfigurationFilePath environment
/// check, and build 6b2c2c51's diagnostic line showed the gate
/// open (animate=0) while LilaUITesting read 0 in the same
/// process. The suite's own `-LilaShift.UITesting` launch
/// argument, read straight from the process arguments, is the
/// deterministic one; the other two stay as fallbacks.
private enum LilaTestEnvironment {
    static var isRunningTests: Bool {
        LilaUITesting.isActive
            || ProcessInfo.processInfo.arguments.contains("-LilaShift.UITesting")
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }
}

private struct LilaEntranceModifier: ViewModifier {
    let index: Int
    let key: String
    let enabled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.lilaLightweightEffects) private var lightweight
    @State private var shown = false

    func body(content: Content) -> some View {
        let animate = enabled && !LilaTestEnvironment.isRunningTests
            && LilaEffectsPolicy.animateControls(reduceMotion: reduceMotion,
                                                 lightweight: lightweight)
        return content
            .opacity(!animate || shown ? 1 : 0)
            .offset(y: 0)
            .onAppear {
                guard animate, !shown else {
                    shown = true
                    return
                }
                if LilaEntranceLedger.shared.claim(key) {
                    withAnimation(LilaMotion.entrance.delay(LilaMotion.staggerDelay(index: index))) {
                        shown = true
                    }
                } else {
                    shown = true
                }
            }
    }
}

/// Scroll-linked settle for a hero card: as it leaves the top
/// of the viewport it shrinks a touch and fades, so content
/// passing under the navigation bar feels layered instead of
/// clipped. Render-time transform only (`scrollTransition`
/// never re-evaluates the view body), and identity at rest,
/// so snapshots and Reduce Motion see the plain card.
private struct LilaScrollFadeModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.lilaLightweightEffects) private var lightweight

    @ViewBuilder
    func body(content: Content) -> some View {
        if LilaEffectsPolicy.animateControls(reduceMotion: reduceMotion, lightweight: lightweight) {
            // Identity: scale/opacity scroll transitions left
            // overlapping ghost text on device while scrolling.
            content
        } else {
            content
        }
    }
}

extension View {
    /// Staggered one-shot entrance. `key` must be stable per
    /// item (feature ID, section ID) so the stagger plays once
    /// per session, not on every return to the page.
    func lilaEntrance(index: Int, key: String, enabled: Bool = true) -> some View {
        modifier(LilaEntranceModifier(index: index, key: key, enabled: enabled))
    }

    func lilaScrollFade() -> some View {
        modifier(LilaScrollFadeModifier())
    }
}

enum MotionPreferences {
    static let presetKey = "LilaShift.motion.preset"
    static let rateKey = "LilaShift.motion.rate"
    static let lightKey = "LilaShift.motion.light"
    static let feedbackKey = "LilaShift.motion.feedback"
    private static let defaults = UserDefaults.standard
    private static let styleKey = "LilaShift.motion.approvedStyle"
    static func use(_ style: LiveStyle) {
        defaults.set(try? JSONEncoder().encode(style), forKey: styleKey)
    }
    private static var style: LiveStyle {
        guard defaults.string(forKey: presetKey) == nil || defaults.string(forKey: presetKey) == "inherit",
              let data = defaults.data(forKey: styleKey),
              let result = try? JSONDecoder().decode(LiveStyle.self, from: data),
              (try? result.validate()) != nil else { return LiveStyle() }
        return result
    }
    static var preset: LivePreset {
        defaults.string(forKey: presetKey).flatMap(LivePreset.init(rawValue:)) ?? style.preset ?? .natural
    }
    static var feedback: Bool {
        (defaults.object(forKey: feedbackKey) as? Bool ?? true) &&
            !defaults.bool(forKey: lightKey) && !LilaEffectsPolicy.currentLightweightSetting()
    }
    private static var rate: Double {
        min(1.5, max(0.75, defaults.object(forKey: rateKey) as? Double ?? 1))
    }
    private static func duration(_ micro: Bool) -> TimeInterval {
        if defaults.bool(forKey: lightKey) { return 0 }
        switch preset {
        case .minimal: return 0
        case .soft: return (micro ? 0.18 : 0.32) / rate
        case .fast: return (micro ? 0.12 : 0.24) / rate
        case .natural: return Double(micro ? (style.quickMS ?? 150) : (style.pageMS ?? 250)) / 1000 / rate
        }
    }
    static var quick: TimeInterval { duration(true) }
    static var page: TimeInterval { duration(false) }
    static var bounce: Double { preset == .soft ? 0.06 : 0.12 }
}

struct LilaMotionSettings: View {
    @AppStorage(MotionPreferences.presetKey) private var preset = "inherit"
    @AppStorage(MotionPreferences.rateKey) private var rate = 1.0
    @AppStorage(MotionPreferences.feedbackKey) private var feedback = true
    @AppStorage(MotionPreferences.lightKey) private var light = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        Section {
            Picker(LilaCopy.localized("动效风格","Motion"), selection: $preset) {
                Text(LilaCopy.localized("跟随外观","Use appearance default")).tag("inherit")
                ForEach(LivePreset.allCases, id: \.self) { item in Text(item.label).tag(item.rawValue) }
            }
            Toggle(LilaCopy.localized("触觉反馈","Haptic feedback"), isOn: $feedback)
            Toggle(LilaCopy.localized("低功耗模式","Low power mode"), isOn: $light)
            LabeledContent(LilaCopy.localized("动画倍率","Animation speed"), value: String(format: "%.2f×",rate))
            Slider(value: $rate, in: 0.75...1.5, step: 0.05)
                .accessibilityLabel(LilaCopy.localized("动画倍率","Animation speed"))
                .accessibilityValue(String(format: "%.2f×",rate))
                .disabled(reduce || light || preset == "minimal")
        } header: {
            Text(verbatim: "LilaShift Motion")
        } footer: {
            Text(LilaCopy.localized("系统减弱动态效果和低电量模式优先。","System Reduce Motion and Low Power Mode take priority."))
        }
    }
}

struct LilaArtworkTilt: ViewModifier {
    let enabled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.lilaLightweightEffects) private var light
    @GestureState private var tilt = 0.0
    @ViewBuilder func body(content: Content) -> some View {
        if enabled && !reduce && !light {
            content
                .rotation3DEffect(.degrees(tilt), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
                .animation(tilt == 0 ? LilaMotion.press : nil, value: tilt)
                .simultaneousGesture(DragGesture(minimumDistance: 8).updating($tilt) { value, state, _ in
                    state = min(5, max(-5, Double(value.translation.width) / 18))
                })
        } else { content }
    }
}
