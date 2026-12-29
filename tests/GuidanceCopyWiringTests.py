# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the 2026-12-29 guidance batch.

Field findings behind the batch (lease-chain reliability review,
2026-12-29): the device-read failure presentation collapsed
distinct causes onto one misleading sentence. A probe timeout in
connect() was stored as a read failure while the refresh path
settled the same round as "not checked"; the hotd0g 60-second
backoff and a bundle ID that does not match the certificate's
bound ID both surfaced through the parent-grant branch and were
presented as a missing Siri entitlement; an interrupted swap's
leftover backup aborted later races with no category of its own.

The batch is presentation-only — the lease chain's acquisition
logic (GXMGTokenAccess / GXHotd0gAccess / MobileGestaltAccess /
DeviceAccessLease) is untouched apart from two diagnostics
surfaces the classification reads:

- GXHotd0gAccess diagnostics expose nextRetryRemaining and
  GXMGTokenAccess records swapRecoveryFailed in the attempt
  diagnostics at its swap-recovery abort points.
- DeviceAccessProvider classifies every recorded D-layer failure
  (LiveReadFailureCategory), the home banner keys its copy and
  next action off the category, connect() lands a timed-out
  round as unconfirmed, and the signing health page names the
  bundle-ID mismatch with its cause and fix.
