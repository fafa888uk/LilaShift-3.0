"""Free/Full dual-variant packaging and signing-policy contracts.

Synthetic unsigned IPAs exercise verify-aurora-unsigned.py
for both variants; static checks pin the entitlement files,
the packaging script and the Codemagic workflow to the same
component sets the Swift SigningPolicy uses.
"""

import importlib.util
import json
import plistlib
import re
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUNDLE = "com.fafa.lilashift.aurora"
VERSION = "5.7.0"
BUILD = "57000009"


def load_script(name):
    spec = importlib.util.spec_from_file_location(
        name.replace("-", "_"), ROOT / "scripts" / name)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def make_ipa(path, plugins):
    """plugins: list of (appex name, bundle id, extension point)."""
    def info(bundle_id, executable, point=None):
        values = {
            "CFBundleIdentifier": bundle_id,
            "CFBundleShortVersionString": VERSION,
            "CFBundleVersion": BUILD,
            "CFBundleSupportedPlatforms": ["iPhoneOS"],
            "CFBundleExecutable": executable,
        }
        if point:
            values["NSExtension"] = {"NSExtensionPointIdentifier": point}
        return plistlib.dumps(values)

    with zipfile.ZipFile(path, "w") as archive:
        archive.writestr("Payload/GestaltX.app/Info.plist", info(BUNDLE, "GestaltX"))
        archive.writestr("Payload/GestaltX.app/GestaltX", b"\xcf\xfa\xed\xfe")
        for name, bundle_id, point in plugins:
            executable = name.removesuffix(".appex")
            archive.writestr(
                f"Payload/GestaltX.app/PlugIns/{name}/Info.plist",
                info(bundle_id, executable, point))
            archive.writestr(
                f"Payload/GestaltX.app/PlugIns/{name}/{executable}",
                b"\xcf\xfa\xed\xfe")


SHARE = ("GestaltXShare.appex", BUNDLE + ".ShareExtension",
         "com.apple.share-services")
TUNNEL = ("LilaShiftPacketTunnel.appex", BUNDLE + ".PacketTunnel",
          "com.apple.networkextension.packet-tunnel")


class UnsignedVariantTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.verifier = load_script("verify-aurora-unsigned.py")

    def inspect(self, name, plugins, variant):
        with tempfile.TemporaryDirectory() as tmp:
            ipa = Path(tmp) / name
            make_ipa(ipa, plugins)
            return self.verifier.inspect(ipa, VERSION, BUILD, "0" * 40, variant)

    def test_free_package_share_only(self):
        result = self.inspect(
            f"LilaShift_Free_{VERSION}_{BUILD}_unsigned.ipa", [SHARE], "free")
        self.assertEqual(result["variant"], "free")
        self.assertEqual([e["bundleID"] for e in result["extensions"]],
                         [BUNDLE + ".ShareExtension"])

    def test_free_package_rejects_tunnel(self):
        with self.assertRaises(ValueError):
            self.inspect(f"LilaShift_Free_{VERSION}_{BUILD}_unsigned.ipa",
                         [SHARE, TUNNEL], "free")

    def test_full_package_requires_tunnel(self):
        result = self.inspect(
            f"LilaShift_Full_{VERSION}_{BUILD}_unsigned.ipa",
            [SHARE, TUNNEL], "full")
        self.assertEqual(result["variant"], "full")
        self.assertEqual(len(result["extensions"]), 2)
        with self.assertRaises(ValueError):
            self.inspect(f"LilaShift_Full_{VERSION}_{BUILD}_unsigned.ipa",
                         [SHARE], "full")

    def test_legacy_name_still_full_only(self):
        result = self.inspect(
            f"LilaShift_Aurora_{VERSION}_{BUILD}_unsigned.ipa",
            [SHARE, TUNNEL], "full")
        self.assertEqual(result["variant"], "full")
        with self.assertRaises(ValueError):
            self.inspect(f"LilaShift_Aurora_{VERSION}_{BUILD}_unsigned.ipa",
                         [SHARE], "free")

    def test_variant_filename_mismatch_rejected(self):
        with self.assertRaises(ValueError):
            self.inspect(f"LilaShift_Free_{VERSION}_{BUILD}_unsigned.ipa",
                         [SHARE, TUNNEL], "full")


