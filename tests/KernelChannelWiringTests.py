# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the experimental kernel channel (milestone 1).

Pins the invariants the channel was designed around, so a later
merge cannot silently weaken them:

- the vendored backend is complete, unmodified in structure, and
  fully covered by its per-file provenance manifest;
- the profile gate's only hard condition is the system window
  (runtime-measured OS version inside iOS 27.0–27.2.1): an
  in-window pair the table never recorded still opens, labelled
  untested, while the table itself keeps its data discipline
  (only measured pairs are recorded, the maintainer's Air pair
  graded unverified) and out-of-window systems stay closed with
  the reason stated (user directive, 2027-01-01);
- the session state machine gates backend setup behind the
  profile verdict and the user's risk consent, rolls the undo
  journal back before teardown, and reports an unclean previous
  session as expired instead of active;
- the backlight payload reads every original before writing and
  restores by reverse-order verified writes;
- the three gate states stay distinct all the way into
  CapabilityGate, and no upstream name reaches a user-facing
  surface;
- the lab target's source set is self-contained: it names no
  type that only the app target defines (the bridge into the
  gate vocabulary lives with the gate layer instead, and the
  device identity source has a lab-local definition);
- the channel tree lives at the repository root and is shared by
  the shipping app target and the standalone lab app target as a
  synchronized folder: arm64e is set on the lab target only (the
  app target's build configurations carry no architecture
  narrowing), and the lab target attaches no package that would
  drag the signing stack's binary dependency into its graph.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CHANNEL = ROOT / "KernelChannel"
