# SPDX-License-Identifier: GPL-3.0-only
from hashlib import sha256
from io import BytesIO
import plistlib
import unittest
from zipfile import ZipFile

from scripts.inspect_aurora_record import inspect_archive


class RecordInventoryTests(unittest.TestCase):
    def fixture(self, checksum=None, duplicate=False):
        def bundle(key):
            return plistlib.dumps(dict(CFBundleIdentifier=key, CFBundleVersion=17,
                                       CFBundleShortVersionString="1.2"))

        inner = BytesIO()
        with ZipFile(inner, "w") as z:
            z.writestr("Payload/Example.app/Info.plist", bundle("example"))
            z.writestr("Payload/Example.app/PlugIns/Share.appex/Info.plist", bundle("example.share"))
            z.writestr("Payload/Example.app/zh-Hans.lproj/Localizable.strings", b"")
        payload = inner.getvalue()
        outer = BytesIO()
        with ZipFile(outer, "w") as z:
            z.writestr("sample.ipa", payload)
            if duplicate:
                z.writestr("second.ipa", payload)
            z.writestr("sample.ipa.sha256", checksum or sha256(payload).hexdigest())
        archive = outer.getvalue()
        return archive, sha256(archive).hexdigest(), payload

    def test_independent_identity_and_extension_versions(self):
        archive, digest, payload = self.fixture()
        record = inspect_archive(archive, digest)
        self.assertNotEqual(record["sha256"], digest)
        self.assertEqual(record["sha256"], sha256(payload).hexdigest())
        self.assertEqual(record["bytes"], len(payload))
        self.assertEqual(record["zipBytes"], len(archive))
        self.assertEqual(record["resources"]["languages"], ["zh-Hans"])
        self.assertEqual([b["id"] for b in record["bundles"]], ["example", "example.share"])
        self.assertEqual([b["build"] for b in record["bundles"]], ["17", "17"])

    def test_rejects_wrong_or_ambiguous_evidence(self):
        with self.assertRaisesRegex(ValueError, "artifact SHA"):
            inspect_archive(self.fixture()[0], "0" * 64)
        for sample in [self.fixture("wrong"), self.fixture(duplicate=True)]:
            with self.assertRaises(ValueError):
                inspect_archive(*sample[:2])
