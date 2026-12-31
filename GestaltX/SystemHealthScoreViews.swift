// SPDX-License-Identifier: GPL-3.0-only
// System Health Score (系统健康评分) — read-only SwiftUI display.
//
// Shows the overall score and the four dimension scores, each with
// its reasons. The card always carries the disclaimer: the score is
// a diagnostic summary only, never a guarantee of safety or that a
// feature will work. It never writes anything: the score is computed
// from the current snapshot, the backup inventory (with read-only
// verification), a one-tap SafePatch simulation, the persisted
// change records and the Modified Values report.
import SwiftUI

struct SystemHealthScoreCard: View {
    /// The big score numeral scales with Dynamic Type (design
    /// plan 3.1; was a fixed 44pt).
    @ScaledMetric(relativeTo: .largeTitle) private var scorePointSize: CGFloat = 44
    @EnvironmentObject private var model: GestaltManager
    @Environment(\.homeDiagnosticsCache) private var diagnostics: HomeDiagnosticsCache?
    @State private var records: [RecordedChange] = []
    @State private var historyError: String?
    @State private var showingDetails = false

    /// The report for the current snapshot, or `nil` when the device
    /// has not been read yet. Prefers the shared diagnostics cache
    /// (computed once per input change on a background task, including
    /// the backup verification and the one-tap simulation) over
    /// recomputing on every body evaluation; falls back to direct
    /// computation when no cache is provided (for example the SwiftUI
    /// snapshot tests, which only supply a GestaltManager), so the
    /// rendered output is identical either way.
    private var healthScore: SystemHealthScore? {
        if let cached = diagnostics?.healthScore { return cached }
        guard model.snapshot != nil else { return nil }
        let report = LilaIntelligence.report(
            snapshot: model.snapshot, backups: model.backups,
            changeRecordCount: records.count)
        let verifications = RestoreIntelligence.verifyBackups(model.backups, against: model.working)
        let simulation = SafePatch.simulate(
            proposal: SafePatchProposal.oneTap(
                nativeAppleIntelligence: SafePatchProposal.isNativeAppleIntelligence(profile: report.profile)),
            snapshot: model.snapshot,
            currentDocument: model.working, backups: model.backups)
        return SystemHealthScorer.score(
            profile: report.profile, snapshot: model.snapshot,
            backups: model.backups, backupVerifications: verifications,
            simulation: simulation, recordedChanges: records,
            externalModificationCount: externalModificationCount)
    }

    /// Fields the Modified Values report found changed, minus the
    /// keys this app recorded: what remains was modified outside
    /// this app's records. The match is by key string (rows carry
    /// no layer); the known keys do not collide across layers.
    /// Prefers the cached count; the direct computation is only the
    /// fallback for a render without the cache.
    private var externalModificationCount: Int {
        if let cached = diagnostics?.externalModificationCount { return cached }
        let recordedKeys = Set(records.map(\.key))
        return ModifiedValues.report(for: model.snapshot).rows
            .filter { !recordedKeys.contains($0.key) }.count
    }

    /// The history error to display: the cache's, when the cache is
    /// present (it owns the history load), else this card's own.
    private var displayedHistoryError: String? {
        diagnostics?.historyError ?? historyError
    }

    var body: some View {
        GlassCard(cornerRadius: GlassTokens.cardRadius, tint: GlassTokens.heroTint) {
            VStack(alignment: .leading, spacing: GlassTokens.cardSpacing) {
                HStack(spacing: GlassTokens.rowSpacing) {
                    GlassIconPedestal(systemImage: "heart.text.square", tint: .gestaltAccent, size: GlassTokens.iconSize)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("System Health Score"))
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(L("Cache, compatibility, backup and modification risk, from real readings only."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                if model.snapshot == nil {
                    Text(L("Read the device first to score its health."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button(L(model.isBusy ? "Reading…" : "Read Device")) {
                        Task { await model.connect() }
                    }
                    .buttonStyle(GlassPrimaryButtonStyle())
                    .disabled(model.isBusy)
                    .opacity(model.isBusy ? 0.5 : 1)
                } else if let healthScore {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if let overall = healthScore.overallScore {
                            Text("\(overall)")
                                .font(.system(size: scorePointSize, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(.primary)
                            Text("/ 100 · \(healthScore.overallLevel.title)")
                                .font(.headline)
                                .foregroundStyle(.secondary)
                        } else {
                            Text(L("Unknown"))
                                .font(.title2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(healthScore.summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    ForEach(healthScore.dimensions) { dimension in
                        HStack(spacing: 8) {
                            Text(dimension.dimension.title)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                            Spacer()
                            if let score = dimension.score {
                                Text("\(score)")
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                Text("· \(dimension.level.title)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text(L("Unknown"))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    Button(showingDetails ? L("Hide Details") : L("Show Details")) {
                        showingDetails.toggle()
                    }
                    .font(.subheadline)

                    if showingDetails {
                        ForEach(healthScore.dimensions) { dimension in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(dimension.dimension.title)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                ForEach(Array(dimension.reasons.enumerated()), id: \.offset) { _, reason in
                                    Text("• \(reason)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }

                    if let displayedHistoryError {
                        Text(displayedHistoryError)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(SystemHealthScore.disclaimer)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(GlassTokens.cardPadding)
        }
        .onAppear { reloadHistory() }
        .onChange(of: model.working != nil) { _, _ in reloadHistory() }
    }

    private func reloadHistory() {
        // The shared cache owns the history load when it is present
        // (it reads the store on a background task); this disk read
        // is only the fallback for a render without the cache.
        guard diagnostics == nil else { return }
        guard let deviceID = RestoreIntelligence.installationDeviceID else {
            historyError = L("History is unavailable: no installation ID has been recorded yet.")
            records = []
            return
        }
        let store = ChangeRecordStore(
            directory: RestoreIntelligence.historyDirectory, deviceID: deviceID)
        do {
            records = try store.load()
            historyError = nil
        } catch {
            records = []
            historyError = L("The change history could not be read. No system changes were made.")
        }
    }
}