LAB_APP_DIR = ROOT / "KernelLabApp"
VENDOR = CHANNEL / "Vendor"
BACKEND_M = CHANNEL / "KernelBackend.m"
GATE = CHANNEL / "KernelProfileGate.swift"
SESSION = CHANNEL / "KernelSession.swift"
JOURNAL = CHANNEL / "KernelUndoJournal.swift"
LAB_VIEW = CHANNEL / "KernelChannelLabView.swift"
CAPABILITY = ROOT / "GestaltX" / "CapabilityGate.swift"
BRIDGE = ROOT / "GestaltX" / "KernelSessionCapabilityBridge.swift"
LAB_IDENTITY = LAB_APP_DIR / "KernelLabIdentity.swift"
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
        # Downstream-measured pairs (Cyanide SUPPORT-MATRIX:
        # Supported with Tested = yes) are recorded, each graded
        # unverified — the measurements ran on a newer backend
        # core, not on this one — and each carrying its source.
        for pair in ('"iPad13,17", osBuild: "24A437"',
                     '"iPhone13,1", osBuild: "24A446"',
                     '"iPhone16,1", osBuild: "24A446"',
                     '"iPhone14,3", osBuild: "24A446"',
                     '"iPhone13,4", osBuild: "24A446"',
                     '"iPad13,17", osBuild: "24A446"',
                     '"iPhone16,1", osBuild: "24B156"',
                     '"iPhone18,4", osBuild: "24B156"',
                     '"iPhone14,7", osBuild: "24B156"'):
            self.assertIn(pair, gate)
            row = re.search(re.escape(pair) + r'.*?grade: \.(\w+)',
                            gate, re.S)
            self.assertIsNotNone(row, pair)
            self.assertEqual(row.group(1), "unverified", pair)
        self.assertNotIn("Cyanide", gate)
        # Pairs the matrix lists as Supported without a test
        # confirmation are NOT recorded: the table must not grow
        # by inference. (Sample: a Tested = no pair from the
        # matrix's iOS 27.1 section.)
        self.assertNotIn('"iPhone19,4", osBuild: "24A94232"', gate)

    def test_gate_window_is_the_only_hard_gate(self):
        gate = read(GATE)
        # The verdict has exactly two shapes: inside the window
        # (openable, profile is annotation only) and outside it
        # (closed, reason stated). There is no third verdict
        # that blocks an in-window pair for being unrecorded.
        self.assertIn("case inWindow(profile: KernelDeviceProfile?)",
                      gate)
        self.assertIn("case outOfWindow", gate)
        self.assertNotIn("unknownPair", gate)
        self.assertNotIn("case match", gate)
        # The verdict is decided by the window check on the OS
        # version; the pair lookup only fills the annotation.
        verdict_body = gate.split("static func verdict")[1]
        self.assertIn("guard inWindow(osVersion: osVersion)",
                      verdict_body)
        self.assertIn("return .inWindow(profile: matched)",
                      verdict_body)
        # Out-of-window copy states the actual reason: the
        # system is outside the supported range.
        self.assertIn("不在内核通道的支持范围内", gate)
        # Window is iOS 27.0-27.2.1 only: major pinned, minor
        # capped, 27.2 patch capped at 1.
        self.assertIn("parts[0] == 27", gate)
        self.assertIn("minor > 2", gate)
        self.assertIn("minor == 2 && patch > 1", gate)

    def test_session_gates_backend_behind_verdict_and_consent(self):
        session = read(SESSION)
        self.assertIn("guard case .inWindow = profileVerdict", session)
        self.assertIn("guard consentAccepted", session)
        # The annotation layer never reaches the session as a
        # block: no unrecorded-pair rejection survives anywhere
        # in the session's gate mapping.
        self.assertNotIn("unknownPair", session)
        self.assertNotIn("不在已收录", session)
        self.assertNotIn("通道不会启动", session)
        self.assertIn("case .inWindow(let profile)", session)
        self.assertIn(".supported(profile: profile)", session)
        self.assertIn("kernelChannel.riskAccepted.v1", session)
        # An unclean previous session reads as expired.
        self.assertIn("kernelChannel.sessionWasActive.v1", session)
        self.assertIn("case expired", session)
        # Close rolls the journal back before tearing down.
        close_body = session.split("func close()")[1].split("func ")[0]
        self.assertLess(close_body.index("restoreBacklightFade()"),
                        close_body.index("KernelBackendTeardown()"))
        self.assertLess(close_body.index("restoreWakeAnimation()"),
                        close_body.index("KernelBackendTeardown()"))

    def test_three_states_stay_distinct_in_capability_gate(self):
        capability = read(CAPABILITY)
        self.assertIn("case enableExperimentalChannel", capability)
        self.assertIn('id: "kernel-channel-window"', capability)
        self.assertIn('"page.kernelLab"', capability)
        session = read(SESSION)
        self.assertIn("case channelClosed", session)
        self.assertIn("case unsupported(reason: String)", session)
        # The mapping into gate vocabulary itself lives with the
        # gate layer (see KernelChannelLabSourceSetTests): the
        # shared session only carries the gate state.
        bridge = read(BRIDGE)
        self.assertIn(".needsPrerequisite(.enableExperimentalChannel)",
                      bridge)


