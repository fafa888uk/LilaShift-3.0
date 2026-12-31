# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for line B (carrier): per-root grant
routing in the Facet shim, the visible self-built carrier file,
the 4097 reconnect-once guard and the storage-class grant.

Pins:
- GrantPath splits by root following Hotd0gPathPolicy (the
  Swift policy is the source of truth; the ObjC side only
  references it): Library tries the fid (local) route first
  with the GX route as fallback, Containers/Media keep the GX
  route first with fid as fallback, and the root fallback
  mirrors the same per-root order;
- FPCarrier tries the app's own visible Documents carrier file
  (LilaShift.carrier, no dot prefix) before the CloudDocs
  carrier, reusing an existing file;
- Hotd0g.swift reconnects at most once after a 4097 /
  interrupted failure and classifies the four 4097 signature
  failure shapes;
- WebClips (storage-class root) grants go through the forced
  grant with a 20-second denial cooldown, and the Samae home
  preset restore path uses that entry for WebClips writes.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SHIM = ROOT / "LilaShift" / "Facet" / "Access" / "Hotd0gShim.m"
HOTDOG = ROOT / "LilaShift" / "Facet" / "Core" / "Hotd0g.swift"
PRESET = ROOT / "LilaShift" / "SamaeBeauty" / "SamaeHomePresetStore.swift"
ICON = ROOT / "LilaShift" / "Facet" / "Core" / "IconThemeStore.swift"


def read(path):
    return path.read_text(encoding="utf-8")


def grant_path_body(shim):
    start = shim.index("static NSDictionary *GrantPath(")
    end = shim.index("NSDictionary *hd_grant_path(", start)
    return shim[start:end]


class GrantPathRootSplitTests(unittest.TestCase):
    def test_policy_is_referenced_as_source_of_truth(self):
        body = grant_path_body(read(SHIM))
        self.assertIn("Hotd0gPathPolicy", body)

    def test_library_prefers_fid_then_gx(self):
        body = grant_path_body(read(SHIM))
        self.assertIn("isLibraryRoot", body)
        fid_first = body.index("hd_fid_grant(canonical)")
        gx_after = body.index("GrantViaGXRoute(canonical)", fid_first)
        self.assertLess(fid_first, gx_after)

    def test_containers_media_keep_gx_first(self):
        body = grant_path_body(read(SHIM))
        # The non-Library branch still attempts the GX route
        # before the fid route.
        self.assertIn("GrantViaGXRoute(canonical)", body)
        self.assertIn("hd_fid_grant(canonical)", body)


def fp_carrier_body(shim):
    start = shim.index("static BOOL FPCarrier(")
    end = shim.index("static NSDictionary *ProbeProviderDomain(", start)
    return shim[start:end]


class VisibleCarrierTests(unittest.TestCase):
    def test_visible_carrier_file_tried_before_clouddocs(self):
        body = fp_carrier_body(read(SHIM))
        self.assertIn("LilaShift.carrier", body)
        self.assertNotIn(".LilaShift.carrier", body)
        self.assertLess(body.index("LilaShift.carrier"),
                        body.index("com~apple~CloudDocs"))

    def test_carrier_reuses_existing_file_and_checks_fp_record(self):
        body = fp_carrier_body(read(SHIM))
        self.assertIn("fileExistsAtPath:marker", body)
        self.assertIn("createFileAtPath:marker", body)
        self.assertIn("BMRecordFor(localBookmark, 0x2070, NULL)", body)
        self.assertIn("localParts.count >= 4", body)


class ReconnectOnce4097Tests(unittest.TestCase):
    def test_failure_timestamp_and_single_reconnect_guard(self):
        swift = read(HOTDOG)
        self.assertIn("lastInterruptedFailureAt", swift)
        self.assertIn("reconnectAttemptsSinceSuccess", swift)
        self.assertIn("reconnectAttemptCount", swift)
        self.assertIn("func reconnectOnceAfterInterruption() -> Bool", swift)

    def test_grant_entry_uses_the_guard(self):
        swift = read(HOTDOG)
        grant = swift.split("static func grant(_ path: String) throws")[1]
        grant = grant.split("// MARK: - File I/O")[0]
        self.assertIn("isInterruptedGrantFailure", grant)
        self.assertIn("reconnectOnceAfterInterruption()", grant)
        self.assertIn("noteGrantSuccessForReconnectGuard()", grant)

    def test_four_way_4097_classification(self):
        swift = read(HOTDOG)
        self.assertIn("enum Hotd0g4097Diagnosis", swift)
        for case_name in ("machLookupDenied", "missingApplicationIdentifier",
                          "bundleIDMismatch", "serviceUnresponsive"):
            self.assertIn(case_name, swift)
        self.assertIn("func classify4097(detail: String, signing: [String: Any])",
                      swift)
        self.assertIn("func diagnose4097(detail: String) -> Hotd0g4097Diagnosis",
                      swift)


class StorageClassGrantTests(unittest.TestCase):
    def test_storage_class_entry_with_denial_cooldown(self):
        swift = read(HOTDOG)
        self.assertIn('storageClassWebClipsRoot = "/private/var/mobile/Library/WebClips"',
                      swift)
        self.assertIn("func isStorageClassPath(_ path: String) -> Bool", swift)
        self.assertIn("func grantStorageClass(_ path: String) -> String", swift)
        self.assertIn("storageClassDenialCooldown: TimeInterval = 20", swift)
        self.assertIn("storageClassDenial", swift)
        # The storage-class entry is built on the forced grant,
        # not the token-coverage early-returning plain grant.
        body = swift.split("func grantStorageClass(_ path: String) -> String")[1]
        body = body.split("static func removeDirectoryRecursive")[0]
        self.assertIn("grantPathForcedResult", body)

    def test_preset_restore_uses_storage_class_grant(self):
        preset = read(PRESET)
        self.assertIn("io.prepareStorageClassAccess()", preset)
        io = read(ROOT / "LilaShift" / "SamaeBeauty" / "SamaeBeautyIO.swift")
        self.assertIn("func prepareStorageClassAccess() throws", io)
        self.assertIn("Hotd0g.grantStorageClass(grantRoot + \"/WebClips\")", io)

    def test_icon_theme_store_retry_loop_untouched(self):
        # IconThemeStore's EPERM retry loop keeps calling the
        # plain forced grant: routing it through the cooldown
        # entry would change its retry semantics (line B call,
        # recorded in the commit message).
        icon = read(ICON)
        self.assertIn("Hotd0g.grantForced(webClipsDir)", icon)
        self.assertNotIn("grantStorageClass", icon)


if __name__ == "__main__":
    unittest.main()
