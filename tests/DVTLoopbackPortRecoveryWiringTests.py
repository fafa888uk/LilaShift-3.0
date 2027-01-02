# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the loopback port recovery:
persisted verified port, launch seeding, and the bounded
sequential scan.

Device evidence (2026-12-10, iPhone Air / iOS 27.0.1): with
the tunnel up and pairing already done, port 49152 never
answered even on Wi-Fi — the real RemotePairing port was
found by Bonjour. So "49152 silent" says nothing about the
service or the network path: the candidate sources were the
gap. The probe's recorded port lived only in memory, so
every cold start began from the default port and depended
on a fresh Bonjour round, which needs a local-network
interface; on a path without one (cellular-only, cold start,
listener not on 49152) the check was a dead end.

Fix pinned here: a validated port is persisted with the
pairing record and seeds the endpoint's candidate order on
first use after a launch, and when the Bonjour round still
produces no answer the probe walks a bounded window above
the default port (ports are handed out in order from
49152; the walk is concurrent since the deadline fix — see
DVTProbeDeadlineWiringTests). A scan that finds nothing
reports only the window it covered — no verdict about the
network or the service is drawn from it. The earlier
cellular-only ceiling attribution (view-model flag, page
explanation block, ceiling note next to the probe) is
removed with it.

Pins:
- the store persists the verified port and forgets it with
  everything else it owns;
- note/reset on the endpoint persist/clear in step, and
  `effectivePort` seeds once from the persisted record;
- `probeOrder` keeps its exact cached-then-default order;
- the scan window is 49152+1 ... 49152+256, runs only
  after the discovery round, reuses the per-attempt
  timeout, and records a hit on the endpoint;
- the report carries the scanned bounds and the summary
  renders them;
- the ceiling attribution is gone everywhere and the
  generic failure copy is byte-identical to before.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROBE = ROOT / "GestaltX" / "DVTPort" / "UI" / "DVTVPNProbe.swift"
DISCOVERY = ROOT / "GestaltX" / "DVTPort" / "Core" / "DVTPairingPortDiscovery.swift"
FFI = ROOT / "GestaltX" / "DVTPort" / "Core" / "DVTFFI.swift"
STORE = ROOT / "GestaltX" / "DVTPort" / "Core" / "DVTPairingStore.swift"
VIEW_MODEL = ROOT / "GestaltX" / "DVTPort" / "UI" / "DVTLocationViewModel.swift"
PAGE = ROOT / "GestaltX" / "DVTPort" / "UI" / "DVTLocationPage.swift"


def read(path):
    return path.read_text(encoding="utf-8")


def region(text, start, end):
    return text[text.index(start):text.index(end)]


class DVTLoopbackPortRecoveryWiringTests(unittest.TestCase):
    # MARK: - Persistence

    def test_store_persists_verified_service_port(self):
        store = read(STORE)
        self.assertIn('verifiedServicePortAccount = "verified-service-port"', store)
        self.assertIn("func saveVerifiedServicePort(_ port: UInt16) throws", store)
        self.assertIn("func loadVerifiedServicePort() throws -> UInt16?", store)
        self.assertIn("func deleteVerifiedServicePort() throws", store)

    def test_forget_pairing_also_forgets_the_port(self):
        store = read(STORE)
        delete_all = region(store, "func deleteAll() throws", "// MARK: - Keychain primitives")
        self.assertIn("Self.verifiedServicePortAccount", delete_all)

    def test_note_and_reset_keep_the_persisted_record_in_step(self):
        ffi = read(FFI)
        note = region(ffi, "static func noteDiscoveredPort", "static func resetDiscoveredPort")
        self.assertIn("DVTPairingStore().saveVerifiedServicePort(candidate)", note)
        reset = region(ffi, "static func resetDiscoveredPort", "/// One-time FFI setup")
        self.assertIn("DVTPairingStore().deleteVerifiedServicePort()", reset)

    def test_effective_port_seeds_once_from_the_persisted_record(self):
        ffi = read(FFI)
        effective = region(ffi, "static var effectivePort", "static func noteDiscoveredPort")
        self.assertIn("seededPersistedPort", effective)
        self.assertIn("DVTPairingStore().loadVerifiedServicePort()", effective)
        self.assertIn("return discoveredPort ?? port", effective)

    def test_probe_order_semantics_unchanged(self):
        probe = read(PROBE)
        self.assertIn(
            "return cached == standard || cached == 0 ? [standard] : [cached, standard]",
            probe)

    # MARK: - Bounded scan

    def test_scan_window_is_bounded_above_the_default(self):
        probe = read(PROBE)
        self.assertIn("static let scanWindowSize: UInt16 = 256", probe)
        self.assertIn(
            "(DVTLoopbackEndpoint.port + 1)...(DVTLoopbackEndpoint.port + scanWindowSize)",
            probe)

    def test_scan_runs_only_after_the_discovery_round(self):
        probe = read(PROBE)
        combined = region(
            probe, "static func probeCombinedDetailed", "/// The port-discovery fallback")
        discovery_at = combined.index("probeDiscoveredEndpointDetailed(")
        scan_at = combined.index("probeScannedEndpointDetailed(")
        self.assertLess(discovery_at, scan_at)

    def test_scan_hit_is_recorded_with_the_shared_attempt_timeout(self):
        probe = read(PROBE)
        scan = region(
            probe, "static func probeScannedEndpointDetailed", "// MARK: - Opening LocalDevVPN")
        self.assertIn("DVTLoopbackEndpoint.noteDiscoveredPort(candidate)", scan)
        self.assertIn("DVTVPNProbe.discoveredPortAttemptTimeout", scan)
        # The walk is concurrent (deadline fix): a task group
        # bounded by `scanConcurrency`, not the old serial
        # one-port-at-a-time loop.
        self.assertIn("withTaskGroup", scan)
        self.assertIn("scanConcurrency", scan)
        self.assertNotIn("for candidate in scanWindow", scan)

    def test_report_records_the_scanned_bounds(self):
        probe = read(PROBE)
        self.assertIn("let scanBounds: ClosedRange<UInt16>?", probe)
        self.assertIn(
            'line += " scan=[\\(scanBounds.lowerBound)-\\(scanBounds.upperBound)]"',
            probe)

    # MARK: - Ceiling attribution rollback

    def test_cellular_ceiling_attribution_is_gone(self):
        for path in (PROBE, DISCOVERY, VIEW_MODEL, PAGE):
            text = read(path)
            self.assertNotIn("CELLULAR-ONLY CEILING", text, str(path))
            self.assertNotIn("serviceBlockedByCellularOnly", text, str(path))
        self.assertNotIn("dvt-cellular-block", read(PAGE))
        self.assertNotIn("isCellularOnly()", read(VIEW_MODEL))

    def test_discovery_no_longer_claims_to_be_the_only_source(self):
        discovery = read(DISCOVERY)
        self.assertNotIn("ONLY source of non-default", discovery)
        self.assertIn("three candidate sources", discovery)

    def test_generic_failure_copy_unchanged(self):
        vm = read(VIEW_MODEL)
        # The pre-existing probe-stage detail and the generic
        # needs-service hint stay exactly as they were, so a
        # failure keeps its original wording on every path.
        self.assertIn("服务发现未找到候选端口（本机服务可能未广播）", vm)
        self.assertIn("解锁设备，核对本地网络权限，点「重新检查」。无需再打开其他 VPN。", vm)


if __name__ == "__main__":
    unittest.main()
