// SPDX-License-Identifier: GPL-3.0-only
//
//  RespringTool.swift
//  Standalone entry for the NeoSpring respring the other Facet
//  tools offer after a change: reload SpringBoard so status bar,
//  icon, badge and other system personalization takes effect,
//  without first having to change something in a tool.
//

import SwiftUI

struct RespringTool: View {
    @EnvironmentObject private var module: FacetModuleModel
    @State private var confirmRespring = false

    var body: some View {
        List {
            Section {
                Label {
                    Text(L("Reloads the Home Screen (SpringBoard) so changes to the status bar, app icons, badges and other system personalization take effect."))
                } icon: {
                    Image(systemName: "arrow.clockwise")
                        .foregroundStyle(LilaColors.brand)
                }
                Label {
                    Text(L("Your device will not restart. The screen may go black for a few seconds, then return to the Lock Screen or Home Screen."))
                } icon: {
                    Image(systemName: "iphone")
                        .foregroundStyle(LilaColors.brand)
                }
                Label {
                    Text(L("Save any unsaved work in other apps first."))
                } icon: {
                    Image(systemName: "square.and.pencil")
                        .foregroundStyle(LilaColors.brand)
                }
            }

            Section {
                Button {
                    confirmRespring = true
                } label: {
                    Label(L("Refresh SpringBoard"), systemImage: "arrow.clockwise")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(LilaColors.brand)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .confirmationDialog(L("Refresh SpringBoard now?"),
                                    isPresented: $confirmRespring,
                                    titleVisibility: .visible) {
                    Button(L("Refresh SpringBoard")) { module.respring() }
                    Button(L("Cancel"), role: .cancel) {}
                } message: {
                    Text(L("Save any unsaved work in other apps first."))
                }
            }
        }
        .navigationTitle(L("Refresh SpringBoard"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
