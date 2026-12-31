// SPDX-License-Identifier: GPL-3.0-only
//
//  LilaShiftWidgets.swift
//  Control Center controls (iOS 18+ ControlWidget) for clearing
//  Home Screen app badges (all apps, or a configured single app,
//  with an optional SpringBoard refresh) and for refreshing
//  SpringBoard on its own. Adapted from Facet v0.2.6 (GPL-3.0)
//  Sources/Widgets/FacetWidgets.swift; see THIRD_PARTY_NOTICES.md.
//
//  The buttons run the shared App Intents from
//  LilaShift/Facet/App/BadgeIntents.swift, compiled into this
//  extension together with the same BadgeStore / Hotd0g sources
//  the main app uses — the write path is the app's own, not a
//  second implementation. The respring half is handed to the
//  main app through RespringBridge (App Group flag + the intent's
//  openAppWhenRun), because NeoSpring can only present inside
//  the app process.
//

import AppIntents
import Foundation
import SwiftUI
import WidgetKit

@available(iOS 18.0, *)
struct ClearBadgesControlConfig: ControlConfigurationIntent {
    static var title: LocalizedStringResource = "Clear Badges & Respring"

    @Parameter(title: "App", description: "Leave empty to clear all apps.")
    var app: BadgeAppEntity?
}

@available(iOS 18.0, *)
struct ClearBadgesControlProvider: AppIntentControlValueProvider {
    func previewValue(configuration: ClearBadgesControlConfig) -> BadgeAppEntity? {
        configuration.app
    }

    func currentValue(configuration: ClearBadgesControlConfig) async throws -> BadgeAppEntity? {
        configuration.app
    }
}

@available(iOS 18.0, *)
struct ClearBadgesAndRespringControl: ControlWidget {
    static let kind = "com.fafa.lilashift.aurora.ClearBadgesAndRespringControl"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(
            kind: Self.kind,
            provider: ClearBadgesControlProvider()
        ) { targetApp in
            ControlWidgetButton(action: WidgetClearBadgesAndRespringIntent(app: targetApp)) {
                if let targetApp {
                    Label(targetApp.displayName, systemImage: "bell.slash.circle")
                } else {
                    Label(L("Clear Badges & Respring"), systemImage: "bell.slash.circle")
                }
            }
        }
        .displayName("Clear Badges & Respring")
        .description("Clears all badges or a single app's badge, then refreshes SpringBoard.")
    }
}

@available(iOS 18.0, *)
struct ClearBadgesControl: ControlWidget {
    static let kind = "com.fafa.lilashift.aurora.ClearBadgesControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: ClearAllBadgesIntent()) {
                Label(L("Clear All App Badges"), systemImage: "bell.slash")
            }
        }
        .displayName("Clear All App Badges")
        .description("Clears all Home Screen red notification badges.")
    }
}

@available(iOS 18.0, *)
struct RefreshSpringBoardControl: ControlWidget {
    static let kind = "com.fafa.lilashift.aurora.RefreshSpringBoardControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: WidgetRefreshSpringBoardIntent()) {
                Label(L("Refresh SpringBoard"), systemImage: "arrow.triangle.2.circlepath")
            }
        }
        .displayName("Refresh SpringBoard")
        .description("Reload the home screen to apply system changes")
    }
}

@main
struct LilaShiftWidgetBundle: WidgetBundle {
    var body: some Widget {
        if #available(iOS 18.0, *) {
            ClearBadgesAndRespringControl()
            ClearBadgesControl()
            RefreshSpringBoardControl()
        }
    }
}
