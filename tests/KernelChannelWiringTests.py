# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the experimental kernel channel (milestone 1).

Pins the invariants the channel was designed around, so a later
merge cannot silently weaken them:

- the vendored backend is complete, unmodified in structure, and
  fully covered by its per-file provenance manifest;
- the profile gate admits only recorded (product type, build)
  pairs, grades the maintainer's Air pair unverified, and fails
  closed on unknown pairs and out-of-window builds;
- the session state machine gates backend setup behind the
  profile verdict and the user's risk consent, rolls the undo
  journal back before teardown, and reports an unclean previous
  session as expired instead of active;
- the backlight payload reads every original before writing and
  restores by reverse-order verified writes;
- the three gate states stay distinct all the way into
  CapabilityGate, and no upstream name reaches a user-facing
  surface.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CHANNEL = ROOT / "GestaltX" / "KernelChannel"
VENDOR = CHANNEL / "Vendor"
BACKEND_M = CHANNEL / "KernelBackend.m"
GATE = CHANNEL / "KernelProfileGate.swift"
SESSION = CHANNEL / "KernelSession.swift"
JOURNAL = CHANNEL / "KernelUndoJournal.swift"
LAB_VIEW = CHANNEL / "KernelChannelLabView.swift"
CAPABILITY = ROOT / "GestaltX" / "CapabilityGate.swift"
CATALOG = ROOT / "GestaltX" / "FeatureCatalog.swift"
DESTINATION = ROOT / "GestaltX" / "AuroraDestination.swift"
HOST = ROOT / "GestaltX" / "AuroraClassicPageHost.swift"
BRIDGING = ROOT / "GestaltX" / "GestaltX-Bridging-Header.h"
NOTICES = ROOT / "THIRD_PARTY_NOTICES.md"
LICENSES = ROOT / "GestaltX" / "Licenses"
PBXPROJ = ROOT / "GestaltX.xcodeproj" / "project.pbxproj"


def read(path):
    return path.read_text(encoding="utf-8")


class KernelChannelVendoringTests(unittest.TestCase):
    def test_backend_tree_complete(self):
        backend = VENDOR / "Backend"
        self.assertTrue((backend / "LICENSE.txt").is_file())
        self.assertIn("GNU GENERAL PUBLIC LICENSE",
                      read(backend / "LICENSE.txt"))
        vendored = read(backend / "VENDORED.md")
        self.assertIn("ab98ffe002422df52f26d3480f6e839ac982f51f", vendored)
        for rel in ("sources/krw/krw.h", "sources/krw/krw.m",
                    "sources/kaslr/kaslr_slide.c",
                    "sources/kaslr/kernel_layout.c",
                    "third_party/libgrabkernel2/LICENSE",
                    "third_party/partial/LICENSE"):
            self.assertTrue((backend / rel).is_file(), rel)
        # All twelve sealed carrier templates ship: the backend
        # looks them up in the app bundle by name at init time.
        templates = sorted(p.name for p in
                           (backend / "resources").glob("*.hwx"))
        self.assertEqual(len(templates), 12)

    def test_remotecall_engine_vendored(self):
        remote = VENDOR / "RemoteCall"
        for rel in ("demo_target.h", "demo_target.m",
                    "remotecall/layout.h",
                    "remotecall/duo_milestone.h",
                    "remotecall/duo_milestone.m",
                    "remotecall/duo_worker_io.h",
                    "remotecall/duo_worker_io.m"):
            self.assertTrue((remote / rel).is_file(), rel)
        # The additive operation API is the payload's entry point.
        self.assertIn("krw_duo_perform_operation",
                      read(remote / "remotecall" / "duo_milestone.h"))

    def test_manifest_covers_every_vendored_file(self):
        manifest = read(VENDOR / "VENDORED-MANIFEST.md")
        on_disk = sorted(
            str(p.relative_to(VENDOR))
            for p in VENDOR.rglob("*") if p.is_file()
            and p.name != "VENDORED-MANIFEST.md")
        self.assertGreaterEqual(len(on_disk), 60)
        for rel in on_disk:
            self.assertIn(f"| {rel} |", manifest, rel)


