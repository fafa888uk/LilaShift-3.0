// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftUI
import UIKit

enum W11AppearanceMode: String, CaseIterable, Identifiable {
    case light, dark, system

    static let storageKey = "LilaShift.appearanceMode.v1"
    static let defaultMode: Self = .light

    var id: Self { self }

    static func stored(_ rawValue: String) -> Self {
        Self(rawValue: rawValue) ?? defaultMode
    }

    var preferredScheme: ColorScheme? {
        switch self {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }

    var title: String {
        switch self {
        case .light: String(localized: "Light", table: "W11Appearance")
        case .dark: String(localized: "Dark", table: "W11Appearance")
        case .system: String(localized: "Follow System", table: "W11Appearance")
        }
    }

    /// The SF Symbol for this mode. The settings row shows the
    /// icon of the currently selected mode, so the row reads as
    /// the mode itself rather than a generic control.
    var systemImageName: String {
        switch self {
        case .light: "sun.max.fill"
        case .dark: "moon.fill"
        case .system: "circle.lefthalf.filled"
        }
    }
}

/// Leave locale selection to iOS so all bundles, SwiftUI strings and
/// system-owned sheets continue to agree. Opening Settings is not a switch.
struct LilaAppLanguageSettingsRow: View {
    var body: some View {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            Link(destination: url) {
                LilaSettingsRow(title: L("Open App Language Settings"),
                    subtitle: L("LilaShift follows iOS language settings. If Preferred Language is shown in App Settings, choose Simplified Chinese there."),
                    systemImage: "globe") {
                    EmptyView()
                }
            }
            .accessibilityIdentifier("lilashift.locale.system-settings")
        }
    }
}
