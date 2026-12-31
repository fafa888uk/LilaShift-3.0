# SPDX-License-Identifier: GPL-3.0-only
"""Line I2 groups 17/18/19/20: split route, 4097 breaker, .batter, resolution reachability."""
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
def read(p): return (ROOT/p).read_text(encoding="utf-8")
class T(unittest.TestCase):
    def test_split_route(self):
        s = read("GestaltX/MGMonitor.swift")
        self.assertIn("splorkRoute", s); self.assertIn("24C5049d", s); self.assertIn("mgOnly", s)
        self.assertIn("splorkRouteDescription(for: state)", read("GestaltX/W6FileBrowserViews.swift"))
    def test_breaker(self):
        s = read("GestaltX/Facet/Core/Hotd0g.swift")
        self.assertIn("circuitBreakerThreshold = 3", s); self.assertIn("circuitBreakerBlocksWork", s)
        self.assertIn("circuitBreakerTrippedNotification", s)
        self.assertIn("Hotd0g.circuitBreakerBlocksWork", read("GestaltX/CacheCleanEngine.swift"))
    def test_batter(self):
        s = read("GestaltX/BatterTemplate.swift")
        self.assertIn("BatterTemplateParser", s); self.assertIn("sparseRestoreRefused", s)
        self.assertIn("CustomizationStore(storage: AppDirectories.customizationStorage", s)
        self.assertIn("BatterTemplatesView()", read("GestaltX/ContentView.swift"))
    def test_resolution_reachable(self):
        # Already wired before this line: catalog + directory + host.
        self.assertIn("page.customResolution", read("GestaltX/FeatureCatalog.swift"))
        self.assertIn("page.customResolution", read("GestaltX/LilaShiftToolDirectory.swift"))
        self.assertIn("case .customResolution: ResolutionView(", read("GestaltX/LilaShiftClassicPageHost.swift"))
if __name__ == "__main__": unittest.main()
