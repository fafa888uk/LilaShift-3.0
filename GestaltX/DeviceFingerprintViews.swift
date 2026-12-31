// SPDX-License-Identifier: GPL-3.0-only
// Device Capability Fingerprint (设备能力指纹) — read-only SwiftUI
// display.
//
// Shows the stored fingerprint for this device (when one exists),
// the current fingerprint from the latest read, and what changed
// between them. A change to the product type, OS build, cache layout
// or slot count flags that the previously recorded support scope may
// no longer apply and re-verification is needed. "Save fingerprint"
// only writes the app's own history file, never the MobileGestalt
// cache. A device that has never been read has no fingerprint —
// the card says so, instead of showing a default one.
import SwiftUI

/// Environment override for the fingerprint capture time, used
/// only by snapshot tests to fix the candidate capture time.
/// The recorded line always comes from the verified saved record.
private struct FingerprintRecordedAtKey: EnvironmentKey {
    static let defaultValue: Date? = nil
}

extension EnvironmentValues {
    var fingerprintRecordedAt: Date? {
        get { self[FingerprintRecordedAtKey.self] }
        set { self[FingerprintRecordedAtKey.self] = newValue }
    }
}

struct DeviceFingerprintCard: View {
    @EnvironmentObject private var model: GestaltManager
    @Environment(\.fingerprintRecordedAt) private var fingerprintRecordedAt
    @State private var stored: DeviceFingerprint?
    @State private var fingerprintError: String?
    @State private var didLoadStored = false
    @State private var saveMessage: String?
    @State private var showingDetails = false

    /// The current fingerprint from the latest read, or `nil` when
    /// the device has not been read yet. The capture time is the
    /// live clock unless a snapshot test freezes it through
    /// `fingerprintRecordedAt` (see above).
    private var current: DeviceFingerprint? { captureCurrent() }

    private func captureCurrent() -> DeviceFingerprint? {
        guard let snapshot = model.snapshot else { return nil }
        let report = LilaIntelligence.report(
            snapshot: snapshot, backups: model.backups)
        return DeviceFingerprintCapture.capture(
            profile: report.profile, snapshot: snapshot,
            recordedAt: fingerprintRecordedAt ?? Date())
    }

    private var comparison: FingerprintComparison? {
        guard let stored, let current else { return nil }
        return DeviceFingerprintCapture.compare(stored: stored, current: current)
    }

    var body: some View {
        GlassCard(cornerRadius: GlassTokens.cardRadius, tint: GlassTokens.heroTint) {
            VStack(alignment: .leading, spacing: GlassTokens.cardSpacing) {
                HStack(spacing: GlassTokens.rowSpacing) {
                    GlassIconPedestal(systemImage: "cpu", tint: .gestaltAccent, size: GlassTokens.iconSize)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Device Capability Fingerprint"))
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(L("This device's real capabilities and build, recorded locally with a SHA-256 digest."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                if model.snapshot == nil {
                    Text(L("Read the device first to capture its fingerprint."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button(L(model.isBusy ? "Reading…" : "Read Device")) {
                        Task { await model.connect() }
                    }
                    .buttonStyle(GlassPrimaryButtonStyle())
                    .disabled(model.isBusy)
                    .opacity(model.isBusy ? 0.5 : 1)
                } else if let current {
                    if didLoadStored && stored == nil && fingerprintError == nil {
                        Text(L("No fingerprint has been recorded for this device yet."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else if let comparison {
                        if comparison.differentDevice {
                            Text(L("The stored fingerprint belongs to a different device. It was not used."))
                                .font(.subheadline)
                                .foregroundStyle(.red)
                        } else if comparison.changes.isEmpty {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                Text(L("Fingerprint unchanged since it was recorded."))
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                            }
                        } else {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                Text(String(format: L("%d fields changed since the fingerprint was recorded."), comparison.changes.count))
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                            }
                            if comparison.invalidatesSupportScope {
                                Text(L("The recorded support scope may no longer apply. Re-verification is needed before staging."))
                                    .font(.subheadline)
                                    .foregroundStyle(.red)
                            }
                        }
                    }

                    if let stored, comparison?.differentDevice == false {
                        Text(String(format: L("Recorded %@ · Digest %@"), stored.recordedAt.formatted(date: .abbreviated, time: .shortened), String(stored.digest.prefix(16))))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Button(showingDetails ? L("Hide Details") : L("Show Details")) {
                        showingDetails.toggle()
                    }
                    .font(.subheadline)

                    if showingDetails, let comparison, !comparison.changes.isEmpty {
                        ForEach(comparison.changes) { change in
                            HStack(spacing: 8) {
                                Text(change.displayName)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("\(change.old) → \(change.new)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    Button(L("Save current fingerprint")) {
                        // Record the actual explicit save time, not the time
                        // of the most recent SwiftUI body evaluation.
                        if let candidate = captureCurrent() { saveCurrent(candidate) }
                    }
                    .buttonStyle(GlassPrimaryButtonStyle())

                    if let saveMessage {
                        Text(saveMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let fingerprintError {
                        Text(fingerprintError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    Text(L("The fingerprint is stored only on this device, in the app's own history. It is never sent anywhere."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(GlassTokens.cardPadding)
        }
        .onAppear { loadStored() }
        .onChange(of: model.working != nil) { _, _ in loadStored() }
    }

    private func loadStored() {
        defer { didLoadStored = true }
        guard let deviceID = RestoreIntelligence.installationDeviceID else {
            fingerprintError = L("History is unavailable: no installation ID has been recorded yet.")
            stored = nil
            return
        }
        let store = DeviceFingerprintStore(
            directory: RestoreIntelligence.historyDirectory, deviceID: deviceID)
        do {
            stored = try store.load()
            fingerprintError = nil
        } catch {
            stored = nil
            fingerprintError = L("The device fingerprint could not be read. No system changes were made.")
        }
    }

    private func saveCurrent(_ fingerprint: DeviceFingerprint) {
        guard let deviceID = RestoreIntelligence.installationDeviceID else {
            fingerprintError = L("History is unavailable: no installation ID has been recorded yet.")
            return
        }
        let store = DeviceFingerprintStore(
            directory: RestoreIntelligence.historyDirectory, deviceID: deviceID)
        do {
            try store.save(fingerprint)
            stored = fingerprint
            saveMessage = L("Fingerprint saved.")
            fingerprintError = nil
        } catch {
            saveMessage = nil
            fingerprintError = L("The device fingerprint could not be saved. No system changes were made.")
        }
    }
}
