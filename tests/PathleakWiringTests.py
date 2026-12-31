# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the pathleak fallback scan
(1-17): inode enumeration when the LaunchServices graph is
unavailable, session caching, graph/fallback merging with
per-row source labels.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCAN = ROOT / "LilaShift" / "PathleakContainerScan.swift"
ACCESS_H = ROOT / "LilaShift" / "GXCustomizationAccess.h"
ACCESS_M = ROOT / "LilaShift" / "GXCustomizationAccess.m"
W6VIEWS = ROOT / "LilaShift" / "W6FileBrowserViews.swift"
NOTICES = ROOT / "THIRD_PARTY_NOTICES.md"


def read(path):
    return path.read_text(encoding="utf-8")


class PathleakWiringTests(unittest.TestCase):
    def test_objc_enumeration_is_bounded(self):
        header = read(ACCESS_H)
        self.assertIn("pathleakChildPathsOfParent:", header)
        impl = read(ACCESS_M)
        self.assertIn("pathleakChildPathsOfParent:", impl)
        # fsgetpath enumeration up to a same-volume baseline
        # inode, direct children only, deadline-bounded.
        self.assertIn("fsgetpath(buffer, sizeof(buffer), &volume.f_fsid", impl)
        self.assertIn("stringWithFileSystemRepresentation:buffer", impl)
        self.assertIn("dateWithTimeIntervalSinceNow:45", impl)
        self.assertIn("strchr(buffer + prefixLength + 1, '/') == NULL", impl)

    def test_swift_merge_and_source_labels(self):
        scan = read(SCAN)
        self.assertIn("enum PathleakContainerSource", scan)
        self.assertIn("case graph", scan)
        self.assertIn("case fallback", scan)
        self.assertIn('L("From the app graph")', scan)
        self.assertIn('L("From the fallback scan")', scan)
        self.assertIn("static func merged(graph:", scan)
        # Graph rows win on the same path; fallback only adds.
        self.assertIn("for container in fallback", scan)
        self.assertIn("for container in graph", scan)
        self.assertLess(scan.index("for container in fallback"),
                        scan.index("for container in graph"))

    def test_session_cache_until_exit(self):
        scan = read(SCAN)
        self.assertIn("private static var sessionCache", scan)
        self.assertIn("if !force, let cached = sessionCache", scan)
        self.assertIn("GXCustomizationAccess.pathleakChildPaths(ofParent: parent)",
                      scan)

    def test_parents_cover_apps_extensions_groups_system(self):
        scan = read(SCAN)
        for parent in ("Containers/Data/Application",
                       "Containers/Data/PluginKitPlugin",
                       "Containers/Shared/AppGroup",
                       "containers/Data/System"):
            self.assertIn(parent, scan)
        # Identity is read from the container itself, never
        # invented.
        self.assertIn("AppGroupDiscovery.groupID(for: url)", scan)

    def test_page_wiring_and_notices(self):
        self.assertIn("PathleakContainerScanView()", read(W6VIEWS))
        notices = read(NOTICES)
        self.assertIn("Regitela / pathleak (mechanism port, GPL-3.0)", notices)
        self.assertIn("ichitaso/Regitela", notices)
        self.assertIn("PathleakContainerScan.swift", notices)


if __name__ == "__main__":
    unittest.main()
