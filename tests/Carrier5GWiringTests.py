# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for Standalone 5G (carrier bundle rebinding).

The Swift engine tests live in tests/Carrier5GEngineTests.swift and
need Xcode; these checks run anywhere and pin the write-path facts,
the safety invariants (permanent original backup, lock probe,
read-back verification), the home/registry wiring, localization
coverage and the CarrierSwitch attribution so a merge cannot
silently drop them.
"""
import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CARRIER5G = ROOT / "LilaShift" / "Facet" / "Carrier5G"


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def module_sources():
    return {p.name: p.read_text(encoding="utf-8")
            for p in sorted(CARRIER5G.glob("*.swift"))}


class Carrier5GWiringTests(unittest.TestCase):
    def test_module_files_exist(self):
        for name in ("CarrierBundleEngine.swift", "Carrier5GStore.swift",
                     "Carrier5GView.swift", "CarrierLabBuilder.swift"):
            self.assertIn(name, module_sources())

    def test_store_paths_and_slots(self):
        store = module_sources()["Carrier5GStore.swift"]
        self.assertIn(
            '"/private/var/mobile/Library/Carrier Bundles/BundleLinks"', store)
        self.assertIn('"/System/Library/Carrier Bundles/iPhone"', store)
        engine = module_sources()["CarrierBundleEngine.swift"]
        self.assertIn('"Carrier1Bundle.bundle"', engine)
        self.assertIn('"Carrier2Bundle.bundle"', engine)
        # OperatorNBundle.bundle is deliberately out of scope: the
        # engine must never name it as an operation target.
        self.assertNotIn('linkName: "OperatorNBundle', engine)
        self.assertNotIn('case .operator', engine)

    def test_target_candidates_cover_both_layouts(self):
        engine = module_sources()["CarrierBundleEngine.swift"]
        for needle in ('"/46000"', '"/CMCC_cn.bundle"',
                       '"/45412"', '"/CMCC_hk.bundle"',
                       '"/45501"', '"/CTM_mo.bundle"',
                       '"/NonPublicNetwork.bundle"'):
            self.assertIn(needle, engine)
        # Numeric layout is preferred over the named layout.
        self.assertLess(engine.index('"/46000"'),
                        engine.index('"/CMCC_cn.bundle"'))

    def test_original_backup_is_permanent(self):
        engine = module_sources()["CarrierBundleEngine.swift"]
        self.assertIn('".lilashift-original.bak"', engine)
        # Deleting backups refuses when the original is selected,
        # and when the live link is missing or not a symlink.
        self.assertIn("The original backup is kept permanently", engine)
        self.assertIn("Restore a configuration before deleting backups.",
                      engine)
        # The engine documents the no-pruning policy and never
        # calls its own delete path automatically.
        self.assertIn("never pruned", engine)
        self.assertNotIn("deleteBackups(", engine.split(
            "static func deleteBackups")[0])

    def test_lock_requires_reversibility_probe(self):
        engine = module_sources()["CarrierBundleEngine.swift"]
        self.assertIn("probeDirectoryModeControl", engine)
        set_locked = engine[engine.index("static func setLocked"):]
        set_locked = set_locked[:set_locked.index("static func", 10)]
        self.assertLess(set_locked.index("probeDirectoryModeControl"),
                        set_locked.index("0o555"))

    def test_switch_backs_up_verifies_and_rolls_back(self):
        engine = module_sources()["CarrierBundleEngine.swift"]
        for needle in ("nextBackupName", "readBack == target",
                       "rollbackAttempted", "rollbackSucceeded",
                       "is not a symbolic link; nothing was changed"):
            self.assertIn(needle, engine)
        # Unverified targets are refused unless explicitly allowed.
        self.assertIn("allowUnverifiedTarget", engine)

    def test_store_grants_bundlelinks_itself(self):
        store = module_sources()["Carrier5GStore.swift"]
        # Feasibility note: the Library root grant does not always
        # cover child-directory operations, so the store grants
        # (and force-grants) BundleLinks itself via the existing
        # Facet layer; no new access channel may appear here.
        self.assertIn("Hotd0g.grant(bundleLinksPath)", store)
        self.assertIn("Hotd0g.grantForced(bundleLinksPath)", store)
        self.assertIn("Hotd0g.consumeSavedTokens()", store)

    def test_no_unbacked_feature_promises(self):
        # Calibration (feasibility note, 2026-12-25): no-roaming
        # and no-+86 effects have no established key mapping in
        # either route. They must not appear as features anywhere
        # in the module, in any language.
        joined = "\n".join(module_sources().values())
        self.assertNotIn("免漫游", joined)
        self.assertNotIn("免 +86", joined)
        self.assertNotIn("免+86", joined)
        # The injection key set belongs to the lab builder ONLY:
        # the rebinding engine stays bundle-file-agnostic, and
        # neither the store nor the view may name plist keys.
        # (Lab mode itself is evidence-backed — see
        # CARRIER5G-LAB-DESIGN.md — but the keys stay in the one
        # file whose job they are.)
        builder = module_sources()["CarrierLabBuilder.swift"]
        for name in ("CarrierBundleEngine.swift", "Carrier5GStore.swift",
                     "Carrier5GView.swift"):
            self.assertNotIn("Show5GStandaloneSwitch", module_sources()[name], name)
            self.assertNotIn("ShowVoNRSwitch", module_sources()[name], name)
        for key in ("Show5GStandaloneSwitch", "Enable5GStandaloneByDefault",
                    "ShowVoNRSwitch", "EnableVoNRByDefault", "SupportsVoNR",
                    "Show5GStandaloneSwitchOnlyWhenEntitled"):
            self.assertIn(key, builder, key)
        self.assertNotIn("Overlay", module_sources()["CarrierBundleEngine.swift"])
        self.assertNotIn("Overlay", builder)
        # Roaming (2026-12-26 full-integration directive): the
        # key group is now injected by the lab builder from the
        # statically analysed key pool, but it is NOT
        # device-verified — the builder must carry that
        # disclaimer, and no user-facing line may promise a
        # roaming outcome.
        for key in ("IntlDataRoamingAllowed", "IntlDataRoamingExceptions",
                    "ShowVoiceRoamingSwitch", "VVMIgnoresIntlDataRoaming",
                    "RoamingLockCheck"):
            self.assertIn(key, builder, key)
        self.assertIn("not device-verified", builder)
        self.assertIn("must not promise a roaming outcome", builder)

    def test_lab_mode_wiring(self):
        builder = module_sources()["CarrierLabBuilder.swift"]
        # The build contract: original preserved inside the lab
        # bundle, per-slot bundle names, staged install, and an
        # on-disk verify before the bundle may take its name.
        for needle in ("carrier.plist", "carrier-original.plist",
                       "labBundleName", "buildBundle", "inject(into",
                       "verify(plistData", "lilashift-staging"):
            self.assertIn(needle, builder, needle)
        store = module_sources()["Carrier5GStore.swift"]
        # Lab bundles live in the var-area mirror of the system
        # layout, the store probes that parent separately, and
        # the build+switch path exists next to the stock rebind.
        self.assertIn(
            '"/private/var/mobile/Library/Carrier Bundles/iPhone"', store)
        for needle in ("applyLabProfile", "labEntryWrite", "isLabBinding",
                       "CarrierLabBuilder.buildBundle"):
            self.assertIn(needle, store, needle)
        # A lab binding must not be "recommended" away from.
        self.assertIn("if isLabBinding(status) { return nil }", store)
        view = module_sources()["Carrier5GView.swift"]
        for needle in ("canBuildLab", ".applyLab", "applyLab(slot",
                       "Build local profile and apply"):
            self.assertIn(needle, view, needle)
        engine = module_sources()["CarrierBundleEngine.swift"]
        self.assertIn('"CarrierLab1.bundle"', engine)
        self.assertIn('"Local lab profile"', engine)

    def test_one_tap_unlock_wiring(self):
        store = module_sources()["Carrier5GStore.swift"]
        # The batch entry is a thin loop over the per-slot lab
        # path; no second write path may grow beside it.
        self.assertIn("applyLabProfileAllSlots", store)
        batch = store[store.index("applyLabProfileAllSlots"):]
        batch = batch[:batch.index("static func", 10)]
        self.assertIn("applyLabProfile(slot:", batch)
        view = module_sources()["Carrier5GView.swift"]
        # The main flow is a single button plus restore; the
        # fine-grained controls live behind the collapsed
        # advanced disclosure, intact.
        for needle in ("One-tap unlock standalone 5G", "unlockAll",
                       "Advanced options", "DisclosureGroup",
                       "Restore both slots to default",
                       # Partial success must still name the other
                       # slot's outcome; the 6.1.1 G-line copy says
                       # its binding was updated rather than
                       # "done", which implied proven effect.
                       "The other slot's binding was updated"):
            self.assertIn(needle, view, needle)

    def test_lab_failure_copy_distinguishes_the_two_gates(self):
        store = module_sources()["Carrier5GStore.swift"]
        # Gate one (no readable binding) and gate two (binding
        # target invisible to this route) carry distinct copy;
        # the 60000023 field reports had both failures landing
        # on one shared line, indistinguishable in the alert.
        self.assertIn(
            "The current carrier binding could not be read", store)
        self.assertIn(
            "the current carrier profile could not be read to build "
            "a local profile from", store)
        self.assertNotIn(
            "The current carrier profile could not be read, so no "
            "local profile was built", store)
        # The readability pre-check keeps the listing error (its
        # NSError domain/code carries the POSIX errno) for the
        # log instead of swallowing it with try?.
        self.assertIn("listingError", store)
        self.assertNotIn("(try? FileManager.default.contentsOfDirectory",
                          store)
        # The refusal itself is unchanged: the pre-check still
        # gates on the listing plus the plist readability.
        self.assertIn("FileManager.default.isReadableFile", store)
        view = module_sources()["Carrier5GView.swift"]
        # When inspect cannot see the bound bundle, the one-tap
        # unlock and the per-slot lab entry grey out up front
        # and the page says why, instead of refusing on tap.
        self.assertIn("labSourceUnverifiable", view)
        self.assertIn("targetVisibility.isUnverifiable", view)
        self.assertIn(
            "the current carrier profile cannot be read and no "
            "local profile can be built", view)

    def test_home_and_route_wiring(self):
        self.assertIn("case carrier5G", read("LilaShift/LilaShiftDestination.swift"))
        self.assertIn("Carrier5GView()",
                      read("LilaShift/LilaShiftClassicPageHost.swift"))
        self.assertIn('page(id: "page.carrier5G"',
                      read("LilaShift/FeatureCatalog.swift"))
        self.assertIn('"page.carrier5G"',
                      read("LilaShift/LilaShiftToolDirectory.swift"))
        registry = read("LilaShift/LilaShiftFeatureRegistry.swift")
        self.assertIn('"page.carrier5G"', registry)
        self.assertIn("独立5G", registry)

    def test_swift_engine_tests_registered(self):
        pbxproj = read("LilaShift.xcodeproj/project.pbxproj")
        self.assertIn("Carrier5GEngineTests.swift", pbxproj)
        tests = read("tests/Carrier5GEngineTests.swift")
        for needle in ("testOriginalBackupSurvivesSecondSwitch",
                       "testSlotIsolation",
                       "testDeleteBackupGuards",
                       "testLockProbeAndRoundTrip",
                       "testLabInjectionIsIdempotent",
                       "testLabBuildCopiesBundleVerbatim",
                       "testLabRebuildFromLabKeepsFirstOriginal",
                       "testLabBuildFailureLeavesPreviousLabUntouched",
                       "testLabSwitchAndRestoreRoundTrip"):
            self.assertIn(needle, tests)

    def test_localization_covers_new_strings(self):
        strings = json.loads(read("LilaShift/Localizable.xcstrings"))["strings"]
        keys = set()
        for text in module_sources().values():
            keys.update(re.findall(r'\bL\("((?:[^"\\]|\\.)*)"\)', text))
        self.assertTrue(keys)
        for key in keys:
            self.assertIn(key, strings, key)
            loc = strings[key]["localizations"]
            self.assertIn("zh-Hans", loc, key)
            self.assertTrue(any(k.startswith("zh-Hant") for k in loc), key)
            self.assertIn("en", loc, key)

    def test_recommendation_requires_positive_cmcc_identification(self):
        store = module_sources()["Carrier5GStore.swift"]
        # The 6.1.1 G-line fix: the one-tap recommendation may
        # only fire from a positively identified stock CMCC
        # binding. The old body switched on currentTargetID with
        # `default: return .cmhk`, so every unidentified binding
        # (China Unicom, China Telecom, any foreign carrier, an
        # unreadable link) was recommended a cross-carrier rebind
        # to CMHK. That default must never come back.
        body = store[store.index("static func recommendedTarget"):]
        body = body[:body.index("static func", 10)]
        self.assertNotIn("default: return .cmhk", body)
        self.assertIn("currentTargetID(for: status) == .cmcc", body)
        self.assertIn("return .cmhk", body)
        # The decision is exposed separately so the page can say
        # WHY a slot got no recommendation instead of staying
        # silent (or, worse, planning a switch anyway).
        for needle in ("recommendationDecision",
                       "case operatorUnidentified",
                       "case bindingUnreadable",
                       "case labProfile",
                       "case keepCurrent"):
            self.assertIn(needle, store, needle)

    def test_state_layering_and_evidence_unknowns(self):
        store = module_sources()["Carrier5GStore.swift"]
        # The layered standalone state: read failure, unknown
        # operator, a stock profile without the switches, and
        # bound-but-system-unconfirmed are different states with
        # different copy; none of them may read as "in effect".
        for needle in ("enum CarrierStandaloneState",
                       "case bindingUnreadable",
                       "case operatorUnidentified",
                       "case profileHasNoStandaloneSwitches",
                       "case featureProfileBoundUnconfirmed",
                       "case labProfileBoundUnconfirmed",
                       "static func standaloneState"):
            self.assertIn(needle, store, needle)
        # The evidence record keeps every fact the app cannot
        # know as .unknown instead of filling it with a default:
        # device capability, current data line, plan inclusion,
        # carrier config version, Settings switch visibility and
        # system acceptance are not exposed to the app.
        for needle in ("struct CarrierSlotEvidence",
                       "deviceStandaloneSupport",
                       "isCurrentDataLine",
                       "planIncludesStandalone",
                       "carrierConfigVersion",
                       "settingsSwitchVisible",
                       "systemAccepted",
                       "enum CarrierNetworkEvidence",
                       "case unconfirmed"):
            self.assertIn(needle, store, needle)
        view = module_sources()["Carrier5GView.swift"]
        for needle in ("Standalone 5G evidence",
                       "Standalone 5G state",
                       "recommendationDecision",
                       "not yet proof of effect"):
            self.assertIn(needle, view, needle)

    def test_no_success_copy_claims_sa_effect(self):
        # A generated file, a written binding, a visible switch
        # or a status icon must never be presented as standalone
        # 5G being in effect; only an on-device check after a
        # restart can confirm acceptance, and the copy says so.
        joined = "\n".join(module_sources().values())
        for banned in ("独立 5G 已生效", "Standalone 5G is active",
                       "Standalone 5G is now in effect",
                       "5G SA is active", "已驻留"):
            self.assertNotIn(banned, joined, banned)
        view = module_sources()["Carrier5GView.swift"]
        self.assertIn("not yet proof of effect", view)
        # The plain "Done." completion alert implied the job was
        # finished at write time; it must not come back.
        self.assertNotIn('L("Done. Restart the iPhone', view)

    def test_third_party_notices_credit_carrierswitch(self):
        texts = []
        for path in ("THIRD_PARTY_NOTICES.md",
                     "LilaShift/Licenses/ThirdPartyNotices.txt"):
            text = read(path)
            texts.append(text)
            self.assertIn("https://github.com/campsv/CarrierSwitch", text, path)
            self.assertIn("CarrierSwitch (design reference, GPL-3.0)", text, path)
            self.assertIn("No CarrierSwitch code is copied", text, path)
        self.assertEqual(texts[0], texts[1])


if __name__ == "__main__":
    unittest.main()