class KernelChannelPayloadTests(unittest.TestCase):
    def test_payload_reads_original_before_writing(self):
        backend = read(BACKEND_M)
        apply_body = backend.split("KernelBackendApplyBacklightFadeOff")[1]
        apply_body = apply_body.split("\nBOOL KernelBackendRestoreBacklightFade(")[0]
        self.assertIn("SBScreenWakeAnimationController", apply_body)
        self.assertIn("_animationSettingsForBacklightChangeSource:isWake:",
                      apply_body)
        # The ivar itself is resolved by the shared helper, which
        # the backlight offset resolution delegates to with the
        # fade ivar's name.
        self.assertIn("KBBacklightIvarOffset", apply_body)
        self.assertIn('KBIvarOffset(remote, settings, '
                      '"_backlightFadeDuration"', backend)
        self.assertIn("RCDuoRemoteCreateString(remote, ivarName,",
                      backend)
        self.assertIn('"class_getInstanceVariable"', backend)
        self.assertIn('"ivar_getOffset"', backend)
        self.assertLess(apply_body.index("KBRemoteRead64"),
                        apply_body.index("KBRemoteWrite64"))
        # A failed apply leaves the caller no journal entries.
        self.assertIn("KernelBackendRestoreBacklightFade(applied",
                      apply_body)

    def test_wake_payload_slots_and_journal(self):
        backend = read(BACKEND_M)
        apply_body = backend.split("KernelBackendApplyWakeAnimationOff")[1]
        apply_body = apply_body.split(
            "\nBOOL KernelBackendRestoreWakeSlots(")[0]
        # Same settings-object enumeration as the backlight payload.
        self.assertIn("SBScreenWakeAnimationController", apply_body)
        self.assertIn("_animationSettingsForBacklightChangeSource:isWake:",
                      apply_body)
        # The recipe's slots: two outer speed multipliers plus the
        # nested content settings' duration/speed/delay.
        for slot in ('"_speedMultiplierForWake"',
                     '"_speedMultiplierForLiftToWake"',
                     '"_contentWakeSettings"', '"_duration"',
                     '"_speed"', '"_delay"'):
            self.assertIn(slot, backend)
        # The backlight fade slot belongs to the backlight payload;
        # the wake payload must never write it (journal conflicts).
        self.assertNotIn("_backlightFadeDuration", apply_body)
        # Slots are read before they are written, and a failed
        # apply restores what it already wrote.
        poke_body = backend.split("static BOOL KBPokeDoubleSlot")[1]
        poke_body = poke_body.split(
            "\nBOOL KernelBackendApplyWakeAnimationOff(")[0]
        self.assertLess(poke_body.index("KBRemoteRead64"),
                        poke_body.index("KBRemoteWrite64"))
        self.assertIn("KernelBackendRestoreWakeSlots(applied", apply_body)
        # Restore walks the recorded slots newest-first.
        restore_body = backend.split(
            "BOOL KernelBackendRestoreWakeSlots(")[1]
        self.assertIn("reverseObjectEnumerator", restore_body)
        # Journal, session and surface are wired for the payload.
        self.assertIn("case wakeSlot(object: UInt64, offset: UInt64)",
                      read(JOURNAL))
        session = read(SESSION)
        self.assertIn("func applyWakeAnimationOff()", session)
        self.assertIn("func restoreWakeAnimation()", session)
        self.assertIn("KernelBackendApplyWakeAnimationOff", session)
        self.assertIn("KernelBackendRestoreWakeSlots", session)
        lab = read(LAB_VIEW)
        self.assertIn("session.applyWakeAnimationOff()", lab)
        self.assertIn("session.restoreWakeAnimation()", lab)

    def test_remote_self_test_has_an_entry(self):
        # The backend's getpid self test existed with no caller;
        # the session wraps it and the lab page surfaces it.
        session = read(SESSION)
        self.assertIn("func runRemoteSelfTest()", session)
        self.assertIn("KernelBackendRemoteSelfTest", session)
        self.assertIn("session.runRemoteSelfTest()", read(LAB_VIEW))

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
        self.assertIn('#import "../KernelChannel/KernelBackend.h"',
                      read(BRIDGING))

    def test_lab_view_labels_measurement_without_blocking(self):
        lab = read(LAB_VIEW)
        # Both annotation labels exist and are reachable: a
        # recorded pair reads measured, an in-window pair with
        # no record reads untested — as a footnote that says the
        # channel can still open, never as a rejection.
        self.assertIn("已实测", lab)
        self.assertIn("未实测", lab)
        self.assertIn("通道可以开启", lab)
        self.assertIn("session.profileVerdict.matchedProfile", lab)
        # No copy anywhere on the surface may present an
        # unrecorded pair as a reason the channel cannot open.
        for phrase in ("不在已收录", "不在内核通道画像内",
                       "通道不会启动", "not in the recorded"):
            self.assertNotIn(phrase, lab)
        # The catalog and the capability hard line tell the
        # same story as the page: window gates, pairs annotate.
        catalog_entry = read(CATALOG).split(
            'page(id: "page.kernelLab"')[1].split("),")[0]
        self.assertIn("未收录的组合可开启但会标注未实测",
                      catalog_entry)
        capability = read(CAPABILITY)
        hard_line = capability.split(
            'id: "kernel-channel-window"')[1].split("),")[0]
        self.assertIn("any device inside that range may open it",
                      hard_line)
        self.assertIn("labelled untested", hard_line)

    def test_slash_imports_resolve_relative_to_importer(self):
        # Neither app target carries header search paths, and the
        # generated headermap has no subpath key for the channel
        # folder: the first real build of the integrated tree died
        # scanning this bridging header with
        # 'KernelChannel/KernelBackend.h' file not found. Every
        # quoted import containing a slash — in both bridging
        # headers and across the whole channel tree — must
        # therefore resolve relative to the importing file's own
        # directory, the only mechanism the shipping targets have
        # ever relied on (the share extension reaches into the app
        # folder the same way, with "../GestaltX/...").
        pattern = re.compile(r'#(?:import|include)\s+"([^"]+/[^"]+)"')
        files = [BRIDGING, LAB_APP_DIR / "KernelLab-Bridging-Header.h"]
        files += [p for p in CHANNEL.rglob("*")
                  if p.is_file() and p.suffix in
                  (".h", ".m", ".mm", ".c", ".cpp", ".hpp")]
        offenders = []
        for path in files:
            for line in read(path).splitlines():
                match = pattern.search(line)
                if match and not (path.parent / match.group(1)) \
                        .resolve().is_file():
                    offenders.append(
                        f"{path.relative_to(ROOT)}: {match.group(1)}")
        self.assertEqual(offenders, [])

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