class EntitlementVariantTests(unittest.TestCase):
    def load(self, relative):
        return plistlib.loads((ROOT / relative).read_bytes())

    def test_free_main_entitlements_have_no_network_extension(self):
        free = self.load("GestaltX/GestaltXFree.entitlements")
        self.assertNotIn("com.apple.developer.networking.networkextension", free)
        self.assertIn("group." + BUNDLE,
                      free["com.apple.security.application-groups"])

    def test_full_entitlements_keep_tunnel(self):
        main = self.load("GestaltX/GestaltX.entitlements")
        tunnel = self.load("NetworkHubPacketTunnel/PacketTunnel.entitlements")
        for values in (main, tunnel):
            self.assertEqual(
                values["com.apple.developer.networking.networkextension"],
                ["packet-tunnel-provider"])
        share = self.load("ShareExtension/GestaltXShare.entitlements")
        self.assertNotIn("com.apple.developer.networking.networkextension", share)


class PackagingContractTests(unittest.TestCase):
    def read(self, relative):
        return (ROOT / relative).read_text(encoding="utf-8")

    def test_package_script_reads_candidate_and_verifies_variant(self):
        script = self.read(".github/scripts/package-unsigned-variant.sh")
        self.assertIn("Configuration/AuroraCandidate.json", script)
        self.assertIn('rm -rf "$app/PlugIns/LilaShiftPacketTunnel.appex"', script)
        self.assertIn('--variant "$variant"', script)
        self.assertIn("LilaShift_${label}_${version}_${build}_unsigned.ipa", script)

    def test_codemagic_packages_both_variants_without_hardcoded_build(self):
        codemagic = self.read("codemagic.yaml")
        unsigned = codemagic.split("lilashift-unsigned:", 1)[1]
        self.assertIn("package-unsigned-variant.sh free", unsigned)
        self.assertIn("package-unsigned-variant.sh full", unsigned)
        self.assertIn("AuroraCandidate.json", unsigned)
        self.assertNotIn("AURORA_BUILD:", unsigned)
        self.assertNotIn("build-network-hub-tunnel.sh || true", unsigned)

    def test_candidate_matches_project(self):
        candidate = json.loads(
            (ROOT / "Configuration/AuroraCandidate.json").read_text(encoding="utf-8"))
        self.assertEqual((candidate["version"], candidate["build"]),
                         (VERSION, BUILD))

    def test_swift_policy_component_sets(self):
        policy = self.read("SigningEngine/Sources/SigningEngine/SigningEngine.swift")
        self.assertIn("enum BuildVariant", policy)
        self.assertIn("variant == .full ? [aurora, shareID, tunnelID] : [aurora, shareID]",
                      policy)
        worker = self.read("GestaltX/Signing/SigningWorker.swift")
        self.assertNotIn("bundleIDs: SigningPolicy.requiredIDs.sorted()", worker)
        apple = self.read("SigningEngine/Sources/SigningEngine/AppleIDSigning.swift")
        self.assertNotIn("first(where: \\.isFree)", apple)
        self.assertIn("AppleTeamSelection.select", apple)


class SwiftSourceContractTests(unittest.TestCase):
    def test_no_duplicate_optional_binding(self):
        # `if let x = try? f(), let x` rebinds x in one
        # condition and does not compile; flatten the double
        # optional from try? on an optional-returning call
        # with `?? nil` instead. Scan every Swift source so
        # the pattern cannot creep back in a new file.
        pattern = re.compile(
            r"\b(?:if|guard|while)\s+let\s+(\w+)\s*=[^\n{]*?,\s*\n?\s*let\s+\1\b")
        offenders = []
        for path in ROOT.rglob("*.swift"):
            if ".git" in path.parts:
                continue
            for match in pattern.finditer(path.read_text(encoding="utf-8", errors="ignore")):
                offenders.append(str(path.relative_to(ROOT)))
        self.assertEqual(offenders, [])


if __name__ == "__main__":
    unittest.main()
