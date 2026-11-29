// SPDX-License-Identifier: AGPL-3.0-only
// Ported from Reloc v1.0.6 (AGPL-3.0-only, https://github.com/Reukix/Reloc),
// adapted for LilaShift: MapKit only, LilaShift theme (RLTheme),
// reloc.-prefixed L() strings. GCJ-02 correction logic kept as-is.
import SwiftUI
import UniformTypeIdentifiers

struct ConfigurationView: View {
    @ObservedObject var viewModel: RelocViewModel
    @State private var showDataImporter = false
    @State private var showProxyRulesSheet = false
    @State private var sharedFileItem: SharedFileItem?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: $viewModel.intervalSeconds, in: 1.0...10.0, step: 0.5) {
                        Label {
                            Text(String(format: L("reloc.settings.nmea_interval"), viewModel.intervalSeconds))
                                .monospacedDigit()
                        } icon: {
                            RLSettingsIconBadge(systemName: "timer", color: RLTheme.accent)
                        }
                    }

                    Picker(selection: $viewModel.durationSeconds) {
                        Text(L("reloc.settings.duration.continuous")).tag(0.0)
                        Text(String(format: L("reloc.settings.duration.seconds"), 60)).tag(60.0)
                        Text(String(format: L("reloc.settings.duration.seconds"), 180)).tag(180.0)
                        Text(String(format: L("reloc.settings.duration.seconds"), 600)).tag(600.0)
                        Text(String(format: L("reloc.settings.duration.seconds"), 1800)).tag(1800.0)
                        Text(String(format: L("reloc.settings.duration.hours"), 1)).tag(3600.0)
                        Text(String(format: L("reloc.settings.duration.hours"), 2)).tag(7200.0)
                        Text(String(format: L("reloc.settings.duration.hours"), 4)).tag(14400.0)
                        Text(String(format: L("reloc.settings.duration.hours"), 8)).tag(28800.0)
                    } label: {
                        Label {
                            Text(L("reloc.settings.duration"))
                        } icon: {
                            RLSettingsIconBadge(systemName: "hourglass", color: .purple)
                        }
                    }

                    Toggle(isOn: $viewModel.gcj02CorrectionEnabled) {
                        Label {
                            Text(L("reloc.settings.gcj02"))
                        } icon: {
                            RLSettingsIconBadge(systemName: "globe.asia.australia.fill", color: RLTheme.emerald)
                        }
                    }

                    Toggle(isOn: $viewModel.microJitterEnabled) {
                        Label {
                            Text(L("reloc.settings.micro_jitter"))
                        } icon: {
                            RLSettingsIconBadge(systemName: "dot.radiowaves.left.and.right", color: RLTheme.amber)
                        }
                    }

                    Toggle(isOn: $viewModel.backgroundLocationIndicatorEnabled) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("reloc.settings.dynamic_island.title"))
                                Text(
                                    viewModel.backgroundLocationIndicatorEnabled
                                        ? L("reloc.settings.dynamic_island.on_hint")
                                        : (viewModel.isAlwaysLocationAuthorized
                                            ? L("reloc.settings.dynamic_island.off_ready")
                                            : L("reloc.settings.dynamic_island.off_need_always"))
                                )
                                .font(.caption)
                                .foregroundStyle(
                                    !viewModel.backgroundLocationIndicatorEnabled && !viewModel.isAlwaysLocationAuthorized
                                        ? RLTheme.amber
                                        : .secondary
                                )
                            }
                        } icon: {
                            RLSettingsIconBadge(systemName: "platter.filled.top.iphone", color: .cyan)
                        }
                    }

                    Picker(selection: $viewModel.refreshCountdownPreset) {
                        ForEach(RefreshCountdownPreset.allCases) { preset in
                            Text(preset.title).tag(preset)
                        }
                    } label: {
                        Label {
                            Text(L("reloc.settings.refresh_countdown.title"))
                        } icon: {
                            RLSettingsIconBadge(systemName: "clock.arrow.circlepath", color: .orange)
                        }
                    }

                    Button {
                        RLTheme.hapticLight()
                        showProxyRulesSheet = true
                    } label: {
                        HStack {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(L("reloc.settings.proxy_rules.title"))
                                        .foregroundStyle(.primary)
                                    Text(L("reloc.settings.proxy_rules.subtitle"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            } icon: {
                                RLSettingsIconBadge(systemName: "shield.lefthalf.filled", color: RLTheme.emerald)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .tint(.primary)

                    HStack(spacing: 10) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("reloc.settings.background_mode.title"))
                                Text(
                                    viewModel.isAlwaysLocationAuthorized
                                        ? L("reloc.settings.background_mode.always")
                                        : L("reloc.settings.background_mode.upgrade_hint")
                                )
                                .font(.caption)
                                .foregroundStyle(viewModel.isAlwaysLocationAuthorized ? .secondary : RLTheme.amber)
                            }
                        } icon: {
                            RLSettingsIconBadge(
                                systemName: "bolt.shield.fill",
                                color: viewModel.isAlwaysLocationAuthorized ? RLTheme.emerald : RLTheme.amber
                            )
                        }
                        Spacer()
                        if !viewModel.isAlwaysLocationAuthorized {
                            Button(L("reloc.settings.background_mode.action")) {
                                viewModel.openAppSettings()
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.borderless)
                            .foregroundStyle(RLTheme.accent)
                        }
                    }
                } header: {
                    Text(L("reloc.settings.section.location"))
                } footer: {
                    // LilaShift port: the upstream footer promised a
                    // tile-map switch (Esri / OSM / satellite) that
                    // is out of scope here — MapKit only. It also
                    // named the Reloc app for the permission step;
                    // this app is LilaShift.
                    Text(L("reloc.settings.background_mode.footer_app"))
                }

                // LilaShift port: the shortcuts section is dropped —
                // RelocAppIntents (App Intents / reloc:// scheme) is
                // out of scope, so listing its four actions would be
                // a dead end. The prefs:root copy row went with it.

                Section {
                    // LilaShift port: appearance uses the app-wide
                    // W11AppearanceMode (light / dark / follow system,
                    // default light) instead of Reloc's own
                    // AppAppearanceMode. There is no in-app language
                    // switch in LilaShift (system language applies),
                    // and no map-source picker (MapKit only).
                    W11AppearanceSettingsRow()

                    Picker(selection: $viewModel.mapStyle) {
                        ForEach(MapDisplayStyle.allCases) { s in
                            Text(s.title).tag(s)
                        }
                    } label: {
                        Label {
                            Text(L("reloc.settings.apple_map_style"))
                        } icon: {
                            RLSettingsIconBadge(systemName: "map.fill", color: RLTheme.accent)
                        }
                    }
                } header: {
                    Text(L("reloc.settings.section.appearance"))
                } footer: {
                    // LilaShift port: the upstream footer promised a
                    // tile-map switch that is out of scope here —
                    // MapKit only, base map as the system provides.
                    Text(L("reloc.settings.mapkit.footer"))
                }
                Section {
                    Button {
                        RLTheme.hapticLight()
                        if let url = viewModel.exportBackupArchive() {
                            sharedFileItem = SharedFileItem(url: url)
                        }
                    } label: {
                        HStack {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(L("reloc.backup.action.export"))
                                        .foregroundStyle(.primary)
                                    Text(String(format: L("reloc.backup.export.summary"), viewModel.favorites.count, viewModel.savedRoutes.count))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            } icon: {
                                RLSettingsIconBadge(systemName: "square.and.arrow.up", color: RLTheme.accent)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .tint(.primary)

                    Button {
                        RLTheme.hapticLight()
                        showDataImporter = true
                    } label: {
                        HStack {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(L("reloc.backup.action.import_any"))
                                        .foregroundStyle(.primary)
                                    Text(L("reloc.backup.import.subtitle"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            } icon: {
                                RLSettingsIconBadge(systemName: "square.and.arrow.down", color: RLTheme.emerald)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .tint(.primary)
                } header: {
                    Text(L("reloc.settings.section.backup"))
                } footer: {
                    Text(L("reloc.settings.backup.footer"))
                }
            }
            .navigationTitle(L("reloc.settings.title"))
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $sharedFileItem) { item in
                ActivityShareSheet(url: item.url)
            }
            .sheet(isPresented: $showProxyRulesSheet) {
                AntiSnapbackRulesSheet()
            }
            .fileImporter(
                isPresented: $showDataImporter,
                allowedContentTypes: [.json, .relocGPX, .xml],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    if viewModel.importDataFile(from: url) {
                        RLTheme.hapticSuccess()
                    }
                case .failure(let error):
                    viewModel.alertMessage = error.localizedDescription
                }
            }
        }
    }
}
