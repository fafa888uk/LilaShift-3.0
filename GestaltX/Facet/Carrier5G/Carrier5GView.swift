// SPDX-License-Identifier: GPL-3.0-only
//
//  Carrier5GView.swift
//  "Standalone 5G" tool page: per-slot carrier bundle
//  rebinding with permanent original backups, verified
//  write-back, optional BundleLinks locking and one-tap
//  restore. Hosted by FacetToolHost, so the hotd0g
//  availability gate and the blobswap token import come from
//  the Facet module unchanged.
//
//  Honest scope, mirrored in the copy below: rebinding only
//  makes the system render the TARGET bundle's own
//  configuration — the standalone 5G and VoNR switches appear
//  only when the target bundle carries them, which a stock
//  profile may not. Lab mode is the deliberate exception: it
//  builds a local bundle from the slot's own current profile
//  with the switch keys injected into the COPY (the original
//  file is preserved inside it), and binds the slot to that.
//  Bundles already on the device are never edited either way.
//  Lab mode also injects an international-roaming key group
//  into the copy (key pool from static analysis); that group
//  is not device-verified, so no copy here promises a roaming
//  outcome, and dialing-prefix behaviour does not change.
//

import Combine
import SwiftUI

@MainActor
final class Carrier5GModel: ObservableObject {
    @Published private(set) var status: Carrier5GStatus?
    @Published private(set) var busy = false
    @Published var alertMessage: String?
    @Published private(set) var logLines: [String] = []
    @Published var selectedTarget: [CarrierSlot: CarrierTargetID] = [.slot1: .cmhk, .slot2: .cmhk]
    @Published var lockAfterSwitch = false
    @Published var allowUnverifiedTarget = false
    @Published var qpeSingleSIM = false {
        didSet { UserDefaults.standard.set(qpeSingleSIM, forKey: Self.qpeKey) }
    }

    private static let qpeKey = "Carrier5G.qpeSingleSIM.v1"

    init() {
        qpeSingleSIM = UserDefaults.standard.bool(forKey: Self.qpeKey)
    }

    var isLoaded: Bool { status != nil }

    /// Whether the current access route can actually change
    /// directory entries, per the entry-write probe (60000017).
    /// Every write control on the page keys off this: on a
    /// read-only route the buttons are disabled up front instead
    /// of failing at the first rename with a bare errno.
    var canWrite: Bool { status?.entryWrite == .available }

    /// Lab mode additionally needs entry writes in the lab
    /// bundle's parent directory; both probes must pass.
    var canBuildLab: Bool {
        status?.entryWrite == .available && status?.labEntryWrite == .available
    }

    /// Whether any slot's bound bundle is invisible to this
    /// access route (inspect's lstat on the link target failed
    /// with a sandbox errno, not ENOENT). The lab build reads
    /// that bundle as its base, so the pre-check would refuse;
    /// the page greys the lab controls out up front and says
    /// why instead of letting the tap eat the refusal.
    var labSourceUnverifiable: Bool {
        CarrierSlot.allCases.contains {
            slotStatus($0)?.targetVisibility.isUnverifiable ?? false
        }
    }

    /// The same verdict for one slot (the per-slot lab block).
    func labSourceUnverifiable(for slot: CarrierSlot) -> Bool {
        slotStatus(slot)?.targetVisibility.isUnverifiable ?? false
    }

    func slotStatus(_ slot: CarrierSlot) -> CarrierSlotStatus? {
        status?.status(for: slot)
    }

    /// Slots the one-tap recommendation applies to (QPE+eSIM
    /// single-SIM mode scopes it to slot 1 only).
    var recommendationSlots: [CarrierSlot] {
        qpeSingleSIM ? [.slot1] : CarrierSlot.allCases
    }

    func recommendation(for slot: CarrierSlot) -> CarrierTargetID? {
        guard recommendationSlots.contains(slot),
              let slotStatus = slotStatus(slot) else { return nil }
        return Carrier5GStore.recommendedTarget(for: slotStatus)
    }

    /// The recommendation decision for one slot, reason
    /// included, so the recommendation section can say why a
    /// slot got no plan (unidentified operator, unreadable
    /// binding) instead of silently showing nothing for it.
    func recommendationDecision(for slot: CarrierSlot) -> CarrierRecommendationDecision? {
        guard recommendationSlots.contains(slot),
              let slotStatus = slotStatus(slot) else { return nil }
        return Carrier5GStore.recommendationDecision(for: slotStatus)
    }

    var hasRecommendation: Bool {
        CarrierSlot.allCases.contains { recommendation(for: $0) != nil }
    }

    func refresh() {
        run { log in Carrier5GStore.loadStatus(log: log) } deadlineSeconds: 30 apply: { [weak self] loaded in
            self?.status = loaded
        }
    }

