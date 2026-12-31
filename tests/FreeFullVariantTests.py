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


def load_script(name):
    spec = importlib.util.spec_from_file_location(
        name.replace("-", "_"), ROOT / "scripts" / name)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


# Test packages follow the actual Xcode targets; the independent
# candidate and packaging checks below must agree with those targets.
VERSION, _project_build = load_script("check-aurora-ota-identity.py").project_identity()
BUILD = str(_project_build)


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
WIDGETS = ("LilaShiftWidgets.appex", BUNDLE + ".Widgets",
           "com.apple.widgetkit-extension")


class UnsignedVariantTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.verifier = load_script("verify-aurora-unsigned.py")

    def inspect(self, name, plugins, variant):
        with tempfile.TemporaryDirectory() as tmp:
            ipa = Path(tmp) / name
            make_ipa(ipa, plugins)
            return self.verifier.inspect(ipa, VERSION, BUILD, "0" * 40, variant)

    def test_free_package_share_and_widgets_only(self):
        result = self.inspect(
            f"LilaShift_Free_{VERSION}_{BUILD}_unsigned.ipa",
            [SHARE, WIDGETS], "free")
        self.assertEqual(result["variant"], "free")
        self.assertEqual([e["bundleID"] for e in result["extensions"]],
                         [BUNDLE + ".ShareExtension", BUNDLE + ".Widgets"])

    def test_free_package_rejects_tunnel(self):
        with self.assertRaises(ValueError):
            self.inspect(f"LilaShift_Free_{VERSION}_{BUILD}_unsigned.ipa",
                         [SHARE, WIDGETS, TUNNEL], "free")

    def test_free_package_requires_widgets(self):
        with self.assertRaises(ValueError):
            self.inspect(f"LilaShift_Free_{VERSION}_{BUILD}_unsigned.ipa",
                         [SHARE], "free")

    def test_full_package_requires_tunnel(self):
        result = self.inspect(
            f"LilaShift_Full_{VERSION}_{BUILD}_unsigned.ipa",
            [SHARE, WIDGETS, TUNNEL], "full")
        self.assertEqual(result["variant"], "full")
        self.assertEqual(len(result["extensions"]), 3)
        with self.assertRaises(ValueError):
            self.inspect(f"LilaShift_Full_{VERSION}_{BUILD}_unsigned.ipa",
                         [SHARE, WIDGETS], "full")

    def test_legacy_name_still_full_only(self):
        result = self.inspect(
            f"LilaShift_Aurora_{VERSION}_{BUILD}_unsigned.ipa",
            [SHARE, WIDGETS, TUNNEL], "full")
        self.assertEqual(result["variant"], "full")
        with self.assertRaises(ValueError):
            self.inspect(f"LilaShift_Aurora_{VERSION}_{BUILD}_unsigned.ipa",
                         [SHARE, WIDGETS], "free")

    def test_variant_filename_mismatch_rejected(self):
        with self.assertRaises(ValueError):
            self.inspect(f"LilaShift_Free_{VERSION}_{BUILD}_unsigned.ipa",
                         [SHARE, WIDGETS, TUNNEL], "full")


