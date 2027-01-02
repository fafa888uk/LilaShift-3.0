# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the DVT channel-check diagnostics
and the pair-verify self-healing retry.

Pins:
- the combined probe keeps a structured report (ports dialled,
  discovery outcome, answering port) and logs one summary line;
  the plain `probeCombined` stays as a thin wrapper so existing
  callers and tests keep working;
- the discovery fallback also has a detailed form that returns
  the candidate list even when nothing answers;
- `DVTError.diagnosticLabel` preserves the raw FFI codes for
  `.underlying` instead of collapsing them away;
- the FFI pair-verify logs the endpoint it dials and the
  failure's diagnostic label;
- the view model renders a one-line check detail (stage, port,
  raw error), retries exactly once on `.vpnUnreachable` after a
  passed probe, and the page shows that line under the
  last-checked row.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROBE = ROOT / "GestaltX" / "DVTPort" / "UI" / "DVTVPNProbe.swift"
ERROR = ROOT / "GestaltX" / "DVTPort" / "Core" / "DVTError.swift"
TRANSPORT = ROOT / "GestaltX" / "DVTPort" / "Core" / "DVTTransport.swift"
VIEW_MODEL = ROOT / "GestaltX" / "DVTPort" / "UI" / "DVTLocationViewModel.swift"
PAGE = ROOT / "GestaltX" / "DVTPort" / "UI" / "DVTLocationPage.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class DVTCheckDiagnosticsWiringTests(unittest.TestCase):
    def test_probe_report_keeps_the_working(self):
        probe = read(PROBE)
        self.assertIn("struct ProbeReport", probe)
        self.assertIn("let attemptedPorts: [UInt16]", probe)
        self.assertIn("let discoveredCandidates: [UInt16]", probe)
        self.assertIn("func probeCombinedDetailed(", probe)
        self.assertIn('DVTLogger.info("probe: \\(report.summary)")', probe)

    def test_probe_combined_stays_a_thin_wrapper(self):
        probe = read(PROBE)
        self.assertIn(
            "await probeCombinedDetailed(budget: budget, discoverer: discoverer).result",
            probe)

    def test_discovery_detailed_form_returns_candidates(self):
        probe = read(PROBE)
        self.assertIn("struct DiscoveredProbeOutcome", probe)
        self.assertIn("func probeDiscoveredEndpointDetailed(", probe)
        self.assertIn(
            "await probeDiscoveredEndpointDetailed(discoverer: discoverer, probe: probe).answeredPort",
            probe)

    def test_error_diagnostic_label_keeps_raw_ffi_codes(self):
        error = read(ERROR)
        self.assertIn("var diagnosticLabel: String", error)
        self.assertIn('return "ffi \\(code)/\\(subCode): \\(message)"', error)

    def test_page_label_shows_codes_only_for_underlying(self):
        # The full Rust Debug message stays in the error-level
        # log; the page line carries only the raw codes.
        error = read(ERROR)
        self.assertIn("var pageDiagnosticLabel: String", error)
        self.assertIn('return "ffi \\(code)/\\(subCode)"', error)

    def test_verify_logs_endpoint_and_failure(self):
        transport = read(TRANSPORT)
        self.assertIn("pair-verify: dialing", transport)
        self.assertIn(
            'DVTLogger.error("pair-verify failed", detail: error.diagnosticLabel)',
            transport)

    def test_view_model_detail_and_single_retry(self):
        vm = read(VIEW_MODEL)
        self.assertIn("var lastCheckDetail: String?", vm)
        # The check runs the detailed probe with the progress
        # handler wired in (see DVTProbeDeadlineWiringTests);
        # the bare call form went away with that wiring.
        self.assertIn("probeCombinedDetailed(", vm)
        self.assertIn("onProgress: makeProbeProgressHandler()", vm)
        self.assertIn("await verifyPairingGate(provider: provider, probeReport: report)", vm)
        # The retry is bounded to one extra cycle and only for
        # the transient-drop error.
        self.assertIn("if error == .vpnUnreachable, !retried {", vm)
        self.assertIn("error.pageDiagnosticLabel", vm)

    def test_page_renders_the_detail_line(self):
        page = read(PAGE)
        self.assertIn("if let detail = viewModel.lastCheckDetail {", page)
        self.assertIn('"dvt-check-detail"', page)


if __name__ == "__main__":
    unittest.main()
