import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


def read(relative):
    return (ROOT / relative).read_text(encoding="utf-8")


class UINavigationWaitTests(unittest.TestCase):
    """The four content-level UI failures in CI build 6b2c076 were
    traced to test-side sampling, not production code:

    - testCaptureDetails swiped up before waiting, which pushes the
      home page's topmost card (aurora-device-overview) off screen.
    - testCommonShortcuts asserted aurora-home-all-tools with a bare
      isHittable sample — the only element in that test without the
      file-standard hittable wait (its section fades in once).
    - testPluginInjectHomeEntry finished a swipe loop with a bare
      sample instead of the hittable wait.
    - testLaunchArtwork searched the studio catalog for a feature
      the registry files under Home, so it could never appear; the
      test then entered from the home beautification section.
      The 2027-01-01 layout ruling retired that section and filed
      the page in the Tools directory's creative group, so the
      test now enters through the Tools catalog search — the pin
      below follows the current filing.
    """

    def setUp(self):
        self.source = read("UITests/AuroraNavigationUITests.swift")

    def test_capture_details_waits_before_swiping(self):
        self.assertIn("_ = link.wait(for: \\.isHittable, toEqual: true, timeout: 4)",
                      self.source)

    def test_all_tools_entry_uses_hittable_wait(self):
        self.assertIn("all.wait(for: \\.isHittable, toEqual: true, timeout: 4)",
                      self.source)
        self.assertNotIn("XCTAssertTrue(all.isHittable)", self.source)

    def test_plugin_inject_entry_uses_hittable_wait(self):
        self.assertIn("entry.wait(for: \\.isHittable, toEqual: true, timeout: 4)",
                      self.source)

    def test_launch_artwork_enters_from_tools_catalog(self):
        self.assertIn('"aurora-catalog-feature.page.launchArtwork"', self.source)
        self.assertIn('search.typeText("page.launchArtwork")', self.source)
        self.assertNotIn('"aurora-home-core.page.launchArtwork"', self.source)


if __name__ == "__main__":
    unittest.main()
