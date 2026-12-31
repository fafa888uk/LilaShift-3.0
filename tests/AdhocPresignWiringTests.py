"""Ad-hoc pre-signed Full variant wiring contracts (58000064).

The Full primary package is the ad-hoc pre-signed re-signing
carrier produced by package-adhoc-variant.sh from the unsigned
Full package; these checks pin the build script's dual-variant
section, the packaging script's entitlement set and the verifier's
core assertions so the primary output cannot silently fall back
to the bare unsigned package.
"""

import json
import runpy
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(relative):
    return (ROOT / relative).read_text(encoding="utf-8")


class AdhocManifestTests(unittest.TestCase):
    def setUp(self):
        self.verifier = runpy.run_path(str(ROOT / "scripts/verify-adhoc-ipa.py"))
        self.source = "a" * 40
        identity = json.loads(read("Configuration/AuroraCandidate.json"))
        self.version, self.build = identity["version"], identity["build"]
        self.manifest = dict(app="LilaShift", variant="full", marketing_version=self.version,
                             build=self.build, source_commit=self.source)

    def verify(self, manifest):
        self.verifier["verify_manifest_identity"](manifest, self.version, self.build, self.source)

    def test_valid_identity(self):
        self.verify(self.manifest)

    def test_rejects_mixed_build_inputs(self):
        for field, bad in (("app", "Other"), ("variant", "free"),
                           ("marketing_version", "1" + self.version),
                           ("build", str(int(self.build) + 1)),
                           ("source_commit", "b" * 40), ("source_commit", "a" * 7)):
            with self.subTest(field=field, value=bad), self.assertRaisesRegex(SystemExit, field):
                self.verify(dict(self.manifest, **{field: bad}))

    def test_missing_source_and_non_object_fail_closed(self):
        for bad in (dict(self.manifest, source_commit=None), [], None):
            with self.subTest(value=bad), self.assertRaises(SystemExit):
                self.verify(bad)

    def test_source_never_ignored_without_manifest(self):
        with self.assertRaisesRegex(SystemExit, "--source requires --manifest"):
            self.verifier["inspect"](Path("unused"), self.version, self.build,
                                     expected_source=self.source)

    def test_build_wires_expected_source_at_final_check(self):
        final = read(".github/scripts/build-ipa.sh").split("scripts/verify-adhoc-ipa.py", 1)[1]
        self.assertIn('--source "$source_commit"', final)
        self.assertIn('--manifest "$manifest"', final)
        early = read(".github/scripts/package-adhoc-variant.sh").split("python3 scripts/verify-adhoc-ipa.py", 1)[1]
        self.assertNotIn("--source", early)


class AdhocPresignWiringTests(unittest.TestCase):
    def test_full_primary_output_switches_to_adhoc_resign(self):
        script = read(".github/scripts/build-ipa.sh")
        self.assertIn("package-unsigned-variant.sh", script)
        self.assertIn("package-adhoc-variant.sh", script)
        self.assertIn("LilaShift_Full_${version}_${build}_resign.ipa", script)
        self.assertIn('"signature": "ad-hoc"', script)
        self.assertIn('"packet_tunnel_included": True', script)
        self.assertIn("verify-adhoc-ipa.py", script)
        # The ad-hoc step is gated on the full variant only.
        adhoc_at = script.index("package-adhoc-variant.sh")
        gate_at = script.rindex('[[ "$variant" == full ]]', 0, adhoc_at)
        self.assertLess(gate_at, adhoc_at)

    def test_adhoc_packaging_script_signs_with_project_entitlements(self):
        script = read(".github/scripts/package-adhoc-variant.sh")
        for entitlements in (
            "GestaltX/GestaltX.entitlements",
            "ShareExtension/GestaltXShare.entitlements",
            "NetworkHubPacketTunnel/PacketTunnel.entitlements",
        ):
            self.assertIn(entitlements, script)
        self.assertIn("codesign -f -s -", script)
        self.assertIn("scripts/verify-adhoc-ipa.py", script)
        self.assertIn("_resign.ipa", script)

    def test_adhoc_verifier_reads_back_embedded_entitlements(self):
        verifier = read("scripts/verify-adhoc-ipa.py")
        self.assertIn("Signature=adhoc", verifier)
        self.assertIn("TeamIdentifier=not set", verifier)
        self.assertIn("systemgroup.com.apple.mobilegestaltcache", verifier)
        self.assertIn("com.apple.security.exception.mach-lookup.global-name", verifier)
        self.assertIn("com.apple.siri.VoiceShortcuts.xpc", verifier)
        self.assertIn("com.apple.siriactionsd.xpc", verifier)
        self.assertIn("packet-tunnel-provider", verifier)
        self.assertIn("com.apple.developer.healthkit", verifier)

    def test_adhoc_verifier_pins_known_third_party_bundles(self):
        # The Full package also carries the SigningEngine package's
        # OpenSSL XCFramework and ZIPFoundation's resource bundle
        # inside GestaltX.app. Their IDs are pinned as known extras:
        # the bundle-set check stays exact, so an unknown bundle —
        # or one of the known ones disappearing — still fails, and
        # the version/build comparison covers only the project's
        # own three bundles.
        verifier = read("scripts/verify-adhoc-ipa.py")
        self.assertIn("com.github.krzyzanowskim.OpenSSL", verifier)
        self.assertIn("zipfoundation.ZIPFoundation.resources", verifier)
        self.assertIn("KNOWN_EXTRA_IDS", verifier)
        self.assertIn("Unexpected bundle set", verifier)

    def test_unsigned_line_untouched(self):
        unsigned = read(".github/scripts/package-unsigned-variant.sh")
        self.assertIn("verify-aurora-unsigned.py", unsigned)
        self.assertNotIn("package-adhoc-variant", unsigned)

    def test_adhoc_verifier_ignores_payload_directory_entry(self):
        # Regression pin (GitHub run 51125559184): the IPA zip
        # contains a bare "Payload/" directory entry; counting it
        # as an app made the verifier report a second app and fail
        # a correctly packaged IPA. The app set must only include
        # real .app bundle entries below Payload/.
        verifier = read("scripts/verify-adhoc-ipa.py")
        self.assertIn('p.split("/")[1].endswith(".app")', verifier)
        self.assertIn('len(p.split("/")) > 2', verifier)


if __name__ == "__main__":
    unittest.main()
