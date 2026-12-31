"""Free/Full/Aurora OTA variant closed-loop contracts.

Local simulated manifests exercise the release-side identity
script with per-variant channel files (same build, Free and
Full side by side, legacy Aurora for migration), and static
checks pin the Swift client to the same rules: installed
variant from components, per-variant manifest fetch with
legacy fallback, wrong-variant blocking, and per-variant
isolation of sequence, ignored builds, snooze and resume.
"""

import hashlib
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
AURORA = "com.fafa.lilashift.aurora"
VERSION = "5.8.0"
BUILD = 57000010


def load_script(name):
    spec = importlib.util.spec_from_file_location(
        name.replace("-", "_"), ROOT / "scripts" / name)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def manifest(variant, named, sequence=10, channel="stable"):
    digest = hashlib.sha256(f"{named}-{BUILD}".encode()).hexdigest()
    doc = {
        "schemaVersion": 2,
        "sequence": sequence,
        "version": VERSION,
        "buildNumber": BUILD,
        "channel": channel,
        "releaseDate": "2026-12-17T00:00:00Z",
        "minimumIOS": "26.0",
        "minimumSupportedVersion": "5.4.0",
        "downloadURL": (
            "https://github.com/fafa888uk/LilaShift-3.0/releases/download/"
            f"v{VERSION}/LilaShift_{named}_{VERSION}_{BUILD}_unsigned.ipa"),
        "fileSize": 1024,
        "sha256": digest,
        "signature": "fixture",
        "keyID": "ota-2026-01",
        "changelog": {"zh": ["测试"], "en": ["Test"]},
        "rolloutPercentage": 100,
        "revoked": False,
        "resourceManifestURL":
            "https://fafa888uk.github.io/LilaShift-3.0/ota/resources/index.json",
        "bundleIdentifier": AURORA,
        "status": "published",
    }
    if variant is not None:
        doc["variant"] = variant
    return doc


def history_entry(variant, named):
    doc = manifest(variant, named)
    return {key: doc[key] for key in (
        "version", "buildNumber", "channel", "releaseDate",
        "downloadURL", "fileSize", "sha256", "changelog")
        } | ({"variant": variant} if variant else {})


class VariantManifestTreeTests(unittest.TestCase):
    """Simulated OTA tree: legacy + Free + Full of one build."""

    def setUp(self):
        self.identity = load_script("check-aurora-ota-identity.py")
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        (self.root / "channels").mkdir()
        (self.root / "history").mkdir()

    def tearDown(self):
        self.tmp.cleanup()

    def write(self, channels, history):
        for name, doc in channels.items():
            (self.root / "channels" / name).write_text(
                json.dumps(doc), encoding="utf-8")
        (self.root / "history" / "releases.json").write_text(
            json.dumps({"schemaVersion": 1, "releases": history}),
            encoding="utf-8")

    def test_same_build_free_full_and_legacy_coexist(self):
        self.write(
            {
                "stable.json": manifest(None, "Aurora", sequence=9),
                "stable-free.json": manifest("free", "Free"),
                "stable-full.json": manifest("full", "Full"),
            },
            [history_entry("free", "Free"), history_entry("full", "Full")],
        )
        identities = self.identity.published_builds(self.root)
        self.assertEqual(
            sorted(variant for _, variant in identities),
            ["aurora", "free", "full"])
        # Same build, different variants: distinct artifacts.
        digests = {identity[1] for identity in identities.values()}
        self.assertEqual(len(digests), 3)

    def test_variant_file_carrying_wrong_variant_rejected(self):
        self.write(
            {"stable-free.json": manifest("full", "Full")},
            [],
        )
        with self.assertRaises(ValueError):
            self.identity.published_builds(self.root)

    def test_variant_field_disagreeing_with_filename_rejected(self):
        self.write(
            {"stable-free.json": manifest("free", "Full")},
            [],
        )
        with self.assertRaises(ValueError):
            self.identity.published_builds(self.root)

    def test_same_variant_conflicting_artifact_rejected(self):
        conflicting = history_entry("free", "Free")
        conflicting["sha256"] = "0" * 64
        self.write(
            {"stable-free.json": manifest("free", "Free")},
            [conflicting],
        )
        with self.assertRaises(ValueError):
            self.identity.published_builds(self.root)

    def test_aurora_filename_may_carry_explicit_variant(self):
        self.write(
            {"stable-free.json": manifest("free", "Aurora")},
            [],
        )
        identities = self.identity.published_builds(self.root)
        self.assertIn((BUILD, "free"), identities)


