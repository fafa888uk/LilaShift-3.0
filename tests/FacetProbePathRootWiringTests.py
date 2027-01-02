# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for FacetToolHost probe paths.

Device evidence (2027-01-02, iPhone18,4 / iOS 27.0.1): Duo
Full-Screen Adaptation opened fine on 6.4.12 and would not
open at all on 6.4.13. The version diff pinned a single-line
regression: the audit-round commit bfba1ffe gave Duo's
FacetToolHost a probePath of
"/private/var/containers/Data/System/com.apple.lsd/Library/Caches",
a directory that does not exist on device, so the host gate's
lstat came back ENOENT and the whole page was judged
unavailable — even though the engine's real route (GX
discovery plus a worse_query lease) never consults that path.

Fix pinned here: Duo's host goes back to the default probe
path, exactly as in 6.4.12. The other probe paths added by
the same commit (funSpringBoard, carrier5G) sit inside the
authorised roots and deliberately stay.

Rule pinned for the future: every FacetToolHost probePath
literal in the tree must live under one of the authorised
/private/var/mobile roots (Library, Containers, Media).
Hosts that pass no probePath use the default path and are
fine by construction.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
GESTALTX = ROOT / "GestaltX"
CLASSIC_HOST = GESTALTX / "AuroraClassicPageHost.swift"

AUTHORISED_ROOTS = (
    "/private/var/mobile/Library/",
    "/private/var/mobile/Containers/",
    "/private/var/mobile/Media/",
)

PROBE_PATH_LITERAL = re.compile(r'probePath:\s*"([^"]+)"')


def probe_path_literals():
    """Every probePath literal in the GestaltX tree, by file."""
    found = {}
    for swift_file in sorted(GESTALTX.rglob("*.swift")):
        literals = PROBE_PATH_LITERAL.findall(
            swift_file.read_text(encoding="utf-8"))
        if literals:
            found[swift_file] = literals
    return found


class FacetProbePathRootWiringTests(unittest.TestCase):
    def test_every_probe_path_literal_sits_under_an_authorised_root(self):
        found = probe_path_literals()
        self.assertTrue(found, "expected at least one probePath literal")
        for swift_file, literals in found.items():
            for literal in literals:
                self.assertTrue(
                    literal.startswith(AUTHORISED_ROOTS),
                    f"{swift_file.name}: probePath {literal!r} is outside "
                    f"the authorised /private/var/mobile roots")

    def test_duo_host_uses_the_default_probe_path(self):
        host = CLASSIC_HOST.read_text(encoding="utf-8")
        duo_lines = [line for line in host.splitlines()
                     if "case .duoAdaptation:" in line]
        self.assertEqual(len(duo_lines), 1)
        self.assertNotIn("probePath", duo_lines[0])
        self.assertIn("DuoAdaptationView()", duo_lines[0])


if __name__ == "__main__":
    unittest.main()
