import ast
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

    def test_all_catalog_page_titles_cover_every_product_language(self):
        text = (ROOT / "GestaltX/FeatureCatalog.swift").read_text(encoding="utf-8")
        pages = re.findall(r'page\(id: "(page\.\w+)", category: \.\w+,\s+title: "([^"]+)"', text)
        ids = re.findall(r'page\(id:\s*"(page\.\w+)"', text)
        self.assertTrue(ids)
        self.assertCountEqual([key for key, _ in pages], ids)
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
        # AUDIT-6411-UPSTREAM small item two: no user-visible string
        # names an upstream project. The MG-cache diagnostics entry
        # previously read "（GestaltX GX 访问层）" in its Chinese
        # localizations; it is now the neutral "（GX 访问层）" in
        # every locale the entry ships.
        for key, entry in catalog["strings"].items():
            for language, localization in entry["localizations"].items():
                with self.subTest(key=key, language=language):
                    self.assertNotIn("GestaltX", localization["stringUnit"]["value"])
        diag = catalog["strings"][
            "Diagnostics for the MobileGestalt cache route. Probing only — "
            "this page writes nothing, and a granted probe does not mean "
            "any feature has taken effect."]
        self.assertIn("（GX 访问层）", diag["localizations"]["zh-Hans"]["stringUnit"]["value"])
        for language in ("zh-Hant", "zh-Hant-HK", "zh-Hant-TW"):
            self.assertIn("（GX 存取層）", diag["localizations"][language]["stringUnit"]["value"])
        self.assertNotIn("can be restored in one tap", intro)
        self.assertIn("Network settings and other customizations have separate restore options.", intro)
        self.assertIn("Save Backup Note", catalog["strings"])

    def test_no_upstream_project_names_in_any_localized_value(self):
        # Brand rule: no user-visible string names an upstream
        # project. The Aurora-only GestaltX assertion above missed
        # the Localizable catalog, whose zh-Hans values named the
        # hotd0g upstream project in eight entries (ROUND2 B1), so
        # this guard covers every shipped catalog and every locale.
        # The name list stays aligned with the existing assertion:
        # "GestaltX" plus "hotd0g", the subject of the B1 fix.
        for path in sorted((ROOT / "GestaltX").glob("*.xcstrings")):
            catalog = json.loads(path.read_text(encoding="utf-8"))
            for key, entry in catalog["strings"].items():
                for language, localization in entry.get("localizations", {}).items():
                    value = localization.get("stringUnit", {}).get("value", "")
                    for name in ("GestaltX", "hotd0g"):
                        with self.subTest(table=path.stem, key=key, language=language, name=name):
                            self.assertNotIn(name, value)

    def test_no_upstream_names_in_bilingual_literals_intents_or_front_docs(self):
        # ROUND-R2 B4/B5: the xcstrings guard above does not reach the
        # other channels that leaked upstream project names —
        # LilaCopy.localized bilingual literals and AppIntent
        # descriptions in Swift sources (B4), and the repository
        # front-page documents (B5). Attribution is carried by
        # THIRD_PARTY_NOTICES.md and GestaltX/Licenses/, not by prose.
        literal = re.compile(r'"((?:[^"\\]|\\.)*)"')
        for relative in ("GestaltX/LineI2Settings.swift",
                         "GestaltX/Shortcuts/FacetBadgeShortcuts.swift"):
            text = (ROOT / relative).read_text(encoding="utf-8")
            for value in literal.findall(text):
                with self.subTest(file=relative, literal=value[:40]):
                    self.assertNotIn("NeoSpring", value)
        names = ("GestaltX", "huamidev", "steam8871", "Erosion", "NeoSpring",
                 "worse_query", "Ketamine", "LCSign", "Nugget", "Gester",
                 "MGKeys", "ZIPFoundation", "Octicons", "GestaltEdit")
        for relative in ("README.md", "README_ZH-CN.md", "README_JA.md",
                         "COMMUNITY.md"):
            text = (ROOT / relative).read_text(encoding="utf-8")
            # Strip code spans, link destinations and image sources:
            # repository paths (e.g. the GestaltX/ asset directory) are
            # internal identifiers, not prose mentions.
            prose = re.sub(r"`[^`]*`", "", text)
            prose = re.sub(r"\]\([^)]*\)", "]", prose)
            prose = re.sub(r'src="[^"]*"', "", prose)
            for name in names:
                with self.subTest(file=relative, name=name):
                    self.assertNotIn(name, prose)

    def test_all_locales_have_complete_valid_translations(self):
        catalog = json.loads((ROOT / "GestaltX/Localizable.xcstrings").read_text(encoding="utf-8"))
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
        catalog = json.loads((ROOT / "GestaltX/Localizable.xcstrings").read_text(encoding="utf-8"))["strings"]
        pattern = re.compile(
            r'\b(?:(?:L|text|GestaltFailure|CustomizationFailure)\(|SharedPlistError\(key:\s*)'
            r'"([^"\\]*(?:\\.[^"\\]*)*)"'
        )
        for directory in ("GestaltX", "ShareExtension", "Shared"):
            for path in (ROOT / directory).rglob("*.swift"):
                for key in pattern.findall(path.read_text(encoding="utf-8")):
                    if "\\(" not in key:
                        with self.subTest(file=str(path.relative_to(ROOT)), key=key):
                            self.assertTrue(key in catalog, f"Missing localization key: {key!r}")

    def test_capability_translations_use_locale_script(self):
        for locale, script in LOCALE_SCRIPTS.items():
            translations = json.loads((ROOT / "localization" / f"{locale}.json").read_text(encoding="utf-8"))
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
        source = (ROOT / "GestaltX/W12PairingGuide.swift").read_text(encoding="utf-8")
        keys = re.findall(
            r'(?:titleKey|bodyKey|introKey|footerKey):\s*"([^"\\]*(?:\\.[^"\\]*)*)"',
            source)
        self.assertTrue(keys, "No W12 guide keys found")
        self.assertEqual(len(keys), len(set(keys)), "Duplicate W12 guide key")
        catalog = json.loads((ROOT / "GestaltX/Localizable.xcstrings").read_text(encoding="utf-8"))["strings"]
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
        catalog = json.loads((ROOT / "GestaltX/Localizable.xcstrings").read_text(encoding="utf-8"))["strings"]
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
        catalog = json.loads((ROOT / "GestaltX/Localizable.xcstrings").read_text(encoding="utf-8"))["strings"]
        for path in sorted((ROOT / "localization").glob("*.json")):
            translations = json.loads(path.read_text(encoding="utf-8"))
            self.assertEqual(set(translations), set(catalog), path.stem)
            for key, value in translations.items():
                with self.subTest(locale=path.stem, key=key):
                    unit = catalog[key]["localizations"][path.stem]["stringUnit"]
                    self.assertEqual(unit["state"], "translated")
                    self.assertEqual(unit["value"], value)

    # --- 5.7.0 localization regression guards ---
    # Root cause of the Traditional-Chinese English UI: string
    # resolution pinned one .lproj bundle for every table, so Aurora /
    # NetworkHub keys (generic zh-Hant only) missed inside the
    # selected zh-Hant-TW bundle and rendered their English source.
    # These tests pin the fix: per-table candidate resolution, complete
    # module catalogs, no bare hardcoded UI copy, no launch-language
    # static caches, and manual-switch persistence/mirroring.

    MODULE_TABLES = ("Aurora", "NetworkHub", "W7Report", "W8Monitoring",
                     "W9Studio", "W11Appearance")

    def _catalog(self, table):
        return json.loads((ROOT / f"GestaltX/{table}.xcstrings").read_bytes())["strings"]

    def test_all_catalogs_have_reviewed_simplified_text_not_raw_keys(self):
        tables = {p.stem for p in (ROOT / "GestaltX").glob("*.xcstrings")}
        self.assertLessEqual(set(self.MODULE_TABLES) | {"InfoPlist", "Localizable"}, tables)
        # Common unambiguous traditional forms, not shared glyphs or names.
        traditional = set("還圖標裝體載開閉設啟檔夾軟刪識別傳統較選擇轉網絡錄離區調試認證書錯誤參數顯階語詞舊訊聯繫檢視儲變縮掃場時臨據間應鏈響頻類隱動濾鏡邊淺顏簡議點關順風彈許無強權")
        for table in sorted(tables):
            for key, entry in self._catalog(table).items():
                if entry.get("shouldTranslate") is False:
                    continue
                with self.subTest(table=table, key=key):
                    unit = entry["localizations"]["zh-Hans"]["stringUnit"]
                    self.assertEqual(unit["state"], "translated")
                    text = unit["value"]
                    self.assertTrue(text and text == text.strip())
                    self.assertFalse(set(text) & traditional, f"Traditional glyphs: {text!r}")
                    self.assertNotRegex(text, r"^[a-z]\w*(?:\.[a-zA-Z_]\w*)+$")

    def test_generator_matches_committed_simplified_and_english_values(self):
        # zh-Hans and en are sourced from the generator, not localization/*.json.
        script = (ROOT / "scripts/generate_localization.py").read_text(encoding="utf-8")
        chunks = [ast.literal_eval(node.value) for node in ast.parse(script).body
                  if isinstance(node, ast.Assign) and any(
                      isinstance(target, ast.Name) and target.id == "TRANSLATIONS"
                      for target in node.targets)]
        self.assertEqual(len(chunks), 1)
        catalog = self._catalog("Localizable")
        seen = set()
        for row in chunks[0].splitlines():
            if not row.strip():
                continue
            key, simplified, *source = row.split("\t")
            with self.subTest(key=key):
                self.assertNotIn(key, seen)
                seen.add(key)
                self.assertLessEqual(len(source), 1)
                locales = catalog[key]["localizations"]
                self.assertEqual(locales["zh-Hans"]["stringUnit"]["value"], simplified)
                self.assertEqual(locales["en"]["stringUnit"]["value"], source[0] if source else key)
        self.assertSetEqual(seen, set(catalog))

    def test_tracker_state_and_dynamic_error_keys_have_translations(self):
        catalog = self._catalog("Aurora")
        keys = {"tracker." + name for name in (
            "attempt", "checked", "next", "failed", "previous", "ignore", "ignored", "resume",
            "error.incomplete", "error.network", "error.interrupted", "error.invalid",
            "error.other", "error.schedule", "error.storage")}
        for path in (ROOT / "GestaltX/OTA").glob("Sideload*.swift"):
            source = path.read_text(encoding="utf-8")
            keys.update(re.findall(r'"(tracker\.\w+(?:\.\w+)*)"', source))
            # The error prefix is joined to a raw enum value at runtime.
            for enum in re.findall(r'enum SideloadIssue\b[^{]+\{(.*?)\n\}', source, re.S):
                for cases in re.findall(r"^\s*case ([\w, ]+)$", enum, re.M):
                    keys.update("tracker.error." + name.strip() for name in cases.split(",") if name.strip())
        for key in keys:
            with self.subTest(key=key):
                for language in ("en", "zh-Hans", "zh-Hant", "zh-Hant-TW", "zh-Hant-HK"):
                    value = catalog[key]["localizations"][language]["stringUnit"]["value"]
                    self.assertNotEqual(value, key)
                    self.assertTrue(value.strip())
        for entry in catalog["tracker.frequency"]["localizations"].values():
            self.assertNotRegex(entry["stringUnit"]["value"], r"latest 20 releases|最近 20 [条筆]")

    def test_module_catalogs_cover_chinese_variants_and_english(self):
        # Simplified-only characters that must never appear in a
        # Traditional value (台/搜/索/典 are shared and excluded).
        simplified_only = set("与没现开关这们个为时会国来过还进远运边选达适迁么点经结给红约级纪纯纸纹纽线练组细织终绍绑绕络绝统绣继绩绪续绿缩缴罗罚罢职联聪声肃肠肤肿胀胁胆胜胧胶脑脓脚脸腊肾脏临旧舍舒舔铺馆无")
        for table in self.MODULE_TABLES:
            for key, entry in self._catalog(table).items():
                localizations = entry.get("localizations", {})
                for language in ("en", "zh-Hans", "zh-Hant", "zh-Hant-TW", "zh-Hant-HK"):
                    with self.subTest(table=table, key=key, language=language):
                        self.assertIn(language, localizations)
                        value = localizations[language]["stringUnit"]["value"]
                        self.assertTrue(value.strip())
                        if language.startswith("zh-Hant"):
                            self.assertFalse(set(value) & simplified_only,
                                             f"Simplified characters in Traditional value: {value!r}")
                        if language.startswith("zh") and len(key.split()) >= 4:
                            self.assertNotEqual(value, key, "English source in Chinese table")

    def test_aurora_and_hub_keys_used_in_code_exist_with_chinese(self):
        aurora = self._catalog("Aurora")
        hub = self._catalog("NetworkHub")
        al_keys, hub_keys = set(), set()
        for path in (ROOT / "GestaltX").rglob("*.swift"):
            source = path.read_text(encoding="utf-8")
            al_keys.update(re.findall(r'\bAL\("([^"\\]*(?:\\.[^"\\]*)*)"\)', source))
            for match in re.finditer(
                    r'hubText\("(?:[^"\\]|\\.)*",\s*"((?:[^"\\]|\\.)*)"'
                    r'(?:\s*,\s*localizationKey:\s*"((?:[^"\\]|\\.)*)")?', source):
                hub_keys.add(match.group(2) or match.group(1))
        self.assertTrue(al_keys and hub_keys)
        for key in al_keys:
            if "\\(" in key:
                continue
            with self.subTest(table="Aurora", key=key):
                self.assertIn(key, aurora)
                for language in ("zh-Hans", "zh-Hant", "zh-Hant-TW"):
                    self.assertIn(language, aurora[key]["localizations"])
        for key in hub_keys:
            if "\\(" in key:
                continue
            with self.subTest(table="NetworkHub", key=key):
                self.assertIn(key, hub)
                self.assertIn("zh-Hant", hub[key]["localizations"])

    def test_no_bare_hardcoded_chinese_ui_copy(self):
        # User-facing SwiftUI literals must go through L()/AL()/
        # LilaCopy/hubText/signCopy. Bare Chinese in a UI constructor
        # renders Simplified for every language (the OTA message /
        # resource centers and session log shipped that way).
        ui = re.compile(
            r'\b(?:Text|Button|Label|Section|Toggle|Picker|LabeledContent|'
            r'navigationTitle|alert|confirmationDialog|accessibilityLabel)'
            r'\(\s*"([^"\\]*(?:\\.[^"\\]*)*)"')
        allowed = {("GestaltX/OTA/OTAUpdateView.swift", "中文")}  # language-name picker tag
        for directory in ("GestaltX", "ShareExtension"):
            for path in (ROOT / directory).rglob("*.swift"):
                relative = path.relative_to(ROOT).as_posix()
                for literal in ui.findall(path.read_text(encoding="utf-8")):
                    if re.search(r"[\u4e00-\u9fff]", literal):
                        with self.subTest(file=relative, literal=literal):
                            self.assertIn((relative, literal), allowed,
                                          "Bare hardcoded Chinese UI copy")

    def test_no_launch_language_static_localized_strings(self):
        # A static let evaluated once keeps the launch language after a
        # manual switch; localized copy must be a computed var or a
        # language-keyed cache.
        pattern = re.compile(r"static let \w+[^=\n]*=\s*(?:L|AL)\(|static let \w+[^=\n]*=\s*LilaCopy\.localized")
        for path in (ROOT / "GestaltX").rglob("*.swift"):
            for match in pattern.finditer(path.read_text(encoding="utf-8")):
                self.fail(f"{path.relative_to(ROOT)}: {match.group(0)!r} caches launch language")
        # The tool directory must cache only feature IDs, never the
        # localized LilaFeature values themselves (P2-02): a static
        # [LilaFeature] froze the launch language until restart.
        directory = (ROOT / "GestaltX/AuroraToolDirectory.swift").read_text(encoding="utf-8")
        self.assertNotRegex(directory, r"static let defaults\s*:\s*\[LilaFeature\]")
        self.assertNotRegex(directory, r"static let ids\s*=\s*Set\(defaults")
        self.assertIn("static var defaults: [LilaFeature]", directory)

    def test_no_untranslated_english_prose_in_literal_interface_labels(self):
        ui = re.compile(
            r'\b(?:Text|Button|Label|Section|Toggle|Picker|LabeledContent|ProgressView|'
            r'ContentUnavailableView|navigationTitle|alert|confirmationDialog|accessibilityLabel)'
            r'\(\s*(?:verbatim:\s*)?"([^"\\]*(?:\\.[^"\\]*)*)"')
        prose = re.compile(r"\b[A-Za-z]{2,}\s+[A-Za-z]{2,}\s+[A-Za-z]{2,}\b")
        main = self._catalog("Localizable")
        for directory in ("GestaltX", "ShareExtension"):
            for path in (ROOT / directory).rglob("*.swift"):
                for literal in ui.findall(path.read_text(encoding="utf-8")):
                    if prose.search(literal):
                        with self.subTest(file=path.relative_to(ROOT), literal=literal):
                            self.assertIn(literal, main, "English UI prose outside the localization catalog")

    def test_retired_entry_names_are_gone_and_home_copy_is_final(self):
        # 5.7.0 home reorder: the retired entry names must not
        # survive in source, localization sources, the generator
        # source, or any shipped catalog (Simplified or Traditional).
        retired = (
            "仅 AI", "僅 AI", "eSIM 与地区", "eSIM 與地區",
            "启动图修改", "啟動圖修改", "自签与续签", "自簽與續簽",
            "VPN 节点管理", "VPN 節點管理", "节点管理", "節點管理",
            "网络检测", "網路檢測", "设备 UDID 获取", "設備 UDID 獲取",
        )
        scanned = []
        for directory in ("GestaltX", "Shared", "ShareExtension", "localization"):
            scanned.extend(
                path for path in (ROOT / directory).rglob("*")
                if path.suffix in (".swift", ".json", ".xcstrings"))
        scanned.append(ROOT / "scripts/generate_localization.py")
        for path in scanned:
            text = path.read_text(encoding="utf-8")
            for term in retired:
                with self.subTest(file=str(path.relative_to(ROOT)), term=term):
                    self.assertNotIn(term, text)
        # Final home subtitles and brand slogan, Simplified and
        # Traditional in step.
        main = self._catalog("Localizable")
        def value(catalog, key, language):
            return catalog[key]["localizations"][language]["stringUnit"]["value"]
        self.assertEqual(value(main, "dvt.catalog.subtitle", "zh-Hans"),
                         "自由选择位置，模拟移动路线")
        self.assertEqual(value(main, "dvt.catalog.subtitle", "zh-Hant-TW"),
                         "自由選擇位置，模擬移動路線")
        self.assertEqual(value(main, "dvt.catalog.subtitle", "en"),
                         "Choose any location and simulate a route")
        self.assertEqual(value(main, "Explore more practical features", "zh-Hans"),
                         "探索更多实用功能")
        self.assertEqual(value(main, "Explore more practical features", "zh-Hant-TW"),
                         "探索更多實用功能")
        self.assertEqual(value(main, "App Launch Images", "zh-Hant-TW"), "應用啟動圖")
        aurora = self._catalog("Aurora")
        slogan = "Your iPhone, styled your way."
        self.assertEqual(value(aurora, slogan, "zh-Hans"),
                         "让你的 iPhone 拥有更多可能。")
        self.assertEqual(value(aurora, slogan, "zh-Hant"),
                         "讓你的 iPhone，擁有更多可能。")

    def test_language_resolution_walks_candidates_and_persists(self):
        shared = (ROOT / "Shared/SharedAppGroups.swift").read_text(encoding="utf-8")
        self.assertIn('case "zh-Hant": return ["zh-Hant-TW", "zh-Hant-HK", "zh-Hant", "en"]', shared)
        self.assertIn("mirrorSelection", shared)
        self.assertIn('"LilaShift.language.v1"', shared)
        self.assertIn('"LilaShift.language.v2"', shared)
        self.assertIn('"LilaShift.language.v3"', shared)
        self.assertIn("persistentDomain(forName: domain)", shared)
        root = (ROOT / "GestaltX/AuroraRootView.swift").read_text(encoding="utf-8")
        self.assertIn("SharedLocalization.migrateLanguage", root)
        self.assertIn("LilaLanguageMigrationPrompt(", root)
        self.assertIn(".id(appLanguage)", root)
        self.assertIn("LilaLanguage.locale(for: appLanguage)", root)
        self.assertIn("SharedLocalization.mirrorSelection", root)
        localization = (ROOT / "GestaltX/Localization.swift").read_text(encoding="utf-8")
        self.assertIn('code == "zh-Hant" ? "zh-Hant-TW" : code', localization)
        # Follow System reads the global AppleLanguages domain,
        # not Locale.preferredLanguages: the latter reports a
        # stale per-app Traditional override and kept the UI
        # Traditional on a Simplified system (57000009).
        self.assertIn("kCFPreferencesAnyApplication", shared)
        self.assertIn("effectiveCode(stored: code, preferences: systemPreferences)", shared)
        self.assertIn("SharedLocalization.systemPreferences", localization)
        # Registry/catalog caches must key on the selected language.
        for name in ("GestaltX/AuroraFeatureRegistry.swift", "GestaltX/FeatureCatalog.swift"):
            source = (ROOT / name).read_text(encoding="utf-8")
            with self.subTest(file=name):
                self.assertIn("refreshCacheIfNeeded", source)
                self.assertIn("LilaLanguage.selected", source)



if __name__ == "__main__":
    unittest.main()
