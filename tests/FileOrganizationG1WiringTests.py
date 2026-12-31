# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for line G1 (file operations & organisation).

Pins the G1 invariants so a merge cannot silently weaken them:
- extended scope + Go to Path run over the existing browser /
  lease listing, with read-only scopes refusing writes;
- favorites are stored by app identity + relative path so they
  follow an app into a new container;
- every destructive operation routes through the safety net
  (vault backup / Recently Deleted), verifies by read-back and
  keeps a restore path; permanent deletion exists only in
  Recently Deleted;
- ZIP extraction refuses traversal, symlinks and encrypted
  archives before writing;
- favorites/recents land on the browser home's first screen;
- no upstream project or author name appears in user-visible
  copy of the new files.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ORG = ROOT / "LilaShift" / "W6FileOrganization.swift"
OPS = ROOT / "LilaShift" / "W6FileOperations.swift"
STORES = ROOT / "LilaShift" / "W6FileStores.swift"
VIEWS = ROOT / "LilaShift" / "W6FileOrganizationViews.swift"
BROWSER_VIEWS = ROOT / "LilaShift" / "W6FileBrowserViews.swift"
REGISTRATION = ROOT / "LilaShift" / "W6Registration.swift"
NOTICES = ROOT / "THIRD_PARTY_NOTICES.md"
IN_APP_NOTICES = ROOT / "LilaShift" / "Licenses" / "ThirdPartyNotices.txt"


def read(path):
    return path.read_text(encoding="utf-8")


class FileOrganizationG1WiringTests(unittest.TestCase):
    def test_scope_and_goto_use_existing_access_layer(self):
        org = read(ORG)
        self.assertIn("enum W6ExtendedScope", org)
        self.assertIn("systemGroupCandidates", org)
        self.assertIn("containerURL(forSecurityApplicationGroupIdentifier", org)
        self.assertIn("enum W6GoToPath", org)
        # Lease fallback for paths in other containers, no new bridge.
        self.assertIn("W6FileBrowser.leasedEntries", org)
        self.assertIn("static func isReadOnlyScope", org)

    def test_sort_search_largest_are_bounded(self):
        org = read(ORG)
        self.assertIn("enum W6SortOrder", org)
        for case in ("case name", "case modifiedDate", "case createdDate", "case size"):
            self.assertIn(case, org)
        self.assertIn("static func sections", org)
        self.assertIn("enum W6RecursiveSearch", org)
        self.assertIn("maximumResults = 500", org)
        self.assertIn("enum W6LargestFiles", org)
        self.assertIn("static let limit = 100", org)

    def test_operations_have_safety_net_and_readback(self):
        ops = read(OPS)
        self.assertIn("enum W6SafetyVault", ops)
        self.assertIn("enum W6RecentlyDeleted", ops)
        self.assertIn("static func trash(url:", ops)
        self.assertIn("static func restore", ops)
        self.assertIn("static func permanentlyDelete", ops)
        # Delete defaults to Recently Deleted, gated by settings.
        self.assertIn("settings.allowDeleting", ops)
        self.assertIn("W6RecentlyDeleted.trash(url: entry.url)", ops)
        # Move = copy first, source only trashed afterwards.
        move = ops.split("static func move(entries:")[1].split("static func compress")[0]
        self.assertLess(move.index("copy(entries:"), move.index("W6RecentlyDeleted.trash"))
        # Read-only scopes refuse every write entry point.
        self.assertIn("writeRefusal", ops)

    def test_zip_extract_refuses_unsafe_entries(self):
        ops = read(OPS)
        self.assertIn("enum W6ZipExtract", ops)
        self.assertIn("entry.type == .symlink", ops)
        self.assertIn('contains("..")', ops)
        self.assertIn("ExtractError.encryptedEntry", ops)

    def test_favorites_follow_container_and_recents_cap(self):
        stores = read(STORES)
        self.assertIn("struct W6Favorite", stores)
        self.assertIn("var bundleID: String?", stores)
        self.assertIn("var relativePath: String", stores)
        self.assertIn("static func resolve", stores)
        self.assertIn("directoryLimit = 15", stores)
        self.assertIn("enum W6ClipboardPath", stores)

    def test_settings_governance_and_browser_settings(self):
        stores = read(STORES)
        for field in ("allowDeleting", "shortcutsReadEnabled", "shortcutsWriteEnabled",
                      "keepDataBeforeRestore", "reopenLastFolder",
                      "showItemCounts", "showFolderSizes"):
            self.assertIn(f"var {field}", stores)
        for field in ("showInode", "listStyle", "fontSize"):
            self.assertIn(f"var {field}", stores)
        self.assertIn("enum W6AppFilter", stores)
        for case in ("case all", "case apple", "case thirdParty",
                     "case backedUp", "case installed", "case uninstalled"):
            self.assertIn(case, stores)

    def test_first_screen_landing_and_browser_ui(self):
        home = read(BROWSER_VIEWS)
        # Favorites/recents section sits above the feature list.
        self.assertLess(home.index("W6FavoritesRecentsSection()"),
                        home.index('title: L("File Browser")'))
        for token in ("W6GoToPathView()", "W6RecentlyDeletedView()",
                      "W6SafetyBackupsView()", "W6FileSettingsView()",
                      "W6Sorting.sorted", "W6RecursiveSearchView", "W6LargestFilesView",
                      "W6FileOperations.delete", "W6FileOperations.duplicate",
                      "W6FileOperations.move", "W6ZipExtract.extract",
                      "W6AppFilter.apply", "Copy Bundle ID", "Copy Container Path"):
            self.assertIn(token, home)
        views = read(VIEWS)
        for token in ("W6FavoriteStore.resolve", "W6RecentStore", "W6RecentlyDeleted.restore",
                      "W6SafetyVault.restore", "W6ClipboardPath.path"):
            self.assertIn(token, views)

    def test_registration_and_notices(self):
        registration = read(REGISTRATION)
        for rid in ("w6-g1-scope-goto", "w6-g1-favorites-recents", "w6-g1-file-operations",
                    "w6-g1-safety-net", "w6-g1-file-settings"):
            self.assertIn(f'id: "{rid}"', registration)
        notices = read(NOTICES)
        self.assertIn("W6FileOrganization.swift", notices)
        self.assertIn("W6FileOperations.swift", notices)
        self.assertEqual(notices, read(IN_APP_NOTICES))

    def test_no_upstream_names_in_user_visible_copy(self):
        for path in (ORG, OPS, STORES, VIEWS):
            text = read(path)
            for line in text.splitlines():
                if 'L("' in line or "title: \"" in line:
                    self.assertNotIn("WQFiles", line)
                    self.assertNotIn("kolbicz", line)
                    self.assertNotIn("3106", line)


if __name__ == "__main__":
    unittest.main()