class EntitlementVariantTests(unittest.TestCase):
    def load(self, relative):
        return plistlib.loads((ROOT / relative).read_bytes())

    def test_free_main_entitlements_have_no_network_extension(self):
        free = self.load("LilaShift/GestaltXFree.entitlements")
        self.assertNotIn("com.apple.developer.networking.networkextension", free)
        self.assertIn("group." + BUNDLE,
                      free["com.apple.security.application-groups"])

    def test_full_entitlements_keep_tunnel(self):
        main = self.load("LilaShift/GestaltX.entitlements")
        tunnel = self.load("NetworkHubPacketTunnel/PacketTunnel.entitlements")
        for values in (main, tunnel):
            self.assertEqual(
                values["com.apple.developer.networking.networkextension"],
                ["packet-tunnel-provider"])
        share = self.load("ShareExtension/GestaltXShare.entitlements")
        self.assertNotIn("com.apple.developer.networking.networkextension", share)

    def test_healthkit_declared_in_both_variants(self):
        # 健康中心 (phase2-health-watch): both packages declare
        # HealthKit + background delivery; whether it takes effect
        # depends on the signing certificate, which the page
        # detects and labels. The restricted health-records access
        # is deliberately not declared (no clinical-record reads).
        for relative in ("LilaShift/GestaltX.entitlements",
                         "LilaShift/GestaltXFree.entitlements"):
            values = self.load(relative)
            self.assertIs(values["com.apple.developer.healthkit"], True)
            self.assertIs(
                values["com.apple.developer.healthkit.background-delivery"],
                True)
            self.assertNotIn("com.apple.developer.healthkit.access", values)
        info = plistlib.loads(
            (ROOT / "Configuration/App-Info.plist").read_bytes())
        self.assertIn("NSHealthShareUsageDescription", info)
        # Read-only: no write usage description is declared.
        self.assertNotIn("NSHealthUpdateUsageDescription", info)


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
        self.assertIn("variant == .full ? [aurora, shareID, widgetsID, tunnelID] : [aurora, shareID, widgetsID]",
                      policy)
        worker = self.read("LilaShift/Signing/SigningWorker.swift")
        self.assertNotIn("bundleIDs: SigningPolicy.requiredIDs.sorted()", worker)
        apple = self.read("SigningEngine/Sources/SigningEngine/AppleIDSigning.swift")
        self.assertNotIn("first(where: \\.isFree)", apple)
        self.assertIn("AppleTeamSelection.select", apple)


