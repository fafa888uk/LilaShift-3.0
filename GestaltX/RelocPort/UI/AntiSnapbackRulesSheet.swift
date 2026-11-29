// SPDX-License-Identifier: AGPL-3.0-only
// Ported from Reloc v1.0.6 (AGPL-3.0-only, https://github.com/Reukix/Reloc),
// adapted for LilaShift: MapKit only, LilaShift theme (RLTheme),
// reloc.-prefixed L() strings. GCJ-02 correction logic kept as-is.
import SwiftUI
import UIKit

/// Sheet presenting safe anti-snapback proxy rules (gs-loc only, preserving Apple Maps) for Surge / Shadowrocket / Loon / Clash.
struct AntiSnapbackRulesSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selectedFormat: RLAntiSnapbackRuleFormat = .surge
    @State private var copiedToast = false
    @State private var sharedFileItem: SharedFileItem?
    @State private var exportError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(alignment: .top, spacing: 10) {
                        RLSettingsIconBadge(systemName: "shield.lefthalf.filled", color: RLTheme.emerald)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("reloc.proxy_rules.intro.title"))
                                .font(.subheadline.weight(.semibold))
                            Text(L("reloc.proxy_rules.intro.body"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }

                Section(L("reloc.proxy_rules.format.header")) {
                    Picker(L("reloc.proxy_rules.format.label"), selection: $selectedFormat) {
                        ForEach(RLAntiSnapbackRuleFormat.allCases) { format in
                            Text(format.title).tag(format)
                        }
                    }

                    Text(selectedFormat.content)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .padding(.vertical, 4)
                }

                Section {
                    Button {
                        UIPasteboard.general.string = selectedFormat.content
                        RLTheme.hapticSuccess()
                        copiedToast = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                            copiedToast = false
                        }
                    } label: {
                        HStack {
                            Label {
                                Text(copiedToast ? L("reloc.proxy_rules.copied") : L("reloc.proxy_rules.copy"))
                                    .foregroundStyle(copiedToast ? RLTheme.emerald : .primary)
                            } icon: {
                                RLSettingsIconBadge(
                                    systemName: copiedToast ? "checkmark" : "doc.on.doc",
                                    color: copiedToast ? RLTheme.emerald : RLTheme.accent
                                )
                            }
                            Spacer()
                        }
                    }

                    Button {
                        RLTheme.hapticLight()
                        do {
                            let url = try selectedFormat.writeTemporaryFile()
                            sharedFileItem = SharedFileItem(url: url)
                        } catch {
                            exportError = error.localizedDescription
                        }
                    } label: {
                        HStack {
                            Label {
                                Text(L("reloc.proxy_rules.export_file"))
                                    .foregroundStyle(.primary)
                            } icon: {
                                RLSettingsIconBadge(systemName: "square.and.arrow.up", color: .indigo)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                } footer: {
                    Text(L("reloc.proxy_rules.warning.footer"))
                }
            }
            .navigationTitle(L("reloc.proxy_rules.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("reloc.common.close")) { dismiss() }
                }
            }
            .sheet(item: $sharedFileItem) { item in
                ActivityShareSheet(url: item.url)
            }
            .alert(L("reloc.common.alert.title"), isPresented: Binding(
                get: { exportError != nil },
                set: { if !$0 { exportError = nil } }
            )) {
                Button(L("reloc.common.ok"), role: .cancel) { exportError = nil }
            } message: {
                Text(exportError ?? "")
            }
        }
    }
}
