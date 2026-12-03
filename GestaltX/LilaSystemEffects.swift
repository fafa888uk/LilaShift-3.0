// SPDX-License-Identifier: GPL-3.0-only
import Combine
import Foundation
import SwiftUI

/// Decorative work can drop without changing navigation, content, or state.
enum LilaEffectsPolicy {
    static func lightweight(lowPower: Bool, thermalState: ProcessInfo.ThermalState) -> Bool {
        lowPower || thermalState == .serious || thermalState == .critical
    }

    static func opaqueSurfaces(reduceTransparency: Bool, lightweight: Bool) -> Bool {
        reduceTransparency || lightweight
    }

    static func animateControls(reduceMotion: Bool, lightweight: Bool) -> Bool {
        !reduceMotion && !lightweight
    }

    static func currentLightweightSetting() -> Bool {
        let process = ProcessInfo.processInfo
        return lightweight(lowPower: process.isLowPowerModeEnabled, thermalState: process.thermalState)
    }
}

private struct LilaLightweightEffectsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var lilaLightweightEffects: Bool {
        get { self[LilaLightweightEffectsKey.self] }
        set { self[LilaLightweightEffectsKey.self] = newValue }
    }
}

/// One observer per app window, not per card or scrolling list row.
@MainActor
struct LilaSystemEffects: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @State private var lightweight = LilaEffectsPolicy.currentLightweightSetting()

    private var systemChanges: AnyPublisher<Notification, Never> {
        let center = NotificationCenter.default
        return center.publisher(for: .NSProcessInfoPowerStateDidChange)
            .merge(with: center.publisher(for: ProcessInfo.thermalStateDidChangeNotification))
            .receive(on: RunLoop.main)
            .eraseToAnyPublisher()
    }

    func body(content: Content) -> some View {
        content
            .environment(\.lilaLightweightEffects, lightweight)
            .onReceive(systemChanges) { _ in refresh() }
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active { refresh() }
            }
    }

    private func refresh() {
        let current = LilaEffectsPolicy.currentLightweightSetting()
        if lightweight != current { lightweight = current }
    }
}