    func applyRecommended() {
        let plan: [(CarrierSlot, CarrierTargetID)] = recommendationSlots.compactMap { slot in
            recommendation(for: slot).map { (slot, $0) }
        }
        guard !plan.isEmpty else { return }
        let lock = lockAfterSwitch
        let unverified = allowUnverifiedTarget
        run { log in
            var results: [CarrierOperationResult] = []
            for (slot, target) in plan {
                results.append(Carrier5GStore.applyTarget(
                    slot: slot, target: target, lockAfter: lock,
                    allowUnverifiedTarget: unverified, log: log))
            }
            return (results, Carrier5GStore.loadStatus(log: log))
        } apply: { [weak self] outcome in
            self?.status = outcome.1
            self?.report(outcome.0)
        }
    }

    func apply(slot: CarrierSlot) {
        guard let target = selectedTarget[slot] else { return }
        let lock = lockAfterSwitch
        let unverified = allowUnverifiedTarget
        run { log in
            let result = Carrier5GStore.applyTarget(
                slot: slot, target: target, lockAfter: lock,
                allowUnverifiedTarget: unverified, log: log)
            return ([result], Carrier5GStore.loadStatus(log: log))
        } apply: { [weak self] outcome in
            self?.status = outcome.1
            self?.report(outcome.0)
        }
    }

    func applyLab(slot: CarrierSlot) {
        let lock = lockAfterSwitch
        run { log in
            let result = Carrier5GStore.applyLabProfile(
                slot: slot, lockAfter: lock, log: log)
            return ([result], Carrier5GStore.loadStatus(log: log))
        } apply: { [weak self] outcome in
            self?.status = outcome.1
            self?.report(outcome.0)
        }
    }

    /// One-tap unlock: every slot is built and bound in turn
    /// through the store's batch wrapper; the per-slot results
    /// are reported individually so a slot this route cannot
    /// handle is named in plain language instead of failing
    /// the whole run.
    func unlockAll() {
        let lock = lockAfterSwitch
        run { log in
            let results = Carrier5GStore.applyLabProfileAllSlots(
                lockAfter: lock, log: log)
            return (Array(zip(CarrierSlot.allCases, results)),
                    Carrier5GStore.loadStatus(log: log))
        } apply: { [weak self] outcome in
            self?.status = outcome.1
            self?.reportUnlock(outcome.0)
        }
    }

    private func reportUnlock(_ pairs: [(CarrierSlot, CarrierOperationResult)]) {
        for (_, result) in pairs {
            logLines.append((result.ok ? "✓ " : "✗ ") + result.message)
            logLines.append(contentsOf: result.warnings)
        }
        let failures = pairs.filter { !$0.1.ok }
        guard !failures.isEmpty else {
            alertMessage = L("Done — not yet proof of effect. Restart the iPhone, then check Settings → Cellular → Voice & Data: the change counts as accepted only if the Standalone 5G switch appears there.")
            return
        }
        var lines = failures.map { pair in
            slotName(pair.0) + ": " + (pair.1.userMessage
                ?? L("The operation did not complete. See the log below for details."))
        }
        if pairs.contains(where: { $0.1.ok }) {
            lines.append(L("The other slot's binding was updated; restart the iPhone and check its Standalone 5G switch in Settings."))
        }
        alertMessage = lines.joined(separator: "\n")
    }

    private func slotName(_ slot: CarrierSlot) -> String {
        switch slot {
        case .slot1: return L("Slot 1")
        case .slot2: return L("Slot 2")
        }
    }

    func restoreOriginal(slot: CarrierSlot) {
        run { log in
            let result = Carrier5GStore.restoreOriginal(slot: slot, log: log)
            return ([result], Carrier5GStore.loadStatus(log: log))
        } apply: { [weak self] outcome in
            self?.status = outcome.1
            self?.report(outcome.0)
        }
    }

    func restoreBackup(slot: CarrierSlot, name: String) {
        run { log in
            let result = Carrier5GStore.restoreBackup(slot: slot, name: name, log: log)
            return ([result], Carrier5GStore.loadStatus(log: log))
        } apply: { [weak self] outcome in
            self?.status = outcome.1
            self?.report(outcome.0)
        }
    }

    func restoreAllDefaults() {
        run { log in
            let results = Carrier5GStore.restoreAllDefaults(log: log)
            return (results, Carrier5GStore.loadStatus(log: log))
        } apply: { [weak self] outcome in
            self?.status = outcome.1
            self?.report(outcome.0)
        }
    }

    func setLocked(_ locked: Bool) {
        run { log in
            let result = Carrier5GStore.setLocked(locked, log: log)
            return ([result], Carrier5GStore.loadStatus(log: log))
        } apply: { [weak self] outcome in
            self?.status = outcome.1
            self?.report(outcome.0)
        }
    }

    func deleteBackup(slot: CarrierSlot, name: String) {
        run { log in
            let result = Carrier5GStore.deleteBackup(slot: slot, name: name, log: log)
            return ([result], Carrier5GStore.loadStatus(log: log))
        } apply: { [weak self] outcome in
            self?.status = outcome.1
            self?.report(outcome.0)
        }
    }