APP_TARGET = "3657C2D8303730E800908AE2"
LAB_TARGET = "D15C0DE00000000000000002"
KC_GROUP = "D15C0DE00000000000000009"
KCLAB_GROUP = "D15C0DE0000000000000000A"


def _object_block(pbxproj, object_id):
    match = re.search(
        re.escape(object_id) + r" /\* [^*]+ \*/ = \{(.*?)\n\t\t\};",
        pbxproj, re.S)
    return match.group(1) if match else None


def _target_config_blocks(pbxproj, target_id):
    target = _object_block(pbxproj, target_id)
    if target is None:
        return []
    list_id = re.search(r"buildConfigurationList = (\w+)", target)
    if list_id is None:
        return []
    config_list = _object_block(pbxproj, list_id.group(1))
    if config_list is None:
        return []
    ids = re.findall(r"(\w{24}) /\* (?:Debug|Release) \*/", config_list)
    return [block for block in
            (_object_block(pbxproj, cid) for cid in ids) if block]


class KernelChannelLabIsolationTests(unittest.TestCase):
    """Lab isolation (plan one): the backend's arm64e requirement
    is carried by a standalone lab app target, never by the
    shipping app. The app target's build configurations must stay
    free of any architecture narrowing, the lab target must sync
    the shared channel folder plus its own shell folder, and its
    package graph must stay clear of the signing stack — the
    package whose binary dependency has no arm64e slice and
    failed the whole graph resolution when the app target was
    narrowed."""

    def test_app_target_has_no_architecture_narrowing(self):
        blocks = _target_config_blocks(read(PBXPROJ), APP_TARGET)
        self.assertEqual(len(blocks), 2)
        for block in blocks:
            self.assertNotIn("ARCHS[sdk=iphoneos*]", block)

    def test_arm64e_lives_on_the_lab_target_only(self):
        pbxproj = read(PBXPROJ)
        self.assertEqual(
            pbxproj.count('"ARCHS[sdk=iphoneos*]" = arm64e;'), 2)
        blocks = _target_config_blocks(pbxproj, LAB_TARGET)
        self.assertEqual(len(blocks), 2)
        for block in blocks:
            self.assertIn('"ARCHS[sdk=iphoneos*]" = arm64e;', block)

    def test_lab_target_shape_and_shared_channel_folder(self):
        pbxproj = read(PBXPROJ)
        lab = _object_block(pbxproj, LAB_TARGET)
        self.assertIsNotNone(lab, "no GestaltXLab target")
        self.assertIn('productType = "com.apple.product-type.application"',
                      lab)
        self.assertIn(KC_GROUP + " /* KernelChannel */", lab)
        self.assertIn(KCLAB_GROUP + " /* KernelLabApp */", lab)
        # The signing stack stays out of the lab graph entirely.
        self.assertNotIn("SigningEngine", lab)
        self.assertNotIn("packageProductDependencies", lab)
        app = _object_block(pbxproj, APP_TARGET)
        self.assertIsNotNone(app)
        self.assertIn(KC_GROUP + " /* KernelChannel */", app)

    def test_lab_shell_and_channel_independence(self):
        entry = read(LAB_APP_DIR / "KernelLabApp.swift")
        self.assertIn("@main", entry)
        self.assertIn("KernelChannelLabView()", entry)
        copy_helper = read(LAB_APP_DIR / "KernelLabCopy.swift")
        self.assertIn("enum LilaCopy", copy_helper)
        self.assertIn("static func localized", copy_helper)
        bridging = read(LAB_APP_DIR / "KernelLab-Bridging-Header.h")
        self.assertIn('#import "KernelBackend.h"', bridging)
        # The channel layer itself never reaches for the signing
        # stack; its only app-side surface is the copy helper.
        # Scan the whole tree (glue layer and vendored sources,
        # Swift and Objective-C alike) for the module name.
        for path in CHANNEL.rglob("*"):
            if path.is_file() and path.suffix in (
                    ".swift", ".m", ".mm", ".h", ".c"):
                self.assertNotIn("SigningEngine", read(path),
                                 str(path.relative_to(CHANNEL)))
        for block in _target_config_blocks(read(PBXPROJ), LAB_TARGET):
            self.assertIn(
                'SWIFT_OBJC_BRIDGING_HEADER = '
                '"KernelLabApp/KernelLab-Bridging-Header.h";', block)
            self.assertIn(".kernellab;", block)
            self.assertNotIn("CODE_SIGN_ENTITLEMENTS", block)