class KernelChannelGateTests(unittest.TestCase):
    def test_profile_table_pairs_and_grades(self):
        gate = read(GATE)
        for pair in ('"iPad16,1", osBuild: "24B156"',
                     '"iPhone12,1", osBuild: "24B156"',
                     '"iPhone12,3", osBuild: "24B156"',
                     '"iPhone12,5", osBuild: "24B156"',
                     '"iPhone12,8", osBuild: "24A446"',
                     '"iPhone12,8", osBuild: "24B156"',
                     '"iPhone19,2", osBuild: "24A446"',
                     '"iPhone19,4", osBuild: "24A94425"'):
            self.assertIn(pair, gate)
        # The maintainer's Air is graded unverified, never verified.
        air = re.search(r'iPhone18,4.*?grade: \.(\w+)', gate, re.S)
        self.assertIsNotNone(air)
        self.assertEqual(air.group(1), "unverified")

    def test_gate_fails_closed(self):
        gate = read(GATE)
        self.assertIn("case unknownPair", gate)
        self.assertIn("case outOfWindow", gate)
        # Window is iOS 27.0-27.2.1 only: major pinned, minor
        # capped, 27.2 patch capped at 1.
        self.assertIn("parts[0] == 27", gate)
        self.assertIn("minor > 2", gate)
        self.assertIn("minor == 2 && patch > 1", gate)

    def test_session_gates_backend_behind_verdict_and_consent(self):
        session = read(SESSION)
        self.assertIn("guard case .match = profileVerdict", session)
        self.assertIn("guard consentAccepted", session)
        self.assertIn("kernelChannel.riskAccepted.v1", session)
        # An unclean previous session reads as expired.
        self.assertIn("kernelChannel.sessionWasActive.v1", session)
        self.assertIn("case expired", session)
        # Close rolls the journal back before tearing down.
        close_body = session.split("func close()")[1].split("func ")[0]
        self.assertLess(close_body.index("restoreBacklightFade()"),
                        close_body.index("KernelBackendTeardown()"))

    def test_three_states_stay_distinct_in_capability_gate(self):
        capability = read(CAPABILITY)
        self.assertIn("case enableExperimentalChannel", capability)
        self.assertIn('id: "kernel-channel-window"', capability)
        self.assertIn('"page.kernelLab"', capability)
        session = read(SESSION)
        self.assertIn(".needsPrerequisite(.enableExperimentalChannel)",
                      session)
        self.assertIn("case channelClosed", session)
        self.assertIn("case unsupported(reason: String)", session)


class KernelChannelPayloadTests(unittest.TestCase):
    def test_payload_reads_original_before_writing(self):
        backend = read(BACKEND_M)
        apply_body = backend.split("KernelBackendApplyBacklightFadeOff")[1]
        apply_body = apply_body.split("\nBOOL KernelBackendRestoreBacklightFade(")[0]
        self.assertIn("SBScreenWakeAnimationController", apply_body)
        self.assertIn("_animationSettingsForBacklightChangeSource:isWake:",
                      apply_body)
        # The ivar itself is resolved by the shared helper.
        self.assertIn("KBBacklightIvarOffset", apply_body)
        self.assertIn('RCDuoRemoteCreateString(remote,\n        "_backlightFadeDuration"',
                      backend)
        self.assertIn('"class_getInstanceVariable"', backend)
        self.assertIn('"ivar_getOffset"', backend)
        self.assertLess(apply_body.index("KBRemoteRead64"),
                        apply_body.index("KBRemoteWrite64"))
        # A failed apply leaves the caller no journal entries.
        self.assertIn("KernelBackendRestoreBacklightFade(applied",
                      apply_body)

    def test_journal_is_memory_only_and_reverse_restored(self):
        journal = read(JOURNAL)
        self.assertIn("never written", journal)
        self.assertNotIn("UserDefaults", journal)
        self.assertNotIn("FileManager", journal)
        backend = read(BACKEND_M)
        restore_body = backend.split(
            "BOOL KernelBackendRestoreBacklightFade(")[1]
        self.assertIn("reverseObjectEnumerator", restore_body)