"""
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MANAGER = ROOT / "GestaltX" / "GestaltManager.swift"
HOME = ROOT / "GestaltX" / "AuroraHomeView.swift"
HEALTH = ROOT / "GestaltX" / "SystemTweaksView.swift"
GXMG = ROOT / "GestaltX" / "Splork" / "GXMGTokenAccess.m"
GXHD = ROOT / "GestaltX" / "Splork" / "GXHotd0gAccess.m"
GENERATOR = ROOT / "scripts" / "generate_localization.py"
CATALOG = ROOT / "GestaltX" / "Localizable.xcstrings"

PARENT_KEY = (
    "Parent authorization is not in effect: the signing profile "
    "lacks the Siri entitlement or the VoiceShortcuts exception. "
    "Register the App ID with Siri and App Groups enabled, then "
    "sign again.")
COOLDOWN_KEY = (
    "Device reading is paused briefly: the system refused "
    "repeated attempts, so the access channel is cooling down. "
    "Wait for the countdown to finish, then read again.")
BUNDLE_KEY = (
    "The installed app's bundle ID does not match the bundle ID "
    "bound to the signing certificate, so the system refused the "
    "connection. This is not a missing Siri entitlement. "
    "Reinstall the matching package from the official install "
    "page, or sign again with the certificate's own bundle ID.")
SWAP_KEY = (
    "The previous read was interrupted and left the access data "
    "in a swapped state, so this read stopped before touching "
    "it. Read again \u2014 the next attempt restores the leftover "
    "state first. If it keeps happening, restart LilaShift and "
    "try again.")
ALL_LOCALES = {"en", "es", "fa", "ja", "ko", "ru", "vi",
               "zh-Hans", "zh-Hant-HK", "zh-Hant-TW"}


def read(path):
    return path.read_text(encoding="utf-8")


def body(source, start_marker, end_marker):
    start = source.index(start_marker)
    end = source.index(end_marker, start)
    return source[start:end]


class GuidanceCategoryWiringTests(unittest.TestCase):
    def test_category_enum_covers_the_five_banner_states(self):
        manager = read(MANAGER)
        enum = body(manager, "enum LiveReadFailureCategory",
                    "private static var failureCategoryStorage")
        for case in ("noGroup", "parentGrant", "bundleMismatch",
                     "coolingDown", "raceFailed", "swapContaminated",
                     "protectedGroup", "probeTimedOut"):
            self.assertIn(f"case {case}", enum)

    def test_recorded_failure_carries_category_and_deadline(self):
        manager = read(MANAGER)
        self.assertIn("static var lastLiveReadFailureCategory", manager)
        self.assertIn("static var lastLiveReadRetryDeadline", manager)
        self.assertIn("static var lastLiveReadNextRetryRemaining", manager)
        record = body(manager, "private static func recordLiveReadFailure",
                      "private static func clearLiveReadFailure")
        self.assertIn("category: LiveReadFailureCategory?", record)
        self.assertIn("nextRetryDeadline: Date?", record)
        self.assertIn("failureCategoryStorage = category", record)
        clear = body(manager, "private static func clearLiveReadFailure",
                     "private static func signedGroupEvidence")
        self.assertIn("failureCategoryStorage = nil", clear)
        self.assertIn("nextRetryDeadlineStorage = nil", clear)

    def test_direct_no_group_records_are_classified(self):
        manager = read(MANAGER)
        self.assertEqual(manager.count("category: .noGroup"), 2)


class GuidanceMappingWiringTests(unittest.TestCase):
    def test_parent_block_checks_cooldown_and_bundle_before_siri_copy(self):
        mapping = body(read(MANAGER),
                       "private static func mgCacheFailureKey",
                       "static func releaseLiveAccess")
        parent_at = mapping.index("GXMGTokenError.parentGrant")
        block = mapping[parent_at:]
        # Both transient states are checked before the genuine
        # parent-grant copy can be returned.
        self.assertLess(block.index("mgCacheCoolingDownRemaining()"),
                        block.index(PARENT_KEY))
        self.assertLess(block.index("mgCacheSignedBundleMismatch()"),
                        block.index(PARENT_KEY))
        self.assertIn(COOLDOWN_KEY, block)
        self.assertIn(BUNDLE_KEY, block)

    def test_swap_flag_maps_to_its_own_copy_and_category(self):
        mapping = body(read(MANAGER),
                       "private static func mgCacheFailureKey",
                       "static func releaseLiveAccess")
        self.assertIn('diagnostics["swapRecoveryFailed"]', mapping)
        self.assertIn(SWAP_KEY, mapping)
        # The swap branch precedes the parent-grant block: an
        # interrupted swap is not a signing problem.
        self.assertLess(mapping.index('diagnostics["swapRecoveryFailed"]'),
                        mapping.index("GXMGTokenError.parentGrant"))
        category = body(read(MANAGER),
                        "static func mgCacheFailureCategory",
                        "static func releaseLiveAccess")
        self.assertIn(".swapContaminated", category)
        self.assertIn(".coolingDown", category)
        self.assertIn(".bundleMismatch", category)

    def test_bundle_mismatch_rule_matches_the_shim(self):
        manager = read(MANAGER)
        mismatch = body(manager, "private static func mgCacheSignedBundleMismatch",
                        "static func mgCacheFailureCategory")
        self.assertIn('effectiveEntitlementValue(forKey: "application-identifier")',
                      mismatch)
        self.assertIn('!appID.hasSuffix("." + bundleID)', mismatch)

    def test_acquire_records_category_and_cooldown_deadline(self):
        manager = read(MANAGER)
        acquire = body(manager, "private static func acquireMGCacheAccess",
                       "private static func mgCacheGroupEvidence")
        self.assertIn("mgCacheFailureCategory(code: handle", acquire)
        self.assertIn("category == .coolingDown", acquire)
        self.assertIn("mgCacheCoolingDownRemaining()", acquire)


class GuidanceDiagnosticsWiringTests(unittest.TestCase):
    def test_hotd0g_diagnostics_expose_backoff_remaining(self):
        gxhd = read(GXHD)
        diagnostics = body(gxhd, "+ (NSDictionary<NSString *, id> *)diagnostics",
                           "+ (NSString *)descriptionForError")
        self.assertIn('@"nextRetryRemaining"', diagnostics)
        self.assertIn("gNextRetry", diagnostics)
        # The Swift helper reads exactly that field.
        manager = read(MANAGER)
        helper = body(manager, "private static func mgCacheCoolingDownRemaining",
                      "private static func mgCacheSignedBundleMismatch")
        self.assertIn("GXHotd0gAccess.diagnostics()", helper)
        self.assertIn('diagnostics["nextRetryRemaining"]', helper)

    def test_race_records_swap_recovery_flag_at_abort_points(self):
        gxmg = read(GXMG)
        self.assertEqual(gxmg.count('diagnostics[@"swapRecoveryFailed"] = @YES;'), 4)

    def test_manager_publishes_category_and_deadline(self):
        manager = read(MANAGER)
        self.assertIn("@Published private(set) var deviceAccessFailureCategory",
                      manager)
        self.assertIn("@Published private(set) var deviceAccessRetryDeadline",
                      manager)
        settle = body(manager, "private func updateMobileGestaltAccess",
                      "func connect(showErrorAlert")
        self.assertIn("DeviceAccessProvider.lastLiveReadFailureCategory", settle)
        self.assertIn("DeviceAccessProvider.lastLiveReadRetryDeadline", settle)


class GuidanceConnectTimeoutWiringTests(unittest.TestCase):
    def test_timed_out_round_is_not_a_read_error(self):
        manager = read(MANAGER)
        probe = body(manager, "private func applyLiveProbeOutcome",
                     "private func updateMobileGestaltAccess")
        self.assertIn("deviceAccessFailureCategory = .probeTimedOut", probe)
        connect = body(manager, "func connect(showErrorAlert: Bool = true)",
                       "deviceAccessNote = nil\n        isBusy = true")
        # Inside the gate's failure branch the error slot is
        # assigned for a denied round only.
        self.assertIn("if outcome == .denied", connect)
        self.assertIn("lastLiveReadError = deviceAccessNote", connect)
        self.assertLess(connect.index("if outcome == .denied"),
                        connect.index("lastLiveReadError = deviceAccessNote"))


class GuidanceHomeBannerWiringTests(unittest.TestCase):
    def test_banner_keys_copy_and_action_off_category(self):
        home = read(HOME)
        banner = body(home, "private var readRecoveryNextStep",
                      "private var deviceOverviewCard")
        for case in (".parentGrant", ".bundleMismatch", ".noGroup",
                     ".raceFailed", ".coolingDown", ".probeTimedOut",
                     ".swapContaminated", ".protectedGroup"):
            self.assertIn(f"case {case}", banner)
        action = body(home, "private var readRecoveryAction",
                      "private var readRecoveryNextStep")
        self.assertIn(".signingHealth", action)
        self.assertIn(".cooldownRetry", action)

    def test_banner_surfaces_for_unconfirmed_rounds(self):
        home = read(HOME)
        banner = body(home, "private var readRecovery: some View",
                      "private var readRecoveryActionRow")
        self.assertIn("model.deviceAccessFailureCategory != nil", banner)
        self.assertIn("model.deviceAccessNote", banner)

    def test_cooldown_retry_counts_down_and_stays_disabled(self):
        home = read(HOME)
        row = body(home, "private var readRecoveryActionRow",
                   "private var readAgainButton")
        self.assertIn("TimelineView(.periodic(from: .now, by: 1))", row)
        self.assertIn("deviceAccessRetryDeadline", row)
        self.assertIn("remaining > 0", row)
        self.assertIn('.signingHealth"', row)
        self.assertIn("page.signingHealth", row)


class GuidanceSigningHealthWiringTests(unittest.TestCase):
    def test_health_page_names_bundle_mismatch_with_fix(self):
        health = read(HEALTH)
        self.assertIn("@State private var bundleMismatch = false", health)
        self.assertIn("bundleMismatch = Hotd0g.bundleMismatch()", health)
        self.assertIn("包名与证书不一致", health)
        # The cause: first-message refusal, parent grant never
        # lands — and the honest framing that it is not an
        # authorization problem, plus the reinstall next step.
        self.assertIn("父级授权拿不到，设备读取因此失败", health)
        self.assertIn("其实不是授权的问题", health)
        self.assertIn("到官网直装页重新安装与证书对应的正规包", health)

    def test_health_note_follows_recorded_category(self):
        health = read(HEALTH)
        note = body(health, "private static func parentGrantFailureNote",
                    "private static func currentVerdict")
        self.assertIn("DeviceAccessProvider.lastLiveReadFailureCategory", note)
        self.assertIn(COOLDOWN_KEY, note)
        self.assertIn(BUNDLE_KEY, note)
        self.assertIn(PARENT_KEY, note)
        # The category decides before the unclassified fallback.
        self.assertLess(note.index("lastLiveReadFailureCategory"),
                        note.index("Hotd0g.bundleMismatch()"))


class GuidanceLocalizationWiringTests(unittest.TestCase):
    def test_new_keys_are_fully_localized(self):
        generator = read(GENERATOR)
        catalog = json.loads(read(CATALOG))["strings"]
        for key in (COOLDOWN_KEY, BUNDLE_KEY, SWAP_KEY):
            self.assertIn(key, generator)
            self.assertIn(key, catalog)
            locales = catalog[key]["localizations"]
            self.assertEqual(set(locales), ALL_LOCALES)


if __name__ == "__main__":
    unittest.main()