class KernelChannelResourceCollisionTests(unittest.TestCase):
    """Synchronized folders copy resource files into an app
    bundle flattened by basename, so two LICENSE or README files
    anywhere in a synced tree collide at <App>.app/<name> and
    Xcode fails the build with "Multiple commands produce". The
    vendored backend's third-party license/readme files therefore
    stay in the repository (provenance lives in the manifest, the
    Licenses folder and the notices) but are excluded from both
    targets that sync the channel folder — the shipping app and
    the lab app — through per-target exception sets on the
    KernelChannel synchronized group."""

    EXCEPTED = (
        "Vendor/Backend/third_party/README.md",
        "Vendor/Backend/third_party/libgrabkernel2/LICENSE",
        "Vendor/Backend/third_party/partial/LICENSE",
    )

    def _exception_block(self, target_id):
        pbxproj = read(PBXPROJ)
        blocks = re.findall(
            r"isa = PBXFileSystemSynchronizedBuildFileExceptionSet;"
            r"(.*?)target = (\w+)", pbxproj, re.S)
        for body, target in blocks:
            if target == target_id:
                return body
        return None

    def test_colliding_vendored_files_excepted_but_kept(self):
        for target_id in (APP_TARGET, LAB_TARGET):
            block = self._exception_block(target_id)
            self.assertIsNotNone(
                block, f"no exception set for target {target_id}")
            for rel in self.EXCEPTED:
                self.assertIn(rel + ",", block, rel)
                # Exclusion is membership-only: the file itself
                # stays in the repository for provenance.
                self.assertTrue((CHANNEL / rel).is_file(), rel)
        group = _object_block(read(PBXPROJ), KC_GROUP)
        self.assertIsNotNone(group, "no KernelChannel root group")
        self.assertIn("exceptions = (", group)

    def test_no_duplicate_resource_basenames_remain(self):
        # Each target's bundle is the union of every folder it
        # syncs, so the invariant runs per target over the union,
        # with that target's exception set applied to the channel
        # tree paths.
        memberships = (
            (APP_TARGET, ((ROOT / "GestaltX", None),
                          (CHANNEL, APP_TARGET))),
            (LAB_TARGET, ((CHANNEL, LAB_TARGET),
                          (LAB_APP_DIR, None))),
        )
        for target_id, trees in memberships:
            producers = {}
            for tree, exception_target in trees:
                block = ""
                if exception_target is not None:
                    block = self._exception_block(exception_target) or ""
                for path in tree.rglob("*"):
                    if not path.is_file():
                        continue
                    if not (path.name.startswith("LICENSE")
                            or path.name.startswith("README")):
                        continue
                    rel = str(path.relative_to(tree))
                    if rel + "," in block:
                        continue
                    producers.setdefault(path.name, []).append(
                        f"{tree.name}/{rel}")
            for name, rels in producers.items():
                self.assertEqual(
                    len(rels), 1,
                    f"{name} copied more than once into "
                    f"{target_id}: {rels}")


