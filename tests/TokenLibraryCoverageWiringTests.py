# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the 60000002 token fixes.

Pins the three repairs made after the 60000001 device run, in
which a certificate-signed install with the Application and
Media tokens imported still showed every Facet tool
unavailable while 签名体检 declared everything fine:

- Hotd0g.extractTokens must match per whitespace-separated
  segment first: flattening the whole input glued the second
  pasted token onto the first token's path (the path charset
  excludes whitespace, but flattened text has none), so only
  one root was ever consumed. The flattened pass survives only
  as a fallback for a single token wrapped across lines.
- The Facet probe's failure branch must name a missing
  /private/var/mobile/Library token before it may blame the
  signature, and the signature text is reserved for installs
  with no live token at all.
- The token verdict must not call a token set "usable" — nor
  let 签名体检 declare every feature available — when the
  Library root is not covered: .partial is the intermediate
  state, and both real readers (home card, 签名体检) pass the
  actual Library coverage probe.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
HOTD0G = ROOT / "GestaltX" / "Facet" / "Core" / "Hotd0g.swift"
FACET_MODULE = ROOT / "GestaltX" / "Facet" / "App" / "FacetModule.swift"
TOKEN_STATUS = ROOT / "GestaltX" / "HomeTokenCertStatus.swift"
SIGNING_HEALTH = ROOT / "GestaltX" / "SystemTweaksView.swift"
LIBRARY = "/private/var/mobile/Library"


def read(path):
    return path.read_text(encoding="utf-8")


def body(source, start_marker, end_marker):
    start = source.index(start_marker)
    end = source.index(end_marker, start)
    return source[start:end]


class TokenLibraryCoverageWiringTests(unittest.TestCase):
    def test_extract_tokens_matches_per_segment_before_flattening(self):
        extract = body(read(HOTD0G), "static func extractTokens",
                       "static func hasTokenCoverage")
        self.assertIn(
            "components(separatedBy: .whitespacesAndNewlines)", extract)
        self.assertIn("for segment in segments", extract)
        # The flattened pass may only run when no segment matched.
        self.assertIn("if found.isEmpty", extract)
        self.assertLess(extract.index("for segment in segments"),
                        extract.index("if found.isEmpty"))

    def test_probe_names_missing_library_token_before_signature(self):
        probe = body(read(FACET_MODULE),
                     "private nonisolated static func runProbe",
                     "/// Wallet card state")
        library_branch = probe.index(
            'hasTokenCoverage(for: "/private/var/mobile/Library")')
        signature_branch = probe.index("Hotd0g.bundleMismatch()")
        self.assertLess(library_branch, signature_branch)
        self.assertIn("The imported sandbox token does not cover "
                      "/private/var/mobile/Library", probe)
        # The signature text is gated on having no live token.
        self.assertIn(
            "Hotd0g.activeTokenPaths.isEmpty, Hotd0g.bundleMismatch()",
            probe)

    def test_verdict_requires_library_coverage_for_usable(self):
        status = read(TOKEN_STATUS)
        self.assertIn("case partial(coveredCount: Int)", status)
        self.assertIn("libraryCovered: Bool = true", status)
        self.assertIn(".partial(coveredCount: activeCount)", status)
        # The home-card reader passes the real coverage probe.
        self.assertIn('libraryCovered: Hotd0g.hasTokenCoverage(\n'
                      '                for: "/private/var/mobile/Library")',
                      status)

    def test_signing_health_view_uses_partial_state(self):
        view = read(SIGNING_HEALTH)
        self.assertIn("case .partial(let coveredCount):", view)
        # One verdict feeds both the summary and details. Keep the real
        # coverage check, but keep raw filesystem paths out of status copy.
        # The verdict is tiered by the classify snapshot's signing
        # method (signingDirect), sourced from the installed-access
        # model at every recomputation.
        reader = view.split("private static func currentVerdict(signingDirect: Bool)", 1)[1].split("private var verdictText:", 1)[0]
        self.assertIn("verdict = Self.currentVerdict(", view)
        self.assertIn("signingDirect: installedAccess.snapshot.method.grantsWithoutToken", view)
        self.assertEqual(view.count("libraryCovered: Hotd0g.hasTokenCoverage("), 1)
        self.assertIn("libraryCovered: Hotd0g.hasTokenCoverage(", reader)
        self.assertIn('for: "/private/var/mobile/Library"', reader)
        message = view.split("private var verdictText:", 1)[1].split("private var verdictSymbol:", 1)[0]
        partial = message.split("case .partial(let coveredCount):", 1)[1].split("case .notImported:", 1)[0]
        self.assertIn(r"\(coveredCount)", partial)
        self.assertIn("部分目录尚未授权", partial)
        self.assertNotIn("/private/var/", message)


if __name__ == "__main__":
    unittest.main()
