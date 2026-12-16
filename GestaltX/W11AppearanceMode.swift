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
        case .light: LilaLanguage.localized("Light", table: "W11Appearance")
        case .dark: LilaLanguage.localized("Dark", table: "W11Appearance")
        case .system: LilaLanguage.localized("Follow System", table: "W11Appearance")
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

/// A nonmodal, one-time question for ambiguous legacy values. Reserving
/// space instead of presenting another sheet avoids competing with OTA and
/// file-intake prompts. The user can also choose a new language in Settings.
struct LilaLanguageMigrationPrompt: ViewModifier {
    @Binding var candidate: String?
    @Binding var selection: String

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                if let candidate, selection == "system",
                   let language = LilaLanguage.languages.first(where: { $0.code == candidate }) {
                    Menu {
                        Button(LilaCopy.localized("沿用原设置", "Keep previous language") + " · " + language.title) {
                            choose(candidate)
                        }
                        Button(W11AppearanceMode.system.title) { choose("system") }
                    } label: {
                        HStack {
                            Label(LilaCopy.localized("确认应用语言", "Confirm app language"), systemImage: "globe")
                            Spacer()
                            Text(verbatim: language.title)
                            Image(systemName: "chevron.down").font(.caption)
                        }
                        .font(.subheadline)
                        .frame(minHeight: 44)
                        .padding(.horizontal)
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("lilashift.locale.confirm")
                }
            }
            .onChange(of: selection) { _, _ in candidate = nil }
    }

    private func choose(_ code: String) {
        // Persist even a confirmation of the implicit "system" default.
        if selection == code {
            UserDefaults.standard.set(code, forKey: LilaLanguage.storageKey)
        } else {
            selection = code
        }
        candidate = nil
    }
}

struct LilaAppLanguageSettingsRow: View {
    @AppStorage(LilaLanguage.storageKey) private var language = "system"
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(LilaCopy.localized("语言", "Language"), selection: $language) {
                ForEach(LilaLanguage.options, id: \.code) { option in
                    Text(verbatim: option.title).tag(option.code)
                }
            }
            .accessibilityIdentifier("lilashift.locale.picker")
            Text(LilaLanguage.diagnostic)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("lilashift.locale.diagnostic")
            if let url = URL(string: UIApplication.openSettingsURLString) {
                Link(destination: url) {
                    Text(L("Open App Language Settings"))
                }
                Text(language == "system"
                     ? L("LilaShift follows iOS language settings. If Preferred Language is shown in App Settings, choose Simplified Chinese there.")
                     : LilaCopy.localized("已手动选择应用语言。选择「跟随系统」后，紫序将使用 iOS 的首选语言。",
                                          "Your app language is set manually. Choose Follow System to use the iOS language preference."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