class KernelChannelLabSourceSetTests(unittest.TestCase):
    """The lab target compiles only the channel tree and its own
    shell folder (see KernelChannelLabIsolationTests), so every
    symbol those files name must be defined inside that set, in
    the system frameworks, or in the channel's ObjC backend.
    This broke twice in ways the shipping build cannot see: the
    session's bridge into the app's three-state gate vocabulary
    named types that live only in the app target's gate layer,
    and the shared channel files read the device identity
    through a type the app target defines with its profiler
    stack. These checks pin both repairs and the rule behind
    them, so the next app-only type cannot drift into the
    shared tree unnoticed."""

    def _lab_swift_files(self):
        files = sorted(CHANNEL.rglob("*.swift"))
        files += sorted(LAB_APP_DIR.glob("*.swift"))
        return files

    def test_lab_sources_name_no_app_gate_layer_types(self):
        # The gate layer's vocabulary belongs to the app target:
        # its verdict struct, its state enums and the verdict
        # inputs it adjudicates must never be named from the
        # lab-compiled set.
        for token in ("CapabilityVerdict", "CapabilityGateState",
                      "PrerequisiteAction", "CapabilityGate",
                      "CapabilityContextFingerprint",
                      "HomeTokenStatus", "HomeSigningMethod",
                      "CompatibilityStatus",
                      "FeatureCapabilityAvailability"):
            for path in self._lab_swift_files():
                self.assertNotIn(
                    token, read(path),
                    f"{token} named in {path.relative_to(ROOT)}")

    def test_capability_bridge_lives_with_the_gate_layer(self):
        bridge = read(BRIDGE)
        self.assertIn("extension KernelSession", bridge)
        self.assertIn("func capabilityVerdict() -> CapabilityVerdict",
                      bridge)
        self.assertIn(".available", bridge)
        self.assertIn(".blocked(reason: reason)", bridge)
        self.assertIn(
            ".needsPrerequisite(.enableExperimentalChannel)", bridge)
        self.assertIn("KernelChannelFeature.id", bridge)
        # The shared session carries the gate state only; the
        # bridge itself no longer sits in the channel tree.
        self.assertNotIn("func capabilityVerdict", read(SESSION))

    def test_lab_identity_source_is_defined_inside_the_lab_set(self):
        lab_identity = read(LAB_IDENTITY)
        self.assertIn("struct SystemDeviceIdentitySource",
                      lab_identity)
        for prop in ("var productType", "var osVersion",
                     "var osBuild"):
            self.assertIn(prop, lab_identity)
        # The lab copy is a parallel definition, not a move: the
        # app target keeps its own, with its profiler stack.
        app_side = read(ROOT / "GestaltX" / "LilaIntelligenceCore.swift")
        self.assertIn("struct SystemDeviceIdentitySource", app_side)
        self.assertIn("protocol DeviceIdentitySource", app_side)

    def test_lab_target_does_not_sync_the_app_folder(self):
        lab = _object_block(read(PBXPROJ), LAB_TARGET)
        self.assertIsNotNone(lab, "no GestaltXLab target")
        # 3657C2DB... is the GestaltX folder's synchronized root
        # group: the lab target must never pull the app folder
        # (and with it the whole app layer) into its source set.
        self.assertNotIn("3657C2DB303730E800908AE2", lab)


if __name__ == "__main__":
    unittest.main()


# MARK: - Live-proof layer and facade primitives (2027-01-02)

DEMO_TARGET_M = VENDOR / "RemoteCall" / "demo_target.m"
DEMO_TARGET_H = VENDOR / "RemoteCall" / "demo_target.h"
PRIMITIVES_H = CHANNEL / "KernelPrimitives.h"
PRIMITIVES_M = CHANNEL / "KernelPrimitives.m"
LIVE_PROOF = CHANNEL / "KernelLiveProof.swift"
MANIFEST = VENDOR / "VENDORED-MANIFEST.md"
BACKEND_VENDORED = VENDOR / "Backend" / "VENDORED.md"
LAB_BRIDGING = LAB_APP_DIR / "KernelLab-Bridging-Header.h"


