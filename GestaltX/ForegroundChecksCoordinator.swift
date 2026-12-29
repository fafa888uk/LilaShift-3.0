// SPDX-License-Identifier: GPL-3.0-only
// Foreground due-check coordinator.
//
// The root view's first `.task` and the didBecomeActive
// notification used to each fire the same three due checks
// (app-source auto-update, signing renewal check, sideload
// tracking refresh) with no coordination between the two
// triggers: a cold launch fires both, and bouncing the app
// in and out of the foreground re-fired the whole set every
// time. Each centre coalesces its own duplicates, but the
// combination still stacked three I/O-and-network passes on
// top of each other at exactly the moments the user is
// waiting for the first frame or a tab switch.
//
// Every foreground trigger now goes through this single
// entry point: a run already in flight absorbs later calls,
// and a new run inside `minimumInterval` of the previous
// one is skipped — the centres' own due windows are far
// longer than this spacing, so no due work is ever lost,
// only the redundant immediate re-runs.

import Foundation

@MainActor
final class ForegroundChecksCoordinator {
    static let shared = ForegroundChecksCoordinator()

    /// Minimum spacing between two foreground check rounds.
    static let minimumInterval: TimeInterval = 60

    private var running = false
    private var lastRunStartedAt: Date?

    private init() {}

    /// One coordinated round of the due checks, in the
    /// established order: source auto-update first (a due app
    /// with a newer source version updates before renewal
    /// would re-sign the old cached package), then the
    /// signing renewal check, then sideload tracking, then
    /// the cloud-backup pass (6.4: uploads the encrypted
    /// backup set only when it changed since the last upload;
    /// a no-op unless the device is bound and the toggle is on).
    func runDueChecks(now: Date = Date()) async {
        guard !running else { return }
        if let lastRunStartedAt,
           now.timeIntervalSince(lastRunStartedAt) < Self.minimumInterval {
            return
        }
        running = true
        lastRunStartedAt = now
        defer { running = false }
        await AppSourceCenter.shared.autoUpdateDue()
        _ = await SigningCenter.shared.checkDue()
        await SideloadCenter.shared.refreshIfDue()
        await CloudBackupAuto.uploadIfChanged()
    }
}