    private func report(_ results: [CarrierOperationResult]) {
        for result in results {
            logLines.append((result.ok ? "✓ " : "✗ ") + result.message)
            logLines.append(contentsOf: result.warnings)
        }
        if let first = results.first(where: { !$0.ok }) {
            alertMessage = first.userMessage
                ?? L("The operation did not complete. See the log below for details.")
        } else if !results.isEmpty {
            alertMessage = L("Done — not yet proof of effect. Restart the iPhone, then check Settings → Cellular → Voice & Data: the change counts as accepted only if the Standalone 5G switch appears there.")
        }
    }

    /// Every operation races a deadline (status reads 30 s,
    /// writes 60 s): a stuck channel used to leave this page
    /// on a spinner forever, because the detached work had no
    /// bound and busy only cleared when it returned.
    private func run<T: Sendable>(_ work: @escaping @Sendable (@escaping (String) -> Void) -> T,
                                  deadlineSeconds: Double = 60,
                                  apply: @escaping (T) -> Void) {
        guard !busy else { return }
        busy = true
        let collector = LineCollector(tag: "carrier5g")
        Task {
            let result: Result<T, Error> = await WorkDeadline.run(
                stage: LilaCopy.localized("运营商绑定操作", "Carrier binding operation"),
                seconds: deadlineSeconds) {
                work { collector.add($0) }
            }
            logLines.append(contentsOf: collector.snapshot)
            busy = false
            switch result {
            case .success(let value):
                apply(value)
            case .failure(let error):
                alertMessage = error.localizedDescription
            }
        }
    }
}

struct Carrier5GView: View {
    @StateObject private var model = Carrier5GModel()
    @State private var pending: PendingAction?
    @State private var showAdvanced = false

    private enum PendingAction: Identifiable {
        case apply(CarrierSlot)
        case applyLab(CarrierSlot)
        case applyRecommended
        case unlockAll
        case restoreOriginal(CarrierSlot)
        case restoreAll
        case setLocked(Bool)

        var id: String {
            switch self {
            case .apply(let slot): return "apply-\(slot.rawValue)"
            case .applyLab(let slot): return "apply-lab-\(slot.rawValue)"
            case .applyRecommended: return "apply-recommended"
            case .unlockAll: return "unlock-all"
            case .restoreOriginal(let slot): return "restore-\(slot.rawValue)"
            case .restoreAll: return "restore-all"
            case .setLocked(let locked): return "lock-\(locked)"
            }
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.large) {
                if model.isLoaded {
                    unlockSection
                    statusSection
                    evidenceSection
                    advancedGroup
                    logSection
                } else if model.busy {
                    ProgressView(L("Reading the current carrier bindings…"))
                } else {
                    Text(L("The current carrier bindings could not be read. Check the access channel, then reopen this page."))
                        .font(.footnote)
                        .foregroundStyle(LilaColors.muted)
                }
            }
            .padding(LilaSpacing.large)
            .lilaContentWidth()
        }
        .background(LilaAuroraBackground())
        .navigationTitle(LilaCopy.localized("独立 5G", "Standalone 5G"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if !model.isLoaded { model.refresh() } }
        .alert(L("LilaShift"), isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )) {
            Button(L("OK")) { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
        .confirmationDialog(
            confirmTitle,
            isPresented: Binding(
                get: { pending != nil },
                set: { if !$0 { pending = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let pending {
                Button(confirmButtonTitle, role: .destructive) {
                    let action = pending
                    self.pending = nil
                    perform(action)
                }
                Button(L("Cancel"), role: .cancel) { self.pending = nil }
            }
        } message: {
            Text(confirmMessage)
        }
    }

    // MARK: Sections

    /// The whole main flow: one button builds the lab profile
    /// for every slot and binds it, with restore-to-default as
    /// the secondary action. Everything finer-grained lives in
    /// the collapsed advanced group below.
    private var unlockSection: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                sectionTitle(L("Standalone 5G"), symbol: "lock.open.fill")
                Text(L("For each slot, a local carrier bundle is built from the slot's current profile with the standalone 5G and VoNR switches switched on, and the slot is bound to it. The current binding is backed up first, and the change only takes effect after a restart."))
                    .font(.subheadline)
                    .foregroundStyle(LilaColors.muted)
                Button(L("One-tap unlock standalone 5G")) { pending = .unlockAll }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.busy || !model.canBuildLab
                        || model.labSourceUnverifiable
                        || (model.status?.directoryLocked ?? false))
                if model.status?.directoryLocked == true {
                    Text(L("BundleLinks is locked. Unlock it below before changing a binding."))
                        .font(.footnote)
                        .foregroundStyle(LilaColors.muted)
                } else if model.labSourceUnverifiable {
                    Text(L("This access route cannot see the system carrier bundle folder, so the current carrier profile cannot be read and no local profile can be built."))
                        .font(.footnote)
                        .foregroundStyle(LilaColors.muted)
                } else if !model.canBuildLab {
                    Text(L("The current access route can read the bindings but cannot change them, so one-tap unlock is unavailable here."))
                        .font(.footnote)
                        .foregroundStyle(LilaColors.muted)
                }
                Divider()
                Text(L("Puts both slots back on their original bindings and restores the directory permission recorded before the first lock."))
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
                Button(L("Restore both slots to default"), role: .destructive) {
                    pending = .restoreAll
                }
                .buttonStyle(.bordered)
                .disabled(model.busy || !model.canWrite)
            }
        }
    }