class KernelChannelLiveProofPortTests(unittest.TestCase):
    """The rc_layout live-proof layer, ported into demo_target."""

    def test_kstackptr_is_proven_not_hardcoded(self):
        src = read(DEMO_TARGET_M)
        self.assertIn("RCResolveKstackPtrOffset", src)
        self.assertNotIn("thread_machine_kstackptr = 0x150", src)

    def test_snapshot_scans_present(self):
        src = read(DEMO_TARGET_M)
        self.assertIn("RCSnapPointer", src)
        self.assertIn("threadTRO = 0x3d0", src)
        self.assertIn("threadTRO <= 0x448", src)

    def test_mte_canonicalization_uses_backend_flag(self):
        src = read(DEMO_TARGET_M)
        self.assertIn("KRWTargetHasHardwareMTE", src)
        self.assertIn("RCKernelUsesMTE", src)

    def test_file_offsets_stay_unproven(self):
        header = read(DEMO_TARGET_H)
        body = read(DEMO_TARGET_M)
        self.assertIn("fileOffsetsReady", header)
        self.assertIn("layout.fileOffsetsReady = 0", body)
        self.assertNotIn("fileOffsetsReady = 1", body)

    def test_newer_process_walk_present(self):
        src = read(DEMO_TARGET_M)
        self.assertIn("proc_list_next + 8", src)
        self.assertIn("newer side of the", src)

    def test_slide_scan_is_page_bounded(self):
        src = read(DEMO_TARGET_M)
        self.assertIn("taskPageEnd", src)
        self.assertIn("structuralCandidates", src)

    def test_legacy_offsets_system_not_imported(self):
        # Superseded in the 6.4.13 audit by the kernel diagnosis:
        # a minimal vetted row set (RCVettedRows) was restored as
        # a hint only — exact (machine, build) match, pointed
        # re-check before adoption, unlisted pairs fail closed.
        # The legacy effective-offsets overlay stays out.
        src = read(DEMO_TARGET_M)
        self.assertIn("RCVettedRows", src)
        self.assertIn("RCVettedRowForCurrentTarget", src)
        self.assertNotIn("KRWDuoRemoteCallOffsetsEffective", src)
        self.assertNotIn("ForceLiveOffsets", src)

    def test_facet_target_semantics_retained(self):
        src = read(DEMO_TARGET_M)
        self.assertIn("layout->thread_rop_pid = 0x1d0", src)
        self.assertIn("layout->target = RCDemoTargetDuo", src)

    def test_resolver_wired_into_facade(self):
        backend = read(BACKEND_M)
        self.assertIn("RCDemoResolveTarget", backend)
        self.assertIn("KernelBackendLiveProofPassed", backend)
        self.assertIn("KernelBackendRunLiveProof", backend)

    def test_remote_call_surface_requires_proof(self):
        backend = read(BACKEND_M)
        gate = backend.split("KernelBackendRemoteCallAvailable")[1]
        gate = gate.split("}")[0]
        self.assertIn("gKBLiveProofPassed", gate)

    def test_provenance_recorded(self):
        manifest = read(MANIFEST)
        self.assertIn("rc_layout", manifest)
        self.assertIn("Cyanide-terminus", manifest)
        vendored = read(BACKEND_VENDORED)
        self.assertIn("Live-proof layer upgrade (2027-01-02)", vendored)
        self.assertIn("Deliberately NOT ported", vendored)
        notices = read(NOTICES)
        self.assertIn("20. Cyanide-terminus (bundled code, GPL v3)",
                      notices)
        self.assertIn("https://github.com/kolbicz/Cyanide-terminus",
                      notices)


