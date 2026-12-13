import json
from pathlib import Path
import re
import unicodedata
import unittest


ROOT = Path(__file__).resolve().parents[1]
CAPABILITY_KEYS = (
    "High-Luminance Always-On Display",
    "Allow Always-On Display to reach a higher brightness level.",
    "Always-On Display Flipbook",
    "Enable AOD flipbook widgets on the Lock Screen.",
    "AOD Flipbook Count",
    "Set how many AOD flipbook entries are allowed.",
    "Disable Wallpaper Parallax",
    "Stop the wallpaper from moving with device motion.",
    "HDR Photo Display",
    "Enable true HDR rendering for photos.",
    "Pulse Width Modulation",
    "Advertise PWM display support.",
    "DisplayPort Output",
    "Advertise DisplayPort output support.",
    "Collision SOS",
    "Show collision detection in Emergency SOS settings.",
    "Audio Mix",
    "Enable the audio mix capability for supported media.",
    "Spatial FaceTime Audio",
    "Enable spatial audio playback for FaceTime.",
    "Internal Settings Bundle",
    "Expose Apple's internal settings bundle.",
    "On-Device Siri",
    "Run Siri processing on the device.",
    "Audio Intelligence",
    "Advertise the iOS 27 audio intelligence capability.",
    "Personal Translator",
    "Advertise the personal translator capability.",
    "Photos Clean Up",
    "Advertise the photos inpainting (Clean Up) capability.",
    "Handwriting Synthesis",
    "Advertise the handwriting synthesis model capability.",
    "Always-Listening Hey Siri",
    "Spatial Audio Recording",
    "Enable spatial audio recording in Voice Memos.",
    "Responsive Shutter",
    "Lower the camera shutter-to-imaging latency for instant capture.",
    "Hypertension Notifications",
    "Enable hypertension trend evaluation and notifications in the Health app.",
    "Advertise always-listening Hey Siri support.",
)
LOCALE_SCRIPTS = {
    "zh-Hant-TW": "CJK",
    "zh-Hant-HK": "CJK",
    "vi": "LATIN",
    "ru": "CYRILLIC",
    "fa": "ARABIC",
    "ko": "HANGUL",
}
ALL_LOCALE_SCRIPTS = {
    "en": {"LATIN"},
    "zh-Hans": {"LATIN", "CJK"},
    "zh-Hant-TW": {"LATIN", "CJK"},
    "zh-Hant-HK": {"LATIN", "CJK"},
    "vi": {"LATIN"},
    "ru": {"LATIN", "CYRILLIC"},
    "fa": {"LATIN", "ARABIC"},
    "ko": {"LATIN", "HANGUL"},
    "es": {"LATIN"},
    "ja": {"LATIN", "CJK", "HIRAGANA", "KATAKANA", "KATAKANA-HIRAGANA", "IDEOGRAPHIC"},
}


