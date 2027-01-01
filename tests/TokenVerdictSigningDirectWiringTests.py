# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the token verdict's signing tier.

`HomeTokenStatus.verdict` takes `signingDirect`: a signing
that grants by itself (wildcard, bound-bundle, free/dev, per
`HomeSigningMethod.grantsWithoutToken`) must never be reported
as a missing or stale token. The snapshot read in
HomeTokenCertStatus always passed it; the signing-health
verdict and the capability-annotation signal dropped it
(default false), so a bound-bundle install with no token was
misreported as "token not imported" on the 系统调整 banner
and the signing check. Pins: every verdict callsite in the
app passes the flag, sourced from the classify snapshot's
method — never from a second, local classification. The
annotation callsite additionally pins the two sibling drops
found at the same line: libraryCovered (a Library-less token
set never reached the neutral .partial) and the missing
consume + GX-ledger merge (an unconsumed Hotd0g-only read
contradicted the home card's verdict).
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CERT = (ROOT / "GestaltX/HomeTokenCertStatus.swift").read_text(encoding="utf-8")
TWEAKS = (ROOT / "GestaltX/SystemTweaksView.swift").read_text(encoding="utf-8")
ANNOTATION_VIEW = (ROOT / "GestaltX/FeatureCapabilityAnnotationView.swift").read_text(encoding="utf-8")


def verdict_calls(text):
    """Argument lists of every HomeTokenStatus.verdict( call."""
    calls = []
    for match in re.finditer(r"HomeTokenStatus\.verdict\(", text):
        depth = 1
        index = match.end()
        while depth and index < len(text):
            if text[index] == "(":
                depth += 1
            elif text[index] == ")":
                depth -= 1
            index += 1
        calls.append(text[match.end():index - 1])
    return calls


class EveryCallsitePassesSigningDirectTests(unittest.TestCase):
    def test_no_app_callsite_drops_the_flag(self):
        gestaltx = ROOT / "GestaltX"
        offenders = []
        for path in sorted(gestaltx.rglob("*.swift")):
            text = path.read_text(encoding="utf-8")
            for args in verdict_calls(text):
                if "signingDirect:" not in args:
                    offenders.append(str(path.relative_to(ROOT)))
        self.assertEqual(offenders, [])

    def test_snapshot_read_still_passes_classified_method(self):
        self.assertIn("signingDirect: snap.method.grantsWithoutToken", CERT)


class SigningHealthVerdictTests(unittest.TestCase):
    def test_current_verdict_takes_and_forwards_the_flag(self):
        self.assertIn("private static func currentVerdict(signingDirect: Bool)",
                      TWEAKS)
        body = TWEAKS.split("private static func currentVerdict")[1]
        body = body.split("\n    }\n")[0]
        self.assertIn("signingDirect: signingDirect", body)

    def test_callsites_source_the_flag_from_the_snapshot(self):
        # Both recomputations (after the expiry load and on
        # token-sheet dismissal) read the model's classify
        # snapshot, the same source the home card uses.
        self.assertGreaterEqual(
            TWEAKS.count("installedAccess.snapshot.method.grantsWithoutToken"), 2)

    def test_late_classification_recomputes_the_verdict(self):
        # The snapshot lands asynchronously; when the method
        # arrives, the verdict must be recomputed or a direct
        # signing keeps the first (wrong) token verdict.
        self.assertIn(".onChange(of: installedAccess.snapshot.method)", TWEAKS)
        self.assertIn("signingDirect: method.grantsWithoutToken", TWEAKS)


class CapabilityAnnotationSignalTests(unittest.TestCase):
    def test_signal_passes_the_cached_classify_method(self):
        # `own` is the process-cached HomeTokenCertSnapshot
        # from classify — the annotation must tier its verdict
        # by that method instead of judging the token alone.
        self.assertIn("let own = FeatureCapabilityEntitlementCache.snapshot",
                      ANNOTATION_VIEW)
        call = verdict_calls(ANNOTATION_VIEW)
        self.assertEqual(len(call), 1)
        self.assertIn("signingDirect: own.method.grantsWithoutToken", call[0])

    def test_signal_passes_real_library_coverage(self):
        # The same callsite also dropped libraryCovered
        # (default true), so a token set without Library could
        # never land on the neutral .partial here and read as
        # fully usable while the feature pages stayed gated.
        call = verdict_calls(ANNOTATION_VIEW)
        self.assertEqual(len(call), 1)
        self.assertIn("libraryCovered: Hotd0g.hasTokenCoverage(", call[0])
        self.assertIn('"/private/var/mobile/Library"', call[0])

    def test_signal_consumes_and_merges_both_ledgers(self):
        # Judging an unconsumed Hotd0g-only ledger contradicted
        # the home card: the home read consumes the saved
        # tokens (with one forced retry) before judging, and
        # the GX layer — which consumes the same saved strings
        # at launch — may own the live record. The annotation
        # must do the same consume and count active paths
        # across both ledgers.
        self.assertIn("Hotd0g.consumeSavedTokens()", ANNOTATION_VIEW)
        self.assertIn("Hotd0g.consumeSavedTokens(force: true)", ANNOTATION_VIEW)
        self.assertIn("GXSandboxToken.activeTokenPaths()", ANNOTATION_VIEW)
        call = verdict_calls(ANNOTATION_VIEW)
        self.assertEqual(len(call), 1)
        self.assertIn("activeCount: liveTokenPaths.count", call[0])


if __name__ == "__main__":
    unittest.main()