class KernelChannelPrimitiveTests(unittest.TestCase):
    """The four facade primitives and their shared contract."""

    def test_primitive_files_and_api(self):
        header = read(PRIMITIVES_H)
        for name in (
            "KernelPrimitiveSendMessage",
            "KernelPrimitiveDispatchToMainThread",
            "KernelPrimitiveResolveSymbol",
            "KernelPrimitiveCallFunction",
            "KernelPrimitiveReplaceImplementation",
            "KernelPrimitiveForceReturnsFalse",
            "KernelPrimitiveRestoreImplementation",
            "KernelPrimitiveReadMemory",
            "KernelPrimitiveWriteMemory",
            "KernelIMPChange",
        ):
            self.assertIn(name, header)

    def test_unproven_is_its_own_error(self):
        header = read(PRIMITIVES_H)
        body = read(PRIMITIVES_M)
        self.assertIn("KernelPrimitiveErrorUnproven = 200", header)
        self.assertIn("KPRequireProven", body)
        self.assertIn("KernelBackendLiveProofPassed", body)

    def test_every_entry_point_gates_on_proof(self):
        body = read(PRIMITIVES_M)
        entries = (
            "KernelPrimitiveSendMessage(",
            "KernelPrimitiveDispatchToMainThread(",
            "KernelPrimitiveResolveSymbol(",
            "KernelPrimitiveCallFunction(",
            "KernelPrimitiveCreateString(",
            "KernelPrimitiveCreateIntegerNumber(",
            "KernelPrimitiveCreateArray(",
            "KernelPrimitiveMethodImplementation(",
            "KernelPrimitiveReplaceImplementation(",
            "KernelPrimitiveForceReturnsFalse(",
            "KernelPrimitiveRestoreImplementation(",
            "KernelPrimitiveReadMemory(",
            "KernelPrimitiveWriteMemory(",
        )
        for entry in entries:
            start = body.index(entry)
            segment = body[start:start + 2400]
            self.assertIn("KPRequireProven(error)", segment, entry)

    def test_imp_replacement_verifies_and_records(self):
        body = read(PRIMITIVES_M)
        self.assertIn("method_setImplementation", body)
        self.assertIn("method_getImplementation", body)
        self.assertIn("isProxy", body)
        self.assertIn("originalIMP", body)

    def test_main_thread_dispatch_shape(self):
        body = read(PRIMITIVES_M)
        self.assertIn(
            "performSelectorOnMainThread:withObject:waitUntilDone:",
            body)

    def test_primitives_imported_by_both_targets(self):
        self.assertIn("KernelPrimitives.h", read(BRIDGING))
        self.assertIn("KernelPrimitives.h", read(LAB_BRIDGING))


class KernelChannelAdmissionStateTests(unittest.TestCase):
    """The proof state machine layered over the unchanged gate."""

    def test_state_machine_file_and_outcomes(self):
        src = read(LIVE_PROOF)
        self.assertIn("enum KernelLiveProofOutcome", src)
        self.assertIn("case proven", src)
        self.assertIn("case failed", src)
        self.assertIn("enum KernelProofAnnotation", src)
        self.assertIn("case liveProven", src)
        self.assertIn("case proofFailed", src)
        self.assertIn("case untested", src)

    def test_failure_revokes_promotion(self):
        src = read(LIVE_PROOF)
        self.assertIn("func markFailed", src)
        failed = src.split("func markFailed")[1][:600]
        self.assertIn('"proven": false', failed)
        self.assertIn("kernelChannel.liveProof.", src)

    def test_gate_file_has_no_proof_coupling(self):
        # The gate's verdict semantics are user-fixed: two states,
        # hard condition on the window alone. The proof layer must
        # never leak into it.
        self.assertNotIn("LiveProof", read(GATE))
        self.assertNotIn("liveProof", read(GATE))

    def test_session_folds_proof_outcome(self):
        src = read(SESSION)
        self.assertIn("liveProof", src)
        self.assertIn("refreshLiveProof", src)
        self.assertIn("runLiveProof", src)
        self.assertIn("proofAnnotation", src)
        self.assertIn("KernelLiveProofStore", src)

    def test_lab_view_shows_proof_state(self):
        src = read(LAB_VIEW)
        self.assertIn("liveProofText", src)
        self.assertIn("proofAnnotation", src)
        self.assertIn("runLiveProof", src)
