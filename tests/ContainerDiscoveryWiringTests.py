"""Wiring checks for the 6.4.10 container-discovery fix.

The dialer page (and two same-shape call sites) resolved other
apps' data containers through the cache-only lookup, so they
failed on any device where nothing had cached the container
first. They now use the three-level discovery the glass
features use, the dialer page surfaces one access-log step
line on failure, and its failure sentence renders once.
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


DIALER = read("GestaltX/DialerSkin.swift")
VOICE = read("GestaltX/VoiceMemoExport.swift")
SOUND = read("GestaltX/AppSoundStore.swift")
LOWPORT = read("GestaltX/LowPortViews.swift")
RESTORE = read("GestaltX/OneClickRestore.swift")

FAILURE = "The Phone app container could not be opened on this device."


class ContainerDiscoveryTests(unittest.TestCase):
    def test_dialer_uses_three_level_discovery(self):
        self.assertIn(
            "GXCustomizationAccess.resolveDataContainer(for: mobilePhoneBundleID)", DIALER)
        self.assertNotIn("applicationContainer(for: mobilePhoneBundleID", DIALER)

    def test_same_shape_sites_use_discovery(self):
        self.assertIn("resolveDataContainer(for: voiceMemosBundleID)", VOICE)
        self.assertNotIn("applicationContainer(for: voiceMemosBundleID", VOICE)
        self.assertIn("resolveDataContainer(for: app.id)", SOUND)

    def test_diagnostic_captures_access_log_steps(self):
        self.assertIn("phoneContainerDiagnostic()", DIALER)
        self.assertIn('"GestaltX.worse_query.log"', DIALER)
        self.assertIn('message.hasPrefix("resolveDataContainer[")', DIALER)

    def test_failure_sentence_renders_once(self):
        self.assertEqual(LOWPORT.count(FAILURE), 1)
        self.assertNotIn(f'message = L("{FAILURE}")', LOWPORT)
        self.assertIn("containerStep", LOWPORT)

    def test_restore_shares_the_fixed_lookup(self):
        self.assertIn("DialerSkin.phoneContainer()", RESTORE)


if __name__ == "__main__":
    unittest.main()
