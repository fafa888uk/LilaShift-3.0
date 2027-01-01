# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the DVT verified-pairing evidence
lifetime.

The channel's `verified` input is `pairingConfirmedAt != nil &&
verifiedProvider == tunnelApp`. That timestamp is evidence earned
by a successful pair-verify, not a display cache. Pins:

- `refreshPairingState()` — the re-read behind the page's
  onAppear — no longer clears the evidence up front; leaving and
  returning to the page used to drop the channel from ready back
  to "verify pairing" with no automatic re-verify;
- the one invalidation a refresh may perform is the one it can
  itself observe: the stored record is gone (state `.none`), and
  there both evidence fields die with the record;
- `forgetPairing()` clears both evidence fields explicitly at
  the deletion site;
- a successful pair-verify still re-stamps the evidence after
  its refresh, and `checkVPN()` still clears it when a fresh
  check starts — invalidation stays event-driven, never
  refresh-driven.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VIEW_MODEL = ROOT / "GestaltX" / "DVTPort" / "UI" / "DVTLocationViewModel.swift"
PAGE = ROOT / "GestaltX" / "DVTPort" / "UI" / "DVTLocationPage.swift"


def read(path):
    return path.read_text(encoding="utf-8")


def body(source, signature):
    """The text of one method: from its signature to the next
    member declared at the same indentation."""
    start = source.index(signature)
    stops = [
        source.find(marker, start + len(signature))
        for marker in ("\n    func ", "\n    private func ", "\n    @Published",
                       "\n    // MARK", "\n    var ", "\n    private var ")
    ]
    stops = [stop for stop in stops if stop != -1]
    end = min(stops) if stops else len(source)
    return source[start:end]


class DVTPairingEvidenceWiringTests(unittest.TestCase):
    def test_page_reentry_goes_through_refresh_all(self):
        page = read(PAGE)
        self.assertIn("viewModel.refreshAll()", page)
        vm = read(VIEW_MODEL)
        self.assertIn("refreshPairingState()", body(vm, "func refreshAll()"))

    def test_refresh_does_not_clear_evidence_up_front(self):
        vm = read(VIEW_MODEL)
        refresh = body(vm, "func refreshPairingState()")
        first_statement = refresh.split("{", 1)[1].strip()
        self.assertFalse(first_statement.startswith("pairingConfirmedAt = nil"))

    def test_refresh_clears_evidence_only_when_record_is_gone(self):
        vm = read(VIEW_MODEL)
        refresh = body(vm, "func refreshPairingState()")
        # Exactly one evidence clear in the whole re-read, and it
        # sits in the no-pairing-file branch alongside `.none`.
        self.assertEqual(refresh.count("pairingConfirmedAt = nil"), 1)
        self.assertEqual(refresh.count("verifiedProvider = nil"), 1)
        none_at = refresh.index("pairingState = .none")
        clear_at = refresh.index("pairingConfirmedAt = nil")
        paired_at = refresh.index("pairingState = .paired")
        self.assertLess(none_at, clear_at)
        self.assertLess(clear_at, paired_at)

    def test_forget_pairing_clears_evidence_at_the_site(self):
        vm = read(VIEW_MODEL)
        forget = body(vm, "func forgetPairing()")
        self.assertIn("pairingConfirmedAt = nil", forget)
        self.assertIn("verifiedProvider = nil", forget)
        self.assertIn("pairingStore.deleteAll()", forget)

    def test_verify_success_restamps_evidence_after_refresh(self):
        vm = read(VIEW_MODEL)
        gate = body(vm, "private func verifyPairingGate(")
        refresh_at = gate.index("refreshPairingState()")
        stamp_at = gate.index("pairingConfirmedAt = Date(); verifiedProvider = provider")
        self.assertLess(refresh_at, stamp_at)

    def test_fresh_check_still_clears_evidence_at_start(self):
        vm = read(VIEW_MODEL)
        check = body(vm, "func checkVPN() async")
        head = check[: check.index("let provider = tunnelApp")]
        self.assertIn("pairingConfirmedAt = nil", head)
        self.assertIn("verifiedProvider = nil", head)


if __name__ == "__main__":
    unittest.main()