    /// Everything that used to be the page: per-slot target
    /// pickers and stock rebinding, the step-by-step lab entry,
    /// backups, locking, the single-SIM scope, the unverified
    /// target switch and the explanatory cards — kept intact,
    /// behind one collapsed disclosure so the main flow stays
    /// a single tap.
    private var advancedGroup: some View {
        DisclosureGroup(isExpanded: $showAdvanced) {
            VStack(alignment: .leading, spacing: LilaSpacing.large) {
                recommendationSection
                ForEach(CarrierSlot.allCases, id: \.rawValue) { slot in
                    slotSection(slot)
                }
                lockSection
                qpeSection
                advancedSection
                effectsSection
                checklistSection
            }
            .padding(.top, LilaSpacing.large)
        } label: {
            sectionTitle(L("Advanced options"), symbol: "slider.horizontal.3")
        }
    }

    private var statusSection: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                sectionTitle(L("Current status"), symbol: "antenna.radiowaves.left.and.right")
                if let status = model.status {
                    labelledRow(L("Access channel"), status.accessChannel)
                    labelledRow(L("BundleLinks directory"),
                                String(format: "%04o", status.directoryMode)
                                    + (status.directoryLocked ? " · " + L("Locked") : ""))
                    labelledRow(L("Directory permission control (chmod probe)"),
                                status.modeControlProbePassed ? L("Yes") : L("No"))
                    labelledRow(L("Rebinding write access"),
                                entryWriteText(status))
                    if let error = status.accessError, !error.isEmpty {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(LilaColors.error)
                    }
                }
                ForEach(CarrierSlot.allCases, id: \.rawValue) { slot in
                    Divider()
                    slotStatusRows(slot)
                }
                Button(L("Re-read status")) { model.refresh() }
                    .buttonStyle(.bordered)
                    .disabled(model.busy)
            }
        }
    }

    @ViewBuilder
    private func slotStatusRows(_ slot: CarrierSlot) -> some View {
        if let slotStatus = model.slotStatus(slot) {
            labelledRow(slotTitle(slot),
                        localizedBundleName(CarrierBundleEngine.displayName(forTarget: slotStatus.linkTarget)))
            if let code = CarrierBundleEngine.operatorCode(forTarget: slotStatus.linkTarget) {
                labelledRow(L("Carrier code"), code)
            }
            // The layered standalone state, in its own words:
            // never borrowed from the write result, and no
            // wording here can say standalone 5G is in effect.
            labelledRow(L("Standalone 5G state"),
                        standaloneStateText(slotStatus))
            if let target = slotStatus.linkTarget {
                Text(target)
                    .font(.caption.monospaced())
                    .foregroundStyle(LilaColors.muted)
                    .textSelection(.enabled)
            }
            if slotStatus.linkTarget != nil {
                switch slotStatus.targetVisibility {
                case .confirmed:
                    EmptyView()
                case .missing:
                    Text(L("The bound bundle no longer exists on this device. Restore the original binding below before relying on this slot."))
                        .font(.footnote)
                        .foregroundStyle(LilaColors.error)
                case .unverifiable:
                    // Neutral, no action advice (60000017):
                    // the route simply cannot see /System; the
                    // 60000016 build showed the red "deleted"
                    // alarm here on a healthy binding.
                    Text(L("This access route cannot see the system carrier bundle folder, so it cannot be confirmed whether the bound bundle still exists. That does not mean it was deleted, and the binding itself is not a problem."))
                        .font(.footnote)
                        .foregroundStyle(LilaColors.muted)
                }
            }
            if let error = slotStatus.accessError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(LilaColors.error)
            }
        }
    }

    /// The §5 evidence card: the facts behind the standalone
    /// question, one row each, with unknown shown as unknown.
    /// Nothing here is filled in from the other slot, from a
    /// default, or from the fact that a write succeeded.
    private var evidenceSection: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                sectionTitle(L("Standalone 5G evidence"), symbol: "doc.text.magnifyingglass")
                Text(L("The system does not tell apps the device's standalone capability, which line is the current data line, or whether a plan includes standalone 5G, so those stay unknown here instead of being filled in with guesses."))
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
                ForEach(CarrierSlot.allCases, id: \.rawValue) { slot in
                    Divider()
                    evidenceRows(slot)
                }
                Text(L("Whether the system accepted a binding, and whether the current network is NR, NSA or LTE, can only be confirmed on the device after a restart — in Settings, and with your carrier for plan questions."))
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
            }
        }
    }

    @ViewBuilder
    private func evidenceRows(_ slot: CarrierSlot) -> some View {
        if let slotStatus = model.slotStatus(slot) {
            let evidence = Carrier5GStore.evidence(for: slotStatus)
            Text(slotTitle(slot))
                .font(.subheadline.bold())
                .foregroundStyle(LilaColors.ink)
            labelledRow(L("Device standalone 5G support"),
                        boolEvidenceText(evidence.deviceStandaloneSupport))
            labelledRow(L("Current data line"),
                        boolEvidenceText(evidence.isCurrentDataLine))
            labelledRow(L("Plan includes standalone 5G"),
                        boolEvidenceText(evidence.planIncludesStandalone))
            labelledRow(L("Bound carrier profile"),
                        stringEvidenceText(evidence.boundProfileName))
            if case .known(let code) = evidence.boundOperatorCode {
                labelledRow(L("Carrier code"), code)
            }
            labelledRow(L("Carrier configuration version"),
                        stringEvidenceText(evidence.carrierConfigVersion))
            labelledRow(L("Standalone switch shown in Settings"),
                        L("Check on the device"))
            labelledRow(L("System accepted the current binding"),
                        L("Unconfirmed"))
            labelledRow(L("Current network type"),
                        L("Unconfirmed"))
        }
    }

    private var recommendationSection: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                sectionTitle(L("Recommended setup"), symbol: "wand.and.stars")
                ForEach(model.recommendationSlots, id: \.rawValue) { slot in
                    if let decision = model.recommendationDecision(for: slot) {
                        switch decision {
                        case .recommend(let target):
                            Text(L("Slot plan:") + " " + slotTitle(slot) + " → "
                                + localizedTargetName(target))
                                .font(.subheadline)
                                .foregroundStyle(LilaColors.ink)
                        case .keepCurrent:
                            Text(slotTitle(slot) + ": " + L("already on a profile with the standalone switches; keeping it."))
                                .font(.subheadline)
                                .foregroundStyle(LilaColors.muted)
                        case .labProfile:
                            Text(slotTitle(slot) + ": " + L("Already on the local lab profile."))
                                .font(.subheadline)
                                .foregroundStyle(LilaColors.muted)
                        case .operatorUnidentified:
                            // Not a missing plan: a deliberate
                            // refusal to guess. An unidentified
                            // operator is never recommended
                            // another carrier's profile.
                            Text(slotTitle(slot) + ": " + L("Bound to a carrier profile that cannot be positively identified, so no cross-carrier change is recommended for this slot."))
                                .font(.subheadline)
                                .foregroundStyle(LilaColors.muted)
                        case .bindingUnreadable:
                            Text(slotTitle(slot) + ": " + L("The current binding could not be read, so no recommendation can be made for this slot."))
                                .font(.subheadline)
                                .foregroundStyle(LilaColors.muted)
                        }
                    }
                }
                if let status = model.status, status.entryWrite != .available {
                    Text(L("The current access route can read the carrier bindings but cannot change them. Changing a binding needs a route that can write inside BundleLinks; so far only an install whose app itself runs without a sandbox is confirmed to work. The controls on this page open automatically when the route can write."))
                        .font(.footnote)
                        .foregroundStyle(LilaColors.muted)
                }
                Button(L("Apply the recommended setup")) { pending = .applyRecommended }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.busy || !model.hasRecommendation || !model.canWrite)
                Text(L("The recommendation is a starting point: every slot can also be set individually below."))
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
            }
        }
    }

    @ViewBuilder
    private func slotSection(_ slot: CarrierSlot) -> some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                sectionTitle(slotTitle(slot), symbol: "simcard")
                if let slotStatus = model.slotStatus(slot) {
                    labelledRow(L("Currently bound"),
                                localizedBundleName(CarrierBundleEngine.displayName(forTarget: slotStatus.linkTarget)))
                }
                Picker(L("Target carrier bundle"), selection: targetBinding(for: slot)) {
                    ForEach(CarrierTargetID.allCases, id: \.self) { target in
                        Text(localizedTargetName(target)).tag(target)
                    }
                }
                .pickerStyle(.menu)
                Text(targetNote(for: model.selectedTarget[slot] ?? .cmhk))
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
                HStack(spacing: LilaSpacing.medium) {
                    Button(L("Apply to this slot")) { pending = .apply(slot) }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.busy || !model.canWrite
                            || (model.status?.directoryLocked ?? false))
                    Button(L("Restore default")) { pending = .restoreOriginal(slot) }
                        .buttonStyle(.bordered)
                        .disabled(model.busy || !model.canWrite
                            || model.slotStatus(slot)?.originalBackup == nil)
                }
                if model.status?.directoryLocked == true {
                    Text(L("BundleLinks is locked. Unlock it below before changing a binding."))
                        .font(.footnote)
                        .foregroundStyle(LilaColors.muted)
                }
                labBlock(slot)
                backupsList(slot)
            }
        }
        .accessibilityIdentifier("carrier5g.slot.\(slot.rawValue)")
    }

    @ViewBuilder
    private func labBlock(_ slot: CarrierSlot) -> some View {
        Divider()
        Text(L("Local lab profile"))
            .font(.subheadline.bold())
            .foregroundStyle(LilaColors.ink)
        Text(L("Builds a local carrier bundle from this slot's current profile, with the standalone 5G and VoNR switches switched on inside its carrier.plist, then binds the slot to that bundle. Restoring the default binding undoes it completely."))
            .font(.footnote)
            .foregroundStyle(LilaColors.muted)
        if let slotStatus = model.slotStatus(slot),
           Carrier5GStore.isLabBinding(slotStatus) {
            Text(L("Already on the local lab profile."))
                .font(.footnote)
                .foregroundStyle(LilaColors.success)
        }
        Button(L("Build local profile and apply")) { pending = .applyLab(slot) }
            .buttonStyle(.bordered)
            .disabled(model.busy || !model.canBuildLab
                || model.labSourceUnverifiable(for: slot)
                || (model.status?.directoryLocked ?? false))
        if model.labSourceUnverifiable(for: slot) {
            Text(L("This access route cannot see the system carrier bundle folder, so the current carrier profile cannot be read and no local profile can be built."))
                .font(.footnote)
                .foregroundStyle(LilaColors.muted)
        } else if !model.canBuildLab {
            Text(L("The current access route can read the carrier bindings but cannot change them. Changing a binding needs a route that can write inside BundleLinks; so far only an install whose app itself runs without a sandbox is confirmed to work. The controls on this page open automatically when the route can write."))
                .font(.footnote)
                .foregroundStyle(LilaColors.muted)
        }
        Text(L("Whether this iPhone accepts a locally built carrier bundle can only be confirmed on the device after a restart. If the slot loses service or the switches do not appear, restore the default binding and restart again."))
            .font(.footnote)
            .foregroundStyle(LilaColors.muted)
    }

    @ViewBuilder
    private func backupsList(_ slot: CarrierSlot) -> some View {
        if let slotStatus = model.slotStatus(slot), !slotStatus.backups.isEmpty {
            Divider()
            Text(L("Backups"))
                .font(.subheadline.bold())
                .foregroundStyle(LilaColors.ink)
            ForEach(slotStatus.backups, id: \.name) { backup in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: LilaSpacing.small) {
                        Text(localizedBundleName(CarrierBundleEngine.displayName(forTarget: backup.target)))
                            .font(.subheadline)
                            .foregroundStyle(LilaColors.ink)
                        if backup.isOriginal {
                            Text(L("Original · kept permanently"))
                                .font(.caption.bold())
                                .foregroundStyle(LilaColors.success)
                        }
                        Spacer()
                        Button(L("Restore")) {
                            model.restoreBackup(slot: slot, name: backup.name)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(model.busy || !model.canWrite)
                        if !backup.isOriginal {
                            Button(L("Delete")) {
                                model.deleteBackup(slot: slot, name: backup.name)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(LilaColors.error)
                            .disabled(model.busy || !model.canWrite)
                        }
                    }
                    Text(backup.savedAt, format: .dateTime)
                        .font(.caption)
                        .foregroundStyle(LilaColors.muted)
                    Text(backup.target)
                        .font(.caption2.monospaced())
                        .foregroundStyle(LilaColors.muted)
                }
            }
        }
    }

    private var lockSection: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                sectionTitle(L("Lock BundleLinks"), symbol: "lock")
                if let status = model.status {
                    labelledRow(L("Directory state"),
                                status.directoryLocked ? L("Locked (0555)") : L("Unlocked"))
                    if status.directoryLocked {
                        Button(L("Unlock BundleLinks")) { pending = .setLocked(false) }
                            .buttonStyle(.bordered)
                            .disabled(model.busy || !status.modeControlProbePassed)
                        if !status.modeControlProbePassed {
                            Text(L("This route cannot unlock the directory. Unlock it from the same install that locked it."))
                                .font(.footnote)
                                .foregroundStyle(LilaColors.muted)
                        }
                    } else if status.modeControlProbePassed {
                        Button(L("Lock BundleLinks (0555)")) { pending = .setLocked(true) }
                            .buttonStyle(.bordered)
                            .disabled(model.busy)
                    } else {
                        Text(L("Locking is not offered on this access route: it cannot be verified that the directory could be unlocked again afterwards."))
                            .font(.footnote)
                            .foregroundStyle(LilaColors.muted)
                    }
                }
                Text(L("Locking makes the directory read-only so the binding cannot be rewritten casually. It is optional and off by default; restore stays possible after unlocking."))
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
            }
        }
    }

    private var qpeSection: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                sectionTitle(L("Single-SIM mode"), symbol: "person.crop.square.filled.and.at.rectangle")
                Toggle(L("QPE + eSIM single-SIM mode"), isOn: $model.qpeSingleSIM)
                    .font(.subheadline)
                Text(L("For devices using one physical QPE card with an eSIM setup: the one-tap recommendation then only plans slot 1 and leaves slot 2 untouched. Individual slot settings below are not affected."))
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
            }
        }
    }

    private var advancedSection: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                sectionTitle(L("Advanced"), symbol: "slider.horizontal.3")
                Toggle(L("Lock BundleLinks after switching"), isOn: $model.lockAfterSwitch)
                    .font(.subheadline)
                Toggle(L("Allow targets that cannot be verified"), isOn: $model.allowUnverifiedTarget)
                    .font(.subheadline)
                    .disabled(!model.canWrite)
                if !model.canWrite {
                    Text(L("The current route cannot write, so this switch has no effect."))
                        .font(.footnote)
                        .foregroundStyle(LilaColors.muted)
                }
                Text(L("On some access routes the system bundle folder cannot be read, so a target's existence cannot be confirmed before writing. Off by default: unverified targets are refused. Turning this on writes the binding on trust and relies on the read-back check and the backup."))
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
            }
        }
    }

    private var effectsSection: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                sectionTitle(L("What changes"), symbol: "info.circle")
                Text(L("Standalone 5G: the CMHK, CTM and NonPublicNetwork profiles carry the system's Standalone 5G switch. With one of them bound, the switch can appear under Settings → Cellular → Voice & Data after a restart; whether it does is decided by the system, and this page cannot confirm it."))
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
                Text(L("VoNR voice calls: the same profiles carry the VoNR switch, so calls can stay on 5G instead of dropping to 4G."))
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
                Text(L("Rebinding only changes which profile the system reads; the carrier bundles already on this iPhone are never edited. The local lab profile is the one exception: it is a copy built and owned by LilaShift, and the original profile file is kept inside it unchanged."))
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
                Text(L("An iOS update can rebuild these bindings and quietly undo the change; the status above always shows the binding actually in place."))
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
            }
        }
    }

    private var checklistSection: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                sectionTitle(L("After restarting"), symbol: "checklist")
                Text(L("1. Open Settings → Cellular and pick the SIM you changed."))
                    .font(.footnote).foregroundStyle(LilaColors.muted)
                Text(L("2. Under Voice & Data, check that the Standalone 5G switch is now shown, and turn it on."))
                    .font(.footnote).foregroundStyle(LilaColors.muted)
                Text(L("3. Make a call and confirm it stays on 5G if you enabled VoNR."))
                    .font(.footnote).foregroundStyle(LilaColors.muted)
                Text(L("4. If a slot has no service, come back here and use Restore default for that slot, then restart again."))
                    .font(.footnote).foregroundStyle(LilaColors.muted)
                Text(L("5. If the Standalone 5G switch does not appear, the system did not accept the binding: restore the default binding for that slot and restart again. Your carrier can confirm whether your plan includes standalone 5G and whether your area has standalone coverage."))
                    .font(.footnote).foregroundStyle(LilaColors.muted)
            }
        }
    }

    private var logSection: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                HStack {
                    sectionTitle(L("Log"), symbol: "text.alignleft")
                    Spacer()
                    if model.busy { ProgressView() }
                }
                if model.logLines.isEmpty {
                    Text(L("Operations and warnings are recorded here."))
                        .font(.caption)
                        .foregroundStyle(LilaColors.muted)
                } else {
                    Text(model.logLines.joined(separator: "\n"))
                        .font(.caption.monospaced())
                        .foregroundStyle(LilaColors.muted)
                        .textSelection(.enabled)
                }
            }
        }
    }

    // MARK: Helpers

    private func sectionTitle(_ title: String, symbol: String) -> some View {
        HStack(spacing: LilaSpacing.small) {
            Image(systemName: symbol)
                .foregroundStyle(LilaColors.brand)
            Text(title)
                .font(.headline)
                .foregroundStyle(LilaColors.ink)
        }
    }

    /// The layered standalone state in words. Each case gets
    /// its own sentence: a read failure is not blamed on the
    /// carrier, an unidentified operator is not dressed up as
    /// a permission problem, and a bound profile is stated as
    /// bound-and-unconfirmed, never as in effect.
    private func standaloneStateText(_ slotStatus: CarrierSlotStatus) -> String {
        switch Carrier5GStore.standaloneState(for: slotStatus) {
        case .bindingUnreadable:
            return L("The binding could not be read, so no standalone state can be given for this slot.")
        case .operatorUnidentified:
            return L("Bound to a carrier profile that cannot be positively identified, so no cross-carrier change is recommended for this slot.")
        case .profileHasNoStandaloneSwitches:
            return L("The bound stock profile carries no standalone 5G switch of its own.")
        case .featureProfileBoundUnconfirmed:
            return L("A profile carrying the standalone switches is bound. Whether the system accepted it is unconfirmed until the switch appears in Settings after a restart.")
        case .labProfileBoundUnconfirmed:
            return L("The local lab profile is bound. Whether the system accepts it is unconfirmed until the switch appears in Settings after a restart.")
        }
    }

    private func boolEvidenceText(_ evidence: CarrierEvidence<Bool>) -> String {
        switch evidence {
        case .known(let value): return value ? L("Yes") : L("No")
        case .unknown: return L("Unknown")
        }
    }

    private func stringEvidenceText(_ evidence: CarrierEvidence<String>) -> String {
        switch evidence {
        case .known(let value): return value
        case .unknown: return L("Unknown")
        }
    }

    /// The probe verdict as the status section shows it.
    private func entryWriteText(_ status: Carrier5GStatus) -> String {
        switch status.entryWrite {
        case .available: return L("Available")
        case .deniedBySandbox, .deniedByDAC, .dataWriteOnly:
            return L("Unavailable on this access route")
        case .notProbed: return L("Not probed (directory is locked)")
        case .failed: return L("Probe failed")
        }
    }

    private func labelledRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(LilaColors.muted)
            Spacer()
            Text(value)
                .font(.subheadline)
                .foregroundStyle(LilaColors.ink)
                .multilineTextAlignment(.trailing)
        }
    }

    private func slotTitle(_ slot: CarrierSlot) -> String {
        switch slot {
        case .slot1: return L("Slot 1")
        case .slot2: return L("Slot 2")
        }
    }

    private func targetBinding(for slot: CarrierSlot) -> Binding<CarrierTargetID> {
        Binding(
            get: { model.selectedTarget[slot] ?? .cmhk },
            set: { model.selectedTarget[slot] = $0 })
    }

    private func localizedTargetName(_ target: CarrierTargetID) -> String {
        switch target {
        case .cmcc: return L("China Mobile (CMCC)")
        case .cmhk: return L("CMHK")
        case .ctm: return L("CTM")
        case .nonPublic: return L("NonPublicNetwork")
        }
    }

    private func localizedBundleName(_ raw: String) -> String {
        switch raw {
        case "China Mobile (CMCC)": return L("China Mobile (CMCC)")
        case "China Unicom": return L("China Unicom")
        case "China Telecom": return L("China Telecom")
        case "China Broadnet": return L("China Broadnet")
        case "CMHK": return L("CMHK")
        case "CTM": return L("CTM")
        case "NonPublicNetwork": return L("NonPublicNetwork")
        case "Local lab profile": return L("Local lab profile")
        case "Unknown": return L("Unknown")
        default: return raw
        }
    }

    private func targetNote(for target: CarrierTargetID) -> String {
        switch target {
        case .cmcc:
            return L("The stock China Mobile profile. The standalone 5G and VoNR switches stay hidden, exactly as shipped.")
        case .cmhk:
            return L("China Mobile Hong Kong profile. Its own configuration includes the standalone 5G and VoNR switches, which appear after a restart.")
        case .ctm:
            return L("CTM Macau profile. Its own configuration includes the standalone 5G and VoNR switches, which appear after a restart.")
        case .nonPublic:
            return L("Generic non-public-network profile. Its own configuration includes the standalone 5G and VoNR switches, which appear after a restart. Community experience often prefers it on Qualcomm-baseband models.")
        }
    }

    // MARK: Confirmation

    private var confirmTitle: String {
        switch pending {
        case .apply, .applyLab, .applyRecommended: return L("Change the carrier binding?")
        case .unlockAll: return L("Unlock standalone 5G?")
        case .restoreOriginal, .restoreAll: return L("Restore the original binding?")
        case .setLocked(let locked): return locked ? L("Lock BundleLinks?") : L("Unlock BundleLinks?")
        case nil: return ""
        }
    }

    private var confirmButtonTitle: String {
        switch pending {
        case .apply, .applyLab, .applyRecommended: return L("Change binding")
        case .unlockAll: return L("Unlock")
        case .restoreOriginal, .restoreAll: return L("Restore")
        case .setLocked(let locked): return locked ? L("Lock") : L("Unlock")
        case nil: return ""
        }
    }

    private var confirmMessage: String {
        switch pending {
        case .apply(let slot):
            return L("Slot plan:") + " " + slotTitle(slot) + " → "
                + localizedTargetName(model.selectedTarget[slot] ?? .cmhk)
                + ". " + L("The current binding is backed up first, and the change only takes effect after a restart.")
        case .applyLab:
            return L("A local carrier bundle is built from the current profile and this slot is bound to it. The current binding is backed up first, and the change only takes effect after a restart.")
        case .applyRecommended:
            return L("Each planned slot is backed up first, and the changes only take effect after a restart.")
        case .unlockAll:
            return L("For each slot, a local carrier bundle is built from the slot's current profile with the standalone 5G and VoNR switches switched on, and the slot is bound to it. The current binding is backed up first, and the change only takes effect after a restart.")
                + " " + LilaCopy.localized("注意：卡槽 1 与卡槽 2 都会被改写，不只当前卡槽。", "Note: both slot 1 and slot 2 are rewritten, not just the current slot.")
        case .restoreOriginal(let slot):
            return slotTitle(slot) + ": " + L("the original binding saved before the first switch is put back, and the change only takes effect after a restart.")
        case .restoreAll:
            return L("Both slots go back to their original bindings and the directory permission is restored. The changes only take effect after a restart.")
        case .setLocked(let locked):
            return locked
                ? L("The directory becomes read-only. You can unlock it here at any time; switching and restoring need it unlocked first.")
                : L("The directory becomes writable again, so bindings can be changed or restored.")
        case nil: return ""
        }
    }

    private func perform(_ action: PendingAction) {
        switch action {
        case .apply(let slot): model.apply(slot: slot)
        case .applyLab(let slot): model.applyLab(slot: slot)
        case .applyRecommended: model.applyRecommended()
        case .unlockAll: model.unlockAll()
        case .restoreOriginal(let slot): model.restoreOriginal(slot: slot)
        case .restoreAll: model.restoreAllDefaults()
        case .setLocked(let locked): model.setLocked(locked)
        }
    }
}