class LocalizationTests(unittest.TestCase):

    def test_all_45_catalog_page_titles_cover_every_product_language(self):
        text = (ROOT / "GestaltX/FeatureCatalog.swift").read_text(encoding="utf-8")
        pages = re.findall(r'page\(id: "(page\.\w+)", category: \.\w+,\s+title: "([^"]+)"', text)
        self.assertEqual(len(pages), 45)
        self.assertEqual(len({page for page, _ in pages}), len(pages))
        main, extra = [json.loads((ROOT / f"GestaltX/{table}.xcstrings").read_bytes())["strings"]
                       for table in ("Localizable", "Aurora")]
        supported = {"en", "zh-Hans", "zh-Hant-HK", "zh-Hant-TW", "es", "fa", "ja", "ko", "ru", "vi"}
        for page, title in pages:
            entry = main.get(title) or extra.get(title)
            with self.subTest(page=page):
                self.assertIsNotNone(entry)
            for language in supported:
                with self.subTest(page=page, language=language):
                    unit = entry["localizations"][language]["stringUnit"]
                    self.assertEqual(unit["state"], "translated")
                    self.assertTrue(unit["value"].strip())
                    self.assertNotIn("dvt.catalog.", unit["value"])

    def test_aurora_chinese_catalog_and_restore_scope(self):
        catalog = json.loads((ROOT / "GestaltX/Aurora.xcstrings").read_text(encoding="utf-8"))
        self.assertEqual(catalog["sourceLanguage"], "en")
        for key, entry in catalog["strings"].items():
            for language in ("zh-Hans", "zh-Hant"):
                with self.subTest(key=key, language=language):
                    unit = entry["localizations"][language]["stringUnit"]
                    self.assertTrue(unit["value"].strip())
        intro = (ROOT / "GestaltX/BrandSplashView.swift").read_text(encoding="utf-8")
        self.assertNotIn("can be restored in one tap", intro)
        self.assertIn("Network settings and other customizations have separate restore options.", intro)
        self.assertIn("Save Backup Note", catalog["strings"])

    def test_all_locales_have_complete_valid_translations(self):
        catalog = json.loads((ROOT / "GestaltX/Localizable.xcstrings").read_text())
        self.assertEqual(catalog["sourceLanguage"], "en")
        placeholders = re.compile(r"%(?:\d+\$)?(?:ll|l)?[diufsg@]")
        for key, entry in catalog["strings"].items():
            localizations = entry["localizations"]
            self.assertEqual(set(localizations), set(ALL_LOCALE_SCRIPTS), key)
            for locale, localization in localizations.items():
                with self.subTest(locale=locale, key=key):
                    unit = localization["stringUnit"]
                    self.assertEqual(unit["state"], "translated")
                    value = unit["value"]
                    self.assertTrue(value.strip())
                    self.assertEqual(value, value.strip())
                    # Placeholders are checked against the English value, not
                    # the key: dotted keys (e.g. reloc.backup.import.success)
                    # are identifiers, not English text, so they carry no
                    # placeholders themselves. For sentence keys the English
                    # value is the key, so this is unchanged for them.
                    en_value = localizations["en"]["stringUnit"]["value"]
                    self.assertCountEqual(placeholders.findall(en_value), placeholders.findall(value))
                    scripts = {
                        unicodedata.name(character).split()[0]
                        for character in value if character.isalpha()
                    }
                    self.assertLessEqual(scripts, ALL_LOCALE_SCRIPTS[locale])
                    if locale != "en" and len(key.split()) >= 3 and key != "GNU GPL v3":
                        self.assertNotEqual(value, key, "Untranslated prose")

    def test_directly_used_localization_keys_exist(self):
        catalog = json.loads((ROOT / "GestaltX/Localizable.xcstrings").read_text())["strings"]
        pattern = re.compile(
            r'\b(?:(?:L|text|GestaltFailure|CustomizationFailure)\(|SharedPlistError\(key:\s*)'
            r'"([^"\\]*(?:\\.[^"\\]*)*)"'
        )
        for directory in ("GestaltX", "ShareExtension", "Shared"):
            for path in (ROOT / directory).rglob("*.swift"):
                for key in pattern.findall(path.read_text()):
                    if "\\(" not in key:
                        with self.subTest(file=str(path.relative_to(ROOT)), key=key):
                            self.assertTrue(key in catalog, f"Missing localization key: {key!r}")

    def test_capability_translations_use_locale_script(self):
        for locale, script in LOCALE_SCRIPTS.items():
            translations = json.loads((ROOT / "localization" / f"{locale}.json").read_text())
            for key in CAPABILITY_KEYS:
                with self.subTest(locale=locale, key=key):
                    scripts = {
                        unicodedata.name(character).split()[0]
                        for character in translations[key]
                        if character.isalpha()
                    }
                    self.assertIn(script, scripts)
                    self.assertLessEqual(scripts, {"LATIN", script})

    def test_w12_guide_keys_exist(self):
        # W12 guides store their strings as titleKey/bodyKey/
        # introKey/footerKey data, not as L("...") literals, so
        # the L()-literal scan above cannot see them. Pin every
        # W12 key against the catalog.
        source = (ROOT / "GestaltX/W12PairingGuide.swift").read_text()
        keys = re.findall(
            r'(?:titleKey|bodyKey|introKey|footerKey):\s*"([^"\\]*(?:\\.[^"\\]*)*)"',
            source)
        self.assertTrue(keys, "No W12 guide keys found")
        self.assertEqual(len(keys), len(set(keys)), "Duplicate W12 guide key")
        catalog = json.loads((ROOT / "GestaltX/Localizable.xcstrings").read_text())["strings"]
        for key in keys:
            with self.subTest(key=key):
                self.assertTrue(key in catalog, f"Missing localization key: {key!r}")

    def test_stage7_copy_keys_exist_and_retired_camlo_keys_are_gone(self):
        # Stage 7 (§8.4, §8.8, §8.9): the recovering status key is
        # only reachable through the DVTStrings.Status constant, so
        # the L()-literal scan above cannot see it; pin it (and the
        # two coexistence keys and the backup/lock-screen copy)
        # explicitly. The retired Camlo titles must be gone from
        # the catalog entirely, not just unused.
        catalog = json.loads((ROOT / "GestaltX/Localizable.xcstrings").read_text())["strings"]
        for key in (
            "dvt.status.recovering",
            "dvt.coexistence.exclusive",
            "dvt.coexistence.dvt_running",
            "Backup Coverage",
            "Backups save the MobileGestalt document you are editing \u2014 the device cache "
            "on a device, or the file you opened. Restoring writes it back and verifies it "
            "by reading it again.",
            "Not covered by these backups: lock screen text (restore it in System Settings); "
            "launch images and dialer keypad skins (each has its own Restore); DVT pairing "
            "(kept in the Keychain \u2014 forget it on the DVT page and pair again); imported "
            "wallpaper packs (local copies only).",
            "Restore the original lock screen text here, from the value recorded before "
            "LilaShift changed it. The Backups page does not cover lock screen text.",
        ):
            with self.subTest(key=key):
                self.assertTrue(key in catalog, f"Missing localization key: {key!r}")
        for key in ("视频/Live 动态锁屏", "120Hz 试穿预览", "已装锁屏管理"):
            with self.subTest(key=key):
                self.assertTrue(key not in catalog, f"Retired Camlo title still present: {key!r}")

    def test_catalog_matches_translation_sources(self):
        catalog = json.loads((ROOT / "GestaltX/Localizable.xcstrings").read_text())["strings"]
        for path in sorted((ROOT / "localization").glob("*.json")):
            translations = json.loads(path.read_text())
            self.assertEqual(set(translations), set(catalog), path.stem)
            for key, value in translations.items():
                with self.subTest(locale=path.stem, key=key):
                    unit = catalog[key]["localizations"][path.stem]["stringUnit"]
                    self.assertEqual(unit["state"], "translated")
                    self.assertEqual(unit["value"], value)


if __name__ == "__main__":
    unittest.main()