class DualPackageScriptTests(unittest.TestCase):
    """Free/Full records coexist; neither overwrites the other."""

    def ledger_record(self, variant, build=57000009, digest="a" * 64, **over):
        bundles = [{"id": BUNDLE, "version": VERSION, "build": str(build)},
                   {"id": BUNDLE + ".ShareExtension", "version": VERSION,
                    "build": str(build)},
                   {"id": BUNDLE + ".Widgets", "version": VERSION,
                    "build": str(build)}]
        if variant == "full":
            bundles.append({"id": BUNDLE + ".PacketTunnel", "version": VERSION,
                            "build": str(build)})
        record = {
            "version": VERSION, "build": build, "source": "b" * 40,
            "run": 1, "job": 2, "artifact": 3, "bundles": bundles,
            "bytes": 100, "name": f"LilaShift_{variant.title()}_{VERSION}_{build}_unsigned.ipa",
            "sha256": digest, "zipBytes": 90, "zipSha256": "c" * 64,
            "releaseTag": None, "asset": None,
        }
        record.update(over)
        return record

    def write_ledger(self, directory, records):
        path = Path(directory) / "ledger.json"
        path.write_text(json.dumps({"schema": 1, "records": records}),
                        encoding="utf-8")
        return path

    def test_ledger_accepts_free_and_full_of_one_build(self):
        identity = load_script("check-aurora-ota-identity.py")
        with tempfile.TemporaryDirectory() as tmp:
            ledger = self.write_ledger(tmp, [
                self.ledger_record("free"),
                self.ledger_record("full", digest="d" * 64, run=4, job=5,
                                   artifact=6, zipSha256="e" * 64),
            ])
            index = identity.reservation_index(ledger)
            self.assertEqual([r["variant"] for r in index[57000009]],
                             ["free", "full"])
            # Same variant twice is still a collision.
            ledger = self.write_ledger(tmp, [
                self.ledger_record("free"),
                self.ledger_record("free", digest="d" * 64, run=4, job=5,
                                   artifact=6, zipSha256="e" * 64),
            ])
            with self.assertRaises(ValueError):
                identity.reservation_index(ledger)
            # A Free record embedding the tunnel is rejected.
            bad = self.ledger_record("free")
            bad["bundles"].append({"id": BUNDLE + ".PacketTunnel",
                                   "version": VERSION, "build": BUILD})
            with self.assertRaises(ValueError):
                identity.reservation_index(self.write_ledger(tmp, [bad]))

    def test_release_only_record_and_dual_completion(self):
        identity = load_script("check-aurora-ota-identity.py")
        with tempfile.TemporaryDirectory() as tmp:
            # Release-only: no CI fields, but tag + asset named.
            free = self.ledger_record(
                "free", run=None, job=None, artifact=None, zipBytes=None,
                zipSha256=None, releaseTag="v5.7.0-beta.57000009", asset=42)
            ledger = self.write_ledger(tmp, [free])
            self.assertEqual(
                identity.reservation_index(ledger)[57000009][0]["variant"],
                "free")
            # Packaging the sibling Full of the same build is
            # allowed; rebuilding Free or going older is not.
            identity.check(identity.ROOT, VERSION, 57000009,
                           ledger=ledger, variant="full")
            with self.assertRaises(ValueError):
                identity.check(identity.ROOT, VERSION, 57000009,
                               ledger=ledger, variant="free")
            with self.assertRaises(ValueError):
                identity.check(identity.ROOT, VERSION, 57000009, ledger=ledger)

    def test_sync_history_keeps_both_variants(self):
        sync = load_script("sync-aurora-public.py")
        base = json.loads((ROOT / sync.CHANNEL).read_text(encoding="utf-8"))

        def doc(variant, digest):
            name = f"LilaShift_{variant.title()}_{VERSION}_{BUILD}_unsigned.ipa"
            return dict(base, version=VERSION, buildNumber=int(BUILD),
                        sha256=digest, fileSize=123,
                        downloadURL=f"{sync.BASE}/v{VERSION}/{name}")

        history = sync.history({"releases": []}, doc("free", "a" * 64))
        history = sync.history(history, doc("full", "b" * 64))
        self.assertEqual(len(history["releases"]), 2)
        # Identical re-sync is a no-op, not a replacement.
        self.assertEqual(sync.history(history, doc("free", "a" * 64)), history)
        with self.assertRaises(ValueError):
            sync.history(history, doc("free", "c" * 64))
        # Legacy Aurora stable name still validates.
        legacy = dict(doc("full", "d" * 64), downloadURL=sync.BASE +
                      f"/v{VERSION}/LilaShift_Aurora_{VERSION}_{BUILD}_unsigned.ipa")
        self.assertEqual(sync.variant(legacy), "aurora")

    def recorded_pair(self, directory):
        source = "a" * 40
        verifier = load_script("verify-aurora-unsigned.py")
        for variant, plugins in [("free", [SHARE, WIDGETS]),
                                 ("full", [SHARE, WIDGETS, TUNNEL])]:
            ipa = directory / f"LilaShift_{variant.title()}_{VERSION}_{BUILD}_unsigned.ipa"
            make_ipa(ipa, plugins)
            verifier.write_record(ipa, verifier.inspect(ipa, VERSION, BUILD, source, variant))
        return source, "https://ci.example.test/builds/123"

    def test_build_index_pins_exact_artifacts_and_does_not_overwrite(self):
        index = load_script("build-source-index.py")
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            sha, run = self.recorded_pair(directory)
            out = index.write_index(directory, sha, run)
            self.assertEqual(out.name, f"BUILD-INFO-{BUILD}.json")
            data = json.loads(out.read_text(encoding="utf-8"))
            self.assertEqual(data["status"], "candidate")
            self.assertEqual(data["source_commit"], sha)
            self.assertTrue(data["source_url"].endswith("/tree/" + sha))
            self.assertEqual(data["ci_run"], run)
            self.assertEqual([a["variant"] for a in data["artifacts"]], ["full", "free"])
            for artifact in data["artifacts"]:
                self.assertEqual(artifact["sizeBytes"], (directory / artifact["file"]).stat().st_size)
                self.assertEqual(len(artifact["sha256"]), 64)
            self.assertEqual(index.write_index(directory, sha, run), out)
            with self.assertRaises(ValueError):
                index.write_index(directory, sha, run, "recommended")
            self.assertEqual(json.loads(out.read_text(encoding="utf-8")), data)

    def test_build_index_rejects_incomplete_or_mixed_evidence(self):
        index = load_script("build-source-index.py")
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            sha, run = self.recorded_pair(directory)
            for source in ["v5.8.0", "0" * 40, "b" * 40]:
                with self.assertRaises(ValueError):
                    index.collect(directory, source, run)
            with self.assertRaises(ValueError):
                index.collect(directory, sha, "")
            path = directory / "build-manifest-full.json"
            original = json.loads(path.read_text(encoding="utf-8"))
            for change in [dict(sourceCommit="b" * 40), dict(sizeBytes=1),
                           dict(variant="free"), dict(build="58000050")]:
                path.write_text(json.dumps(dict(original, **change)), encoding="utf-8")
                with self.assertRaises(ValueError):
                    index.collect(directory, sha, run)
            path.write_text(json.dumps(original), encoding="utf-8")
            sums = directory / "SHA256SUMS"
            sums.write_text(sums.read_text(encoding="utf-8").splitlines()[0] + "\n", encoding="utf-8")
            with self.assertRaises(ValueError):
                index.write_index(directory, sha, run)
            self.assertFalse(list(directory.glob("BUILD-INFO-*.json")))

    def test_unsigned_records_do_not_overwrite_sibling(self):
        verifier = load_script("verify-aurora-unsigned.py")
        with tempfile.TemporaryDirectory() as tmp:
            free = Path(tmp) / f"LilaShift_Free_{VERSION}_{BUILD}_unsigned.ipa"
            full = Path(tmp) / f"LilaShift_Full_{VERSION}_{BUILD}_unsigned.ipa"
            make_ipa(free, [SHARE, WIDGETS])
            make_ipa(full, [SHARE, WIDGETS, TUNNEL])
            results = {}
            for ipa, variant in ((free, "free"), (full, "full")):
                results[variant] = verifier.inspect(
                    ipa, VERSION, BUILD, "0" * 40, variant)
                verifier.write_record(ipa, results[variant])
            # Both manifests survive side by side.
            manifests = sorted(p.name for p in Path(tmp).glob("build-manifest*.json"))
            self.assertEqual(manifests, ["build-manifest-full.json",
                                         "build-manifest.json"])
            sums = (Path(tmp) / "SHA256SUMS").read_text(encoding="utf-8").splitlines()
            self.assertEqual(len(sums), 2)
            for ipa, variant in ((free, "free"), (full, "full")):
                verifier.verify_record(ipa, results[variant])
            # Re-recording different bytes under one name fails.
            changed = dict(results["free"], sha256="f" * 64)
            with self.assertRaises(ValueError):
                verifier.write_record(free, changed)

    def test_inspect_dual_package_artifact(self):
        import hashlib
        from io import BytesIO
        inspect = load_script("inspect_aurora_record.py")
        with tempfile.TemporaryDirectory() as tmp:
            payloads = {}
            for variant, plugins in (("Free", [SHARE, WIDGETS]),
                                     ("Full", [SHARE, WIDGETS, TUNNEL])):
                ipa = Path(tmp) / f"LilaShift_{variant}_{VERSION}_{BUILD}_unsigned.ipa"
                make_ipa(ipa, plugins)
                payloads[ipa.name] = ipa.read_bytes()
            outer = BytesIO()
            with zipfile.ZipFile(outer, "w") as archive:
                for name, payload in payloads.items():
                    archive.writestr(name, payload)
            blob = outer.getvalue()
            result = inspect.inspect_archive(
                blob, hashlib.sha256(blob).hexdigest())
            self.assertEqual([r["variant"] for r in result["records"]],
                             ["free", "full"])
            self.assertEqual(
                [len(r["bundles"]) for r in result["records"]], [3, 4])

    def test_product_target_variant_sources(self):
        product = load_script("verify-product-target.py")
        self.assertEqual(product.package_variant(
            f"LilaShift_Free_{VERSION}_{BUILD}_unsigned.ipa"), "free")
        self.assertEqual(product.package_variant(
            f"LilaShift_Aurora_{VERSION}_{BUILD}_resign.ipa"), "aurora")
        phase = ('isa = PBXCopyFilesBuildPhase; buildActionMask = 1; '
                 'dstPath = ""; dstSubfolderSpec = 13; files = (%s,);')
        share_only = phase % (product.SHARE_EMBED + "," + product.WIDGETS_EMBED)
        product.check_sources("free", share_only)
        with self.assertRaises(SystemExit):
            product.check_sources("full", share_only)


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
