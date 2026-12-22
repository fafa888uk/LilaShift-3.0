// SPDX-License-Identifier: GPL-3.0-only
//
//  MGCacheExperiment.swift
//  LilaShift — splork mgcache experimental path (feat/splork-mgcache)
//
//  Minimal experimental entry for the splork MobileGestalt cache route
//  (huami1314/splork, GPL-3.0; see CacheTokenAccess.{h,m} in this folder and
//  the THIRD_PARTY_NOTICES.md splork entry).
//
//  Phase 1 scope ONLY:
//    - read cache info
//    - reversible R/W test (writes original bytes back, flips one byte,
//      verifies, restores, verifies)
//    - write the region code (CacheExtra key h63QSdBCiT/z0WU6rdQv6Q),
//      with first-write backup of the original plist and full readback
//    - restore the saved backup
//
//  This view is deliberately NOT wired into the home page, the Aurora
//  registry, or any existing feature path. It is reached only from the
//  developer/diagnostics area while the branch is under device testing.
//  Nothing here touches GestaltManager's staged-document write path:
//  results are reported as file-level evidence only and must not be
//  presented as a feature having taken effect.

import SwiftUI

enum MGCacheExperiment {
    // Upstream splork接法 (huami1314/splork, ContentView.swift):
    // hd_cache_* results are received as Any? and read through the
    // asDict helper — the Swift side never annotates NSDictionary,
    // and the region code goes in as a plain String. (The earlier
    // NSDictionary / NSString annotations failed to compile in the
    // splork test build, run 51080505161, in exactly five spots.)
    // Only wiring difference from upstream: the converted result is
    // adapted to this view's (ok, lines, info) tuple.
    private static func run(_ body: @escaping () -> Any?) async -> (ok: Bool, lines: [String], info: [String: Any]) {
        await Task.detached(priority: .userInitiated) {
            let r = asDict(body())
            let lines = r["lines"] as? [String] ?? []
            let ok = r.bool("ok")
            let info: [String: Any] = Dictionary(uniqueKeysWithValues: r.compactMap { pair in
                guard let key = pair.key as? String else { return nil }
                return (key, pair.value)
            })
            return (ok, lines, info)
        }.value
    }

    static func readInfo() async -> (ok: Bool, lines: [String], info: [String: Any]) {
        await run { hd_cache_read_info() }
    }

    static func rwTest() async -> (ok: Bool, lines: [String], info: [String: Any]) {
        await run { hd_cache_rw_test() }
    }

    static func writeRegion(code: String) async -> (ok: Bool, lines: [String], info: [String: Any]) {
        await run { hd_cache_write_region(code) }
    }

    static func restoreBackup() async -> (ok: Bool, lines: [String], info: [String: Any]) {
        await run { hd_cache_restore_backup() }
    }
}

/// Small helpers to read the shim's NSDictionary results without the repeated casting.
/// (Verbatim from upstream splork, ContentView.swift.)
private func asDict(_ v: Any?) -> [AnyHashable: Any] { v as? [AnyHashable: Any] ?? [:] }

private extension Dictionary where Key == AnyHashable {
    func str(_ k: String) -> String { self[k] as? String ?? "" }
    func bool(_ k: String) -> Bool { self[k] as? Bool ?? false }
}

struct MGCacheExperimentView: View {
    @State private var regionCode: String = "LL"
    @State private var log: [String] = []
    @State private var running = false
    @State private var lastOK: Bool?

    var body: some View {
        Form {
            Section {
                Text(AL("Experimental path: splork MobileGestalt cache read/write (iOS 27.3+ race token). File-level verification only; this does not mean any feature has taken effect."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section(AL("Cache")) {
                Button(AL("Read Cache Info")) { perform { await MGCacheExperiment.readInfo() } }
                Button(AL("Reversible Read/Write Test")) { perform { await MGCacheExperiment.rwTest() } }
            }
            .disabled(running)
            Section(AL("Region Code (CacheExtra)")) {
                TextField(AL("Region Code"), text: $regionCode)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                Button(AL("Write Region Code (Backs Up First, Verifies After)")) {
                    let code = regionCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                    perform { await MGCacheExperiment.writeRegion(code: code) }
                }
                Button(AL("Restore Original Backup"), role: .destructive) { perform { await MGCacheExperiment.restoreBackup() } }
            }
            .disabled(running)
            if let lastOK {
                Section(AL("Latest Result")) {
                    Text(lastOK ? AL("Completed and Verified by Readback") : AL("Failed (See Log)"))
                        .foregroundStyle(lastOK ? .green : .red)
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
        .navigationTitle(AL("MG Cache Experiment"))
    }

    private func perform(_ action: @escaping () async -> (ok: Bool, lines: [String], info: [String: Any])) {
        running = true
        Task {
            let result = await action()
            log = result.lines
            lastOK = result.ok
            running = false
        }
    }
}
