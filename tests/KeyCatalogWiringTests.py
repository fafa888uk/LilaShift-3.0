# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for line F2: the data-driven preference-key
batch catalog.

Pins:
- the catalog mechanism is data-driven (entries carry group,
  domain, key, kind, default, title/detail) and writes through
  PlistStore with the dedicated keyCatalog owner;
- the generic page renders groups from the catalog, shows a
  read-back value per row, and diagnostic groups start collapsed;
- the page is registered end to end in the advanced tools
  section;
- the Settings & Phone preset entry is the same page with a
  group filter, not a second write path;
- the channel verdicts for the daemon-disable and skip-setup
  items are recorded in the mechanism file instead of being
  forced through as data.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / "LilaShift" / "Facet" / "Core" / "KeyCatalog.swift"
VIEW = ROOT / "LilaShift" / "KeyCatalogView.swift"
SU = ROOT / "LilaShift" / "Facet" / "Core" / "KeyCatalogSU.swift"
SYS = ROOT / "LilaShift" / "Facet" / "Core" / "KeyCatalogSystem.swift"
CATALOG = ROOT / "LilaShift" / "FeatureCatalog.swift"
DEST = ROOT / "LilaShift" / "LilaShiftDestination.swift"
HOST = ROOT / "LilaShift" / "LilaShiftClassicPageHost.swift"
DIRECTORY = ROOT / "LilaShift" / "LilaShiftToolDirectory.swift"
PLIST = ROOT / "LilaShift" / "Facet" / "Core" / "PlistStore.swift"
SPRINGBOARD = ROOT / "LilaShift" / "Facet" / "Core" / "SpringBoard.swift"


def read(path):
    return path.read_text(encoding="utf-8")


def entries_of(text):
    return re.findall(r'KeyCatalogEntry\(key: "([^"]+)"', text)


def groups_of(text):
    counts = {}
    for group in re.findall(r'group: "([^"]+)"', text):
        counts[group] = counts.get(group, 0) + 1
    return counts


class KeyCatalogMechanismTests(unittest.TestCase):
    def test_entry_shape_is_data_driven(self):
        core = read(CORE)
        for token in ("struct KeyCatalogEntry", "let domain: PlistDomain",
                      "let group: String", "var kind: KeyCatalogKind",
                      "var onValue: Any?", "var slider: KeyCatalogSliderSpec?",
                      "defaultDescription", "struct KeyCatalogGroup",
                      "var diagnostic: Bool"):
            self.assertIn(token, core, token)

    def test_writes_go_through_pliststore_with_own_owner(self):
        core = read(CORE)
        self.assertIn("store.write(domain, changes: changes, owner: .keyCatalog", core)
        self.assertIn("store.restore(domain, keys: keys, owner: .keyCatalog", core)
        self.assertIn("store.verifiedDictionary(for: domain)", core)
        backup = read(ROOT / "LilaShift" / "Facet" / "Core" / "PreferenceBackup.swift")
        self.assertIn("keyCatalog", backup)

    def test_readback_is_recorded_per_entry(self):
        core = read(CORE)
        self.assertIn("@Published var readback: [String: String]", core)
        view = read(VIEW)
        self.assertIn("model.readback[entry.id]", view)

    def test_page_is_generic_and_diagnostic_groups_collapse(self):
        view = read(VIEW)
        self.assertIn("KeyCatalog.groups(among: shownEntries)", view)
        self.assertIn("group.diagnostic", view)
        self.assertIn("expandedDiagnostics", view)
        # No per-batch hand-written page: the view never names a
        # concrete batch file or batch group list of its own.
        self.assertNotIn("KeyCatalogSU", view)
        self.assertNotIn("softwareUpdateEntries", view)

    def test_registration_end_to_end(self):
        self.assertIn("case keyCatalog", read(DEST))
        self.assertIn("case .keyCatalog:", read(HOST))
        self.assertIn("KeyCatalogView()", read(HOST))
        catalog = read(CATALOG)
        self.assertIn('page(id: "page.keyCatalog", category: .advancedTools', catalog)
        self.assertIn('"page.keyCatalog"', read(DIRECTORY))

    def test_new_domains_exist(self):
        plist = read(PLIST)
        for case in ("preferences", "mobilePhone", "mobileSlideshow",
                     "backboardd", "demoSettings", "softwareUpdateSettings",
                     "softwareUpdateServicesUIiOS", "telephonyUtilities",
                     "coreTelephony", "wifiUI", "callHistory", "coreMotion",
                     "appStore", "chronod", "telephonyPreferences",
                     "cameraCapture"):
            self.assertIn(f"case {case} =", plist, case)

    def test_channel_verdicts_recorded_not_forced(self):
        core = read(CORE)
        self.assertIn("disabled.plist", core)
        self.assertIn("SkipSetup", core)
        self.assertIn("no label list is invented here", core)


