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

/// The appearance row on the official-tools page. W11: a
/// segmented control (the iOS Settings pattern for a three-way
/// mode) inside the unified `LilaSettingsRow`, instead of the
/// menu picker the merge shipped. The scope note that used to be
/// the section footer is the row subtitle now, so it is not
/// repeated twice on the page. The binding, the storage key and
/// the accessibility identifier are unchanged: the mode is still
/// stored per app (`LilaShift.appearanceMode.v1`, default light)
/// and the root view still applies it through
/// `preferredColorScheme` — dark really switches the whole app,
/// it is not a preview.
struct W11AppearanceSettingsRow: View {
    @AppStorage(W11AppearanceMode.storageKey) private var storedMode = W11AppearanceMode.defaultMode.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selection: Binding<W11AppearanceMode> {
        Binding(
            get: { W11AppearanceMode.stored(storedMode) },
            // W11: a light selection tick on change — the one
            // programmatic haptics call site; button presses use
            // the styles' sensory feedback instead. The mode write
            // animates slowly (a page-level theme transition);
            // Reduce Motion skips the animation.
            set: { newMode in
                withAnimation(reduceMotion ? nil : LilaMotion.slow) {
                    storedMode = newMode.rawValue
                }
                LilaHaptics.selection()
            }
        )
    }

    var body: some View {
        LilaSettingsRow(
            title: String(localized: "App Appearance", table: "W11Appearance"),
            subtitle: String(localized: "Changes only LilaShift, not the iOS appearance setting.", table: "W11Appearance"),
            systemImage: W11AppearanceMode.stored(storedMode).systemImageName
        ) {
            Picker(selection: selection) {
                ForEach(W11AppearanceMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            } label: {
                Text(String(localized: "App Appearance", table: "W11Appearance"))
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .accessibilityIdentifier("lilashift.appearance.mode")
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
