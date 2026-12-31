# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the two-tier region write mode.

Owner decision 2026-12-23: the China one-tap presets get two
user-selectable region modes on the China Unlock and China eSIM
Unlock cards. Region-code-only (the default, and the historical
one-tap behavior) stages only the region code; Full US — an
explicit opt-in — stages the sales-region suffix (LL/A) in the
same batch. The device's verified US regulatory model number
used to ride along automatically; since the 2026-12-26 iMessage
fix batch it sits behind its own switch (default off), because
the model number is a hardware-identity field and Apple
Intelligence does not need it. When the switch is on, the model
number is staged only through the preview's existing
`applyModel` route, set from the verified
`USRegulatoryModelMapping` entry for this device; a device with
no verified entry stages no model number, never a guessed one,
and the cards carry the Full US risk warning plus that note.
Restores decide suffix/model recovery by snapshot diff, never
by the mode selected at restore time.
"""
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CAPABILITIES = ROOT / "GestaltX" / "Capabilities.swift"
MANAGER = ROOT / "GestaltX" / "GestaltManager.swift"
CONTENT_VIEW = ROOT / "GestaltX" / "ContentView.swift"
GENERATOR = ROOT / "scripts" / "generate_localization.py"
CATALOG = ROOT / "GestaltX" / "Localizable.xcstrings"

MODE_LABEL_KEY = "Region Mode"
TIER_ONE_TITLE_KEY = "Region Code Only (LL)"
TIER_TWO_TITLE_KEY = "Full US (LL + LL/A)"
TIER_ONE_DETAIL_KEY = (
    "Writes only the region code; China-model dual-SIM "
    "compatibility is preserved.")
RISK_KEY = (
    "Full US also changes the sales region. If the sales suffix "
    "does not match the hardware, the system may rebuild the "
    "entire device configuration cache from factory values at "
    "restart, and this change and all previous ones will be "
    "lost. China-model dual-SIM may also be affected. Region "
    "Code Only has none of these risks.")
# The pre-split warning text stays in the catalog; it is no
# longer rendered now that the model number has its own switch.
LEGACY_RISK_KEY = (
    "Full US also changes the sales region and the model number. "
    "If the sales suffix or the model number does not match the "
    "hardware, the system may rebuild the entire device "
    "configuration cache from factory values at restart, and this "
    "change and all previous ones will be lost. China-model "
    "dual-SIM may also be affected. Region Code Only has none of "
    "these risks.")
MODEL_TOGGLE_KEY = "Also write the US model number"
MODEL_RISK_KEY = (
    "The model number is a hardware-identity field. One that "
    "does not match the hardware can affect identity-bound "
    "services (Face ID, iMessage and FaceTime activation) and "
    "can make the system rebuild the whole cache at restart. "
    "Apple Intelligence does not need it, so it is off by "
    "default.")
NO_MODEL_NOTE_KEY = (
    "This device's model is not in the supported table, so Full "
    "US will not write a model number.")
ALL_KEYS = (MODE_LABEL_KEY, TIER_ONE_TITLE_KEY, TIER_TWO_TITLE_KEY,
            TIER_ONE_DETAIL_KEY, RISK_KEY, LEGACY_RISK_KEY,
            MODEL_TOGGLE_KEY, MODEL_RISK_KEY, NO_MODEL_NOTE_KEY)
ALL_LOCALES = {"en", "es", "fa", "ja", "ko", "ru", "vi",
               "zh-Hans", "zh-Hant-HK", "zh-Hant-TW"}
# Since 6.4.10 the staged sales region follows the chosen
# region preset (US by default): the unlock stages the
# selection's region, the eSIM+region preset the stored choice.
REGION_ID_TERNARIES = {
    "func stageChinaUnlock()":
        'chinaUnlockRegionMode == .fullUS ? selection.regionCodeID : "keep"',
    "func stageChinaESIMRegion()":
        'chinaUnlockRegionMode == .fullUS ? ChinaUnlockRegionChoice.stored : "keep"',
}
MODEL_GATES = {
    "func stageChinaUnlock()":
        "if chinaUnlockRegionMode == .fullUS, "
        "selection.regionCodeID == ChinaUnlock.regionCodeID,\n"
        "               chinaUnlockIncludesUSModel, "
        "let usModel = chinaUnlockUSModelPreset",
    "func stageChinaESIMRegion()":
        "if chinaUnlockRegionMode == .fullUS, "
        "ChinaUnlockRegionChoice.stored == ChinaUnlock.regionCodeID,\n"
        "           chinaUnlockIncludesUSModel, "
        "let usModel = chinaUnlockUSModelPreset",
}


def read(path):
    return path.read_text(encoding="utf-8")


def body(source, start_marker, end_marker):
    start = source.index(start_marker)
    end = source.index(end_marker, start)
    return source[start:end]


class RegionModeTierWiringTests(unittest.TestCase):
    def test_mode_enum_keeps_region_code_only_as_default(self):
        capabilities = read(CAPABILITIES)
        enum = body(capabilities, "enum ChinaUnlockRegionMode",
                    "enum PresetChoice")
        self.assertIn("case regionCodeOnly, fullUS", enum)
        # The stored preference falls back to region-code-only.
        self.assertIn("else { return .regionCodeOnly }", enum)
        # Both modes carry their card-facing titles.
        self.assertIn('L("' + TIER_ONE_TITLE_KEY + '")', enum)
        self.assertIn('L("' + TIER_TWO_TITLE_KEY + '")', enum)

    def test_setter_persists_the_mode_in_one_place(self):
        setter = body(read(MANAGER), "func setChinaUnlockRegionMode",
                      "/// Stages the full China Unlock")
        self.assertIn("chinaUnlockRegionMode = mode", setter)
        self.assertIn("ChinaUnlockRegionMode.stored = mode", setter)

    def test_us_model_preset_comes_from_the_verified_mapping(self):
        helper = body(read(MANAGER), "var chinaUnlockUSModelPreset",
                      "/// True while the full China Unlock is staged")
        self.assertIn("USRegulatoryModelMapping.usRegulatoryModel",
                      helper)
        self.assertIn("ModelPreset.all.first { $0.id == mapped }",
                      helper)
        # The manager loads the stored mode at startup.
        self.assertIn("chinaUnlockRegionMode = ChinaUnlockRegionMode.stored",
                      read(MANAGER))

    def test_stage_functions_branch_on_the_mode(self):
        manager = read(MANAGER)
        for start, end in (
                ("func stageChinaUnlock()",
                 "/// Stages a restore of the full China Unlock"),
                ("func stageChinaESIMRegion()",
                 "/// Stages a restore of the eSIM+region preset")):
            with self.subTest(start=start):
                staged = body(manager, start, end)
                # Full US passes the chosen region's sales region
                # so the preview writes its suffix (LL/A for the
                # default US); region-only passes keep.
                self.assertIn("regionID = " + REGION_ID_TERNARIES[start], staged)
                self.assertIn('modelID = "keep"', staged)
                # The model selection is set only in Full US mode,
                # only for the US region, only with the separate
                # model-number switch on, and only from the
                # verified preset.
                self.assertIn(MODEL_GATES[start], staged)
                self.assertIn("modelID = usModel.id", staged)
                self.assertLess(staged.index('modelID = "keep"'),
                                staged.index("modelID = usModel.id"))
                # The stage functions never write the model key
                # directly: the model goes through the preview's
                # applyModel route only.
                self.assertNotIn("GestaltKeys.modelNumber", staged)
        # The preview still applies the model through applyModel.
        preview = body(manager, "var preview: GestaltDocument?",
                       "private func log(")
        self.assertIn(
            "doc.applyModel(ModelPreset.all.first { $0.id == modelID })",
            preview)

    def test_restores_cover_all_three_full_us_keys(self):
        manager = read(MANAGER)
        # The restore trap fix (2026-12-26): suffix and model
        # recovery is decided by snapshot diff, not by the mode
        # selected at restore time — a user who staged under Full
        # US, switched back to region-code-only and then restored
        # used to keep the LL/A suffixes and the US model number.
        helper = body(manager,
                      "private func restoreSuffixAndModelBySnapshotDiff",
                      "/// Stages the full China Unlock")
        for key in ("GestaltKeys.regionInfo",
                    "GestaltKeys.legacyRegionInfo",
                    "GestaltKeys.modelNumber"):
            self.assertIn(key, helper)
        self.assertIn("snapshot.originalValue(for: key)", helper)
        self.assertIn("if differs { document.set(original, for: key) }",
                      helper)
        for start, end in (
                ("func restoreChinaUnlock()",
                 "/// Stages only the seven Apple Intelligence presets"),
                ("func restoreChinaESIMRegion()",
                 "func stageCacheOption")):
            with self.subTest(start=start):
                restored = body(manager, start, end)
                self.assertIn(
                    "restoreSuffixAndModelBySnapshotDiff("
                    "into: &document, snapshot: snapshot)", restored)
                # The staged US model selection is withdrawn too,
                # unconditionally (not inside a mode branch).
                self.assertIn('modelID = "keep"', restored)
                self.assertNotIn(
                    "if chinaUnlockRegionMode == .fullUS", restored)

    def test_both_cards_show_the_mode_selector(self):
        view = read(CONTENT_VIEW)
        # One shared selector row, used by exactly the two cards.
        self.assertEqual(view.count("ChinaUnlockRegionModeRow()"), 2)
        unlock_card = body(view, "struct ChinaUnlockCard",
                           "struct ChinaAIOnlyCard")
        esim_card = body(view, "struct ChinaESIMRegionCard",
                         "struct AppleIntelligenceCheckupCard")
        self.assertIn("ChinaUnlockRegionModeRow()", unlock_card)
        self.assertIn("ChinaUnlockRegionModeRow()", esim_card)

    def test_selector_binds_through_the_setter_and_warns(self):
        row = body(read(CONTENT_VIEW),
                   "private struct ChinaUnlockRegionModeRow",
                   "struct ChinaUnlockCard")
        self.assertIn('Picker(L("' + MODE_LABEL_KEY + '")', row)
        self.assertIn("get: { model.chinaUnlockRegionMode }", row)
        self.assertIn("set: { model.setChinaUnlockRegionMode($0) }",
                      row)
        self.assertIn(".pickerStyle(.menu)", row)
        # 60000009: the tier-one detail caption was removed as
        # explanatory small print (the standing UI rule); the key
        # stays in the catalog (checked below) but is no longer
        # rendered under the picker. The Full US risk warning —
        # a user-mandated disclosure — stays.
        self.assertNotIn('L("' + TIER_ONE_DETAIL_KEY + '")', row)
        # The risk warning renders only while Full US is selected,
        # in the app's red warning treatment.
        self.assertIn("if model.chinaUnlockRegionMode == .fullUS", row)
        self.assertIn('Image(systemName: "exclamationmark.triangle.fill")',
                      row)
        self.assertIn('L("' + RISK_KEY + '")', row)
        # The model number has its own switch under Full US,
        # bound through the manager's setter, default off, with
        # its own identity-risk warning while it is on.
        self.assertIn("get: { model.chinaUnlockIncludesUSModel }", row)
        self.assertIn("set: { model.setChinaUnlockIncludesUSModel($0) }",
                      row)
        self.assertIn('L("' + MODEL_TOGGLE_KEY + '")', row)
        self.assertIn('.accessibilityIdentifier("china-unlock-us-model")',
                      row)
        self.assertIn("if model.chinaUnlockIncludesUSModel", row)
        self.assertIn('L("' + MODEL_RISK_KEY + '")', row)
        # The no-model note is gated on a loaded document with no
        # verified US model preset.
        self.assertIn(
            "model.hasDocument && model.chinaUnlockUSModelPreset == nil",
            row)
        self.assertIn('L("' + NO_MODEL_NOTE_KEY + '")', row)

    def test_new_copy_is_fully_localized(self):
        generator = read(GENERATOR)
        catalog = json.loads(read(CATALOG))["strings"]
        for key in ALL_KEYS:
            with self.subTest(key=key[:40]):
                self.assertIn(key, generator)
                self.assertIn(key, catalog)
                locales = catalog[key]["localizations"]
                self.assertEqual(set(locales), ALL_LOCALES)
                for locale, entry in locales.items():
                    with self.subTest(locale=locale):
                        self.assertTrue(
                            entry["stringUnit"]["value"].strip())
        for path in sorted((ROOT / "localization").glob("*.json")):
            data = json.loads(read(path))
            for key in ALL_KEYS:
                with self.subTest(file=path.name, key=key[:40]):
                    self.assertIn(key, data)
                    self.assertTrue(data[key].strip())


if __name__ == "__main__":
    unittest.main()
