// SPDX-License-Identifier: GPL-3.0-only
//
//  MGCacheExperiment.swift
//  LilaShift — splork mgcache diagnostics (feat/splork-mgcache)
//
//  Diagnostics page for the splork MobileGestalt cache route —
//  GestaltX 1.2.0's GX access layer (GXMGTokenAccess +
//  GXHotd0gAccess, GPL-3.0; see GestaltX/Splork/ and the
//  THIRD_PARTY_NOTICES.md splork entry).
//
//  This page used to call the splork PoC's C cache entry points
//  (the hd-cache actions) directly through the bridging header —
//  the PoC ContentView's own wiring, kept alive by a
//  hand-maintained Swift/ObjC annotation layer (the 0bf8b26
//  alignment). That wiring is retired. GestaltX's own structure
//  is the GX access layer, and the formal read/write paths and
//  this page alike go through it: no Swift code calls those C
//  entry points directly, and
//  the bridging header no longer exposes CacheTokenAccess.h.
//  The vendored CacheTokenAccess.{h,m} remains in the tree as
//  part of the splork port (see THIRD_PARTY_NOTICES.md) but is
//  unreachable from Swift and nothing in the app calls it.
//
//  Scope: diagnostics ONLY. One probe runs the same live-access
//  acquisition the formal paths use (worse_query first, the GX
//  D-layer route behind it) and shows the GX layer's own attempt
//  diagnostics — route, parent-grant channel, the App Groups in
//  the final signature. Nothing here writes anything, and a
//  granted probe is file-level evidence about the access chain,
//  not proof that any feature has taken effect.

import SwiftUI

enum MGCacheDiagnostics {
    /// One probe of the formal live-access chain, followed by
    /// the GX layer's diagnostics for that attempt. Runs off the
    /// main thread: a failing 27.3+ race is slow by design.
    static func probe() async -> (granted: Bool, lines: [String]) {
        await Task.detached(priority: .userInitiated) {
            var lines: [String] = []
            let granted = DeviceAccessProvider.liveAccessAvailable
            lines.append("live access: \(granted ? "granted" : "denied")")
            if !granted, let failure = DeviceAccessProvider.lastLiveReadFailureText {
                lines.append("failure: \(failure)")
            }
            let signed = GXEntitlementsReader.signedAppGroups()
            lines.append("signed App Groups: \(signed.isEmpty ? "(none in the final signature)" : signed.joined(separator: ", "))")
            let diagnostics = GXMGTokenAccess.diagnostics()
            for key in diagnostics.keys.sorted() {
                lines.append("\(key): \(String(describing: diagnostics[key] ?? "-"))")
            }
            return (granted, lines)
        }.value
    }
}

struct MGCacheExperimentView: View {
    @State private var log: [String] = []
    @State private var running = false
    @State private var lastGranted: Bool?

    var body: some View {
        Form {
            Section {
                Text(AL("Diagnostics for the splork MobileGestalt cache route (GestaltX GX access layer). Probing only — this page writes nothing, and a granted probe does not mean any feature has taken effect."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section(AL("Access Chain")) {
                Button(AL("Probe Live Access")) {
                    running = true
                    Task {
                        let result = await MGCacheDiagnostics.probe()
                        log = result.lines
                        lastGranted = result.granted
                        running = false
                    }
                }
                .disabled(running)
                if running { ProgressView() }
            }
            if let lastGranted {
                Section(AL("Latest Result")) {
                    Text(lastGranted ? AL("Live access granted (see log)") : AL("Live access denied (see log)"))
                        .foregroundStyle(lastGranted ? .green : .red)
                }
            }
            if !log.isEmpty {
                Section(AL("Log")) {
                    ForEach(Array(log.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(.caption, design: .monospaced))
                    }
                }
            }
        }
        .navigationTitle(AL("MG Cache Diagnostics"))
    }
}