class KeyCatalogBatchTests(unittest.TestCase):
    def test_su_batch_counts(self):
        if not SU.exists():
            self.skipTest("SU batch not landed yet")
        counts = groups_of(read(SU))
        self.assertEqual(counts, {
            "Auto Update": 26, "Advanced & Testing": 21,
            "Splat & Rollback": 12, "Version & MDM": 12,
            "Space & Reserve": 11, "Battery & Power": 9,
            "Install & Delay": 7, "Coming Soon Tip": 6,
            "Update UI State": 3, "SSO & Personalization": 4,
        })
        self.assertEqual(sum(counts.values()), 111)

    def test_system_batch_counts(self):
        if not SYS.exists():
            self.skipTest("system batch not landed yet")
        counts = groups_of(read(SYS))
        self.assertEqual(counts, {
            "Photos": 21, "Phone": 19, "Settings": 16, "Developer": 10,
            "Demo Mode": 7, "Experimental": 6, "Gestures": 4,
            "Dynamic Island": 4, "Hardware Buttons": 4,
            "Lock Screen": 3, "Diagnostics": 3, "Spotlight": 3,
            "Notifications": 2, "Alerts": 1,
            "Writing Direction": 2, "Wi-Fi": 2, "Call History": 2,
        })
        self.assertEqual(sum(counts.values()), 109)

    def test_no_overlap_with_springboard_catalog(self):
        existing = set(re.findall(r'SBTweak\(key: "([^"]+)"', read(SPRINGBOARD)))
        for path in (SU, SYS):
            if not path.exists():
                continue
            overlap = existing & set(entries_of(read(path)))
            self.assertEqual(overlap, set(), f"{path.name}: {overlap}")

    def test_no_experimental_27_3_segment_keys(self):
        # The 27.3 experimental segment (DesignLibrary glass,
        # Control Center icon layout, glass / CC diagnostics) is
        # registered-only and must not land as catalog data.
        forbidden = {"SolariumUseDisplayAngle", "CalistogaLargeRefraction",
                     "ControlIconViewFontPointSize", "SolariumLiveTuning",
                     "EnableDebugLabels", "showComplicationDataWhenPasscodeLocked"}
        for path in (SU, SYS):
            if not path.exists():
                continue
            self.assertEqual(forbidden & set(entries_of(read(path))), set())

    def test_group_definitions_cover_batches(self):
        core = read(CORE)
        defined = set(re.findall(r'KeyCatalogGroup\(name: "([^"]+)"', core))
        diagnostic = set(re.findall(
            r'KeyCatalogGroup\(name: "([^"]+)", diagnostic: true\)', core))
        self.assertIn("Advanced & Testing", diagnostic)
        self.assertIn("Space & Reserve", diagnostic)
        self.assertNotIn("Coming Soon Tip", diagnostic)
        self.assertNotIn("Update UI State", diagnostic)
        for path in (SU, SYS):
            if not path.exists():
                continue
            self.assertLessEqual(set(groups_of(read(path))), defined)

    def test_settings_phone_preset_entry(self):
        self.assertIn("case keyCatalogSettingsPhone", read(DEST))
        host = read(HOST)
        self.assertIn('KeyCatalogView(presetGroups: ["Settings", "Phone"])', host)
        catalog = read(CATALOG)
        self.assertIn('page(id: "page.keyCatalogSettingsPhone", category: .advancedTools',
                      catalog)