class KernelChannelSurfaceTests(unittest.TestCase):
    def test_catalog_destination_host_wiring(self):
        catalog = read(CATALOG)
        self.assertIn('page(id: "page.kernelLab"', catalog)
        self.assertIn("case kernelLab", read(DESTINATION))
        self.assertIn("case .kernelLab: KernelChannelLabView()",
                      read(HOST))
        self.assertIn('#import "KernelChannel/KernelBackend.h"',
                      read(BRIDGING))

    def test_no_upstream_names_on_user_surfaces(self):
        for path in (LAB_VIEW,):
            text = read(path)
            for name in ("Terminus", "Revealer", "Cyanide", "Penumbra"):
                self.assertNotIn(name, text, f"{name} in {path.name}")
        catalog_entry = read(CATALOG).split('page(id: "page.kernelLab"')[1]
        catalog_entry = catalog_entry.split("),")[0]
        for name in ("Terminus", "Revealer", "Cyanide"):
            self.assertNotIn(name, catalog_entry)

    def test_notices_and_license_texts(self):
        notices = read(NOTICES)
        self.assertIn("18. Terminus (bundled code, GPL v3)", notices)
        self.assertIn("https://github.com/Revealer-team/Terminus", notices)
        self.assertIn("19. Cyanide (adapted recipe, AGPL-3.0)", notices)
        self.assertIn("https://github.com/kolbicz/Cyanide", notices)
        for name in ("Terminus-GPL-3.0.txt", "Cyanide-AGPL-3.0.txt",
                     "libgrabkernel2-MIT.txt", "partial-MIT.txt"):
            path = LICENSES / name
            self.assertTrue(path.is_file(), name)
            self.assertGreater(path.stat().st_size, 0, name)
        in_app = read(LICENSES / "ThirdPartyNotices.txt")
        self.assertEqual(notices, in_app)

    def test_app_target_builds_arm64e_for_device(self):
        pbxproj = read(PBXPROJ)
        self.assertEqual(
            pbxproj.count('"ARCHS[sdk=iphoneos*]" = arm64e;'), 2)


class KernelChannelResourceCollisionTests(unittest.TestCase):
    """The synchronized GestaltX folder copies resource files into
    the app bundle flattened by basename, so two LICENSE or README
    files anywhere in the tree collide at GestaltX.app/<name> and
    Xcode fails the build with "Multiple commands produce". The
    vendored backend's third-party license/readme files therefore
    stay in the repository (provenance lives in the manifest, the
    Licenses folder and the notices) but are excluded from the app
    target through a synchronized-folder exception set."""

    EXCEPTED = (
        "KernelChannel/Vendor/Backend/third_party/README.md",
        "KernelChannel/Vendor/Backend/third_party/libgrabkernel2/LICENSE",
        "KernelChannel/Vendor/Backend/third_party/partial/LICENSE",
    )
    APP_TARGET = "3657C2D8303730E800908AE2"

    def _exception_block(self):
        pbxproj = read(PBXPROJ)
        blocks = re.findall(
            r"isa = PBXFileSystemSynchronizedBuildFileExceptionSet;"
            r"(.*?)target = (\w+)", pbxproj, re.S)
        for body, target in blocks:
            if target == self.APP_TARGET:
                return body
        return None

    def test_colliding_vendored_files_excepted_but_kept(self):
        block = self._exception_block()
        self.assertIsNotNone(block, "no exception set for GestaltX target")
        for rel in self.EXCEPTED:
            self.assertIn(rel + ",", block, rel)
            # Exclusion is membership-only: the file itself stays
            # in the repository for provenance.
            self.assertTrue((ROOT / "GestaltX" / rel).is_file(), rel)
        root_group = re.search(
            r"isa = PBXFileSystemSynchronizedRootGroup;(.*?)sourceTree",
            read(PBXPROJ), re.S)
        self.assertIsNotNone(root_group)
        self.assertIn("exceptions = (", root_group.group(1))

    def test_no_duplicate_resource_basenames_remain(self):
        block = self._exception_block() or ""
        gestaltx = ROOT / "GestaltX"
        producers = {}
        for path in gestaltx.rglob("*"):
            if not path.is_file():
                continue
            if not (path.name.startswith("LICENSE")
                    or path.name.startswith("README")):
                continue
            rel = str(path.relative_to(gestaltx))
            if rel + "," in block:
                continue
            producers.setdefault(path.name, []).append(rel)
        for name, rels in producers.items():
            self.assertEqual(len(rels), 1,
                             f"{name} copied more than once: {rels}")


if __name__ == "__main__":
    unittest.main()