class SwiftVariantContractTests(unittest.TestCase):
    """Pin the client rules the simulated manifests rely on."""

    def read(self, path):
        return (ROOT / path).read_text(encoding="utf-8")

    def test_installed_variant_from_components_fail_closed(self):
        models = self.read("LilaShift/OTA/OTAModels.swift")
        self.assertIn("static func installed(componentIDs:", models)
        self.assertIn('aurora + ".ShareExtension"', models)
        self.assertIn('aurora + ".PacketTunnel"', models)
        center = self.read("LilaShift/OTA/OTAUpdateCenter.swift")
        self.assertIn("com.apple.networkextension.packet-tunnel", center)
        self.assertNotIn("releaseBundleIdentifier else { return nil }", center)
        self.assertIn("guard let installed = installedVariant else", center)

    def test_client_fetches_per_variant_with_legacy_fallback(self):
        client = self.read("LilaShift/OTA/OTAClient.swift")
        self.assertIn("installedVariant: OTAPackageVariant", client)
        self.assertIn("catch OTAError.httpStatus(404)", client)
        self.assertIn("resolvedForInstalled(installedVariant)", client)
        self.assertIn("OTAError.variantMismatch", client)
        self.assertIn(".channelVariant(channel, installedVariant)", client)
        models = self.read("LilaShift/OTA/OTAModels.swift")
        self.assertIn('aurora/channels/\\(channel.rawValue)-\\(variant.rawValue).json',
                      models)
        # Legacy Aurora migrates to Full only, never to Free.
        self.assertIn("self == installed || (self == .aurora && installed == .full)",
                      models)

    def test_canonical_excludes_variant_binds_download_url(self):
        models = self.read("LilaShift/OTA/OTAModels.swift")
        self.assertIn("copy.variant = nil", models)
        self.assertIn("isConsistent(explicit: variant, named: named.variant)",
                      models)

    def test_state_isolation_per_variant(self):
        store = self.read("LilaShift/OTA/OTAStore.swift")
        self.assertIn('"ota.ignoredBuilds.v3."', store)
        self.assertIn("case channelVariant(OTAChannel, OTAPackageVariant)", store)
        prompt = self.read("LilaShift/OTA/OTAUpdatePrompt.swift")
        self.assertIn('return base + ".free"', prompt)
        downloader = self.read("LilaShift/OTA/OTADownloader.swift")
        self.assertIn('(variant == .free ? ".free" : "")', downloader)
        self.assertIn('(variant == .free ? "-free" : "")', downloader)
        # Full keeps the historical background session identifier.
        self.assertIn(
            'static let backgroundSessionIdentifier = "com.fafa.lilashift.aurora.ota.download"',
            downloader)

    def test_package_bytes_variant_final_check(self):
        downloader = self.read("LilaShift/OTA/OTADownloader.swift")
        self.assertIn("OTAPackageVariant.installed(componentIDs: componentIDs)",
                      downloader)
        self.assertIn("manifest.effectiveVariant.accepts(installed: packageVariant)",
                      downloader)

    def test_classifier_has_no_legacy_case(self):
        # The handoff/download classifier fails closed on the
        # legacy (pre-Widgets) shapes by design (5090a872: the
        # component-set rules were synced to SigningPolicy and
        # legacy combinations stay fail-closed). Legacy shapes
        # are only recognised by SigningPolicy.variant for
        # renewing/inspecting already-signed installed copies.
        models = self.read("LilaShift/OTA/OTAModels.swift")
        self.assertNotIn('case [aurora, aurora + ".ShareExtension"]:', models)
        self.assertNotIn(
            'case [aurora, aurora + ".ShareExtension", aurora + ".PacketTunnel"]:',
            models)

    def test_history_and_revoked_isolation(self):
        models = self.read("LilaShift/OTA/OTAModels.swift")
        self.assertIn("func entries(for channel: OTAChannel,", models)
        self.assertIn("func applies(to manifest: OTAReleaseManifest) -> Bool",
                      models)
        self.assertIn(
            'var id: String { "\\(version)+\\(buildNumber)+\\(effectiveVariant.rawValue)" }',
            models)


class HandoffFixtureContractTests(unittest.TestCase):
    """Pin the OTA handoff fixtures to the current package shapes.

    Build #134 failed three OTAUpdateHandoffTests: the audit
    line's handoff suite was written against the legacy shapes
    (no Widgets component) while the integration line's
    OTAPackageVariant.installed fails closed on them, and the
    assembly merge combined both sides. The classifier is the
    governing rule (it guards newly downloaded packages); the
    fixtures must describe current shapes. These pins keep the
    two sides from drifting apart again.
    """

    def read(self, path):
        return (ROOT / path).read_text(encoding="utf-8")

    def test_self_ipa_fixture_carries_widgets(self):
        tests = self.read("tests/OTAUpdateCenterTests.swift")
        self.assertIn("PlugIns/LilaShiftWidgets.appex/Info.plist", tests)
        self.assertIn('"CFBundleIdentifier": main + ".Widgets"', tests)
        self.assertIn("PlugIns/LilaShiftWidgets.appex/LilaShiftWidgets", tests)

    def test_handoff_variant_expectations_current_shapes(self):
        tests = self.read("tests/OTAUpdateCenterTests.swift")
        start = tests.index("func testHandoffVariantFromComponentSets")
        end = tests.index("// MARK: 签发时机", start)
        body = tests[start:end]
        # Current shapes classify as free / full.
        self.assertIn('main + ".Widgets"]), .free)', body)
        self.assertIn('main + ".PacketTunnel"]), .full)', body)
        # Legacy shapes stay fail-closed at the handoff gate.
        self.assertIn('componentIDs: [main, main + ".ShareExtension"]))', body)
        self.assertIn(
            'componentIDs: [main, main + ".ShareExtension", main + ".PacketTunnel"]))',
            body)
        # The stale positive legacy expectations must not return.
        self.assertNotIn(
            'componentIDs: [main, main + ".ShareExtension"]), .free)', body)
        self.assertNotIn(
            '[main, main + ".ShareExtension", main + ".PacketTunnel"]), .full)',
            body)

    def test_handoff_negative_expectations_unchanged(self):
        # The fix must not weaken the gate: a wrong-variant
        # credential is still rejected as variantMismatch and a
        # missing signing material as missingMaterial.
        tests = self.read("tests/OTAUpdateCenterTests.swift")
        self.assertIn("OTAUpdateHandoffError, .variantMismatch)", tests)
        self.assertIn("OTAUpdateHandoffError, .missingMaterial)", tests)


if __name__ == "__main__":
    unittest.main()