class KeyCatalogTargetMembershipTests(unittest.TestCase):
    """Pin that the KeyCatalog definition files are actually compiled
    into the GestaltX app target: they must be tracked by git and must
    fall inside the target's effective Sources set. The GestaltX
    target takes most of its sources from a
    PBXFileSystemSynchronizedRootGroup over the LilaShift/ folder, so
    membership is computed by expanding that folder on disk plus the
    explicit Sources build phase entries (the same regex-based
    project parsing style as TestTargetMembershipTests). A cloud
    build failure report claimed `cannot find 'KeyCatalog' in scope`;
    this test keeps the membership facts themselves under regression
    so any future removal is caught locally instead of on CI.
    """

    DEFINITION_FILES = (
        "LilaShift/Facet/Core/KeyCatalog.swift",
        "LilaShift/Facet/Core/KeyCatalogSU.swift",
        "LilaShift/Facet/Core/KeyCatalogSystem.swift",
    )
    REFERENCING_FILES = (
        "LilaShift/KeyCatalogView.swift",
        "LilaShift/LilaShiftClassicPageHost.swift",
    )

    @classmethod
    def setUpClass(cls):
        import subprocess

        project = read(ROOT / "LilaShift.xcodeproj" / "project.pbxproj")

        # Synchronized roots can have target-specific exclusions before path.
        def objects(kind):
            pattern = (r"^\t\t(\w+) /\* [^*]* \*/ = \{\s*isa = " +
                       re.escape(kind) + r";(.*?)^\t\t\};")
            return dict(re.findall(pattern, project, re.M | re.S))

        roots = objects("PBXFileSystemSynchronizedRootGroup")
        exceptions = objects("PBXFileSystemSynchronizedBuildFileExceptionSet")
        target_id, target = re.search(
            r"(\w+) /\* GestaltX \*/ = \{\s*isa = PBXNativeTarget;(.*?)\n\t\t\};",
            project, re.S).groups()
        sync_ids = re.findall(
            r"(\w+) /\*", re.search(
                r"fileSystemSynchronizedGroups = \((.*?)\);",
                target, re.S).group(1))
        members = set()
        for gid in sync_ids:
            group = roots[gid]
            folder = re.search(r"^\s*path = ([^;]+);", group, re.M).group(1)
            base = (ROOT / folder.strip('"')).resolve()
            excluded = set()
            refs = re.search(r"exceptions = \((.*?)\);", group, re.S)
            if refs:
                for eid in re.findall(r"^\s*(\w+)", refs.group(1), re.M):
                    entry = exceptions[eid]
                    if re.search(r"\btarget = (\w+)", entry).group(1) != target_id:
                        continue
                    files = re.search(r"membershipExceptions = \((.*?)\);", entry, re.S)
                    if files:
                        excluded.update(v.strip().strip('"') for v in files.group(1).split(",") if v.strip())
            for path in base.rglob("*"):
                if path.is_file() and path.relative_to(base).as_posix() not in excluded:
                    members.add(path.relative_to(ROOT.resolve()).as_posix())
        # Explicit Sources phase entries, resolved build file ->
        # file reference -> path (bare file names resolved by name).
        phases = re.search(r"buildPhases = \((.*?)\);", target, re.S).group(1)
        phase_id = re.search(r"(\w+) /\* Sources \*/", phases).group(1)
        entries = re.search(
            rf"{phase_id} /\* Sources \*/ = \{{.*?files = \((.*?)\);",
            project, re.S).group(1)
        build_files = dict(re.findall(
            r"^\s*(\w+) = \{isa = PBXBuildFile; fileRef = (\w+)",
            project, re.M))
        file_refs = dict(re.findall(
            r"^\s*(\w+) = \{isa = PBXFileReference; [^\n]*?"
            r"path = \"?([^\";]+)", project, re.M))
        for entry in re.findall(r"(\w+)\s*(?:/\*.*?\*/)?\s*,", entries):
            ref = build_files.get(entry)
            if ref in file_refs:
                members.add(Path(file_refs[ref]).name)
        cls.members = members
        cls.member_names = {Path(name).name for name in members}
        tracked = subprocess.run(
            ["git", "ls-files"], cwd=ROOT, check=True,
            capture_output=True, text=True).stdout.splitlines()
        cls.tracked = set(tracked)

    def test_definition_files_tracked_by_git(self):
        for rel in self.DEFINITION_FILES:
            with self.subTest(file=rel):
                self.assertIn(rel, self.tracked)

    def test_definition_files_in_gestaltx_target_sources(self):
        for rel in self.DEFINITION_FILES:
            with self.subTest(file=rel):
                self.assertIn(rel, self.members)

    def test_referencing_files_in_gestaltx_target_sources(self):
        # The legacy copy is tracked for path-based tests, not compiled.
        self.assertNotIn("AuroraClassicPageHost.swift", self.member_names)
        for rel in self.REFERENCING_FILES:
            with self.subTest(file=rel):
                self.assertIn(rel, self.members)
                self.assertIn(Path(rel).name, self.member_names)

    def test_definitions_still_live_in_the_member_files(self):
        core = read(ROOT / self.DEFINITION_FILES[0])
        self.assertIn("enum KeyCatalog {", core)
        self.assertIn("struct KeyCatalogEntry", core)


if __name__ == "__main__":
    unittest.main()
