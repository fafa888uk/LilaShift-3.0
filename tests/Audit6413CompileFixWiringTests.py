#!/usr/bin/env python3
"""6.4.13 XCTest run 6 compile fixes (second layer).

Run 5 died on a stray brace in FunWiFiServer.swift; run 6 got
past it and exposed three more references the Python wiring
suite cannot see and only a real build could:

1. `FavoriteLocationStore.loadFavorites()` ended with a stray
   `return decoded` left over from the pre-three-state
   implementation. `decoded` only ever existed inside
   `loadFavoritesResult()`; the switch over `LoadResult` is
   exhaustive, so the line was unreachable *and* undefined.
2. `NetworkHubModel.exportNode` re-parsed its own export with
   `HubParsedSubscription.parse(...)`. The result struct has
   no `parse`; the parser entry point is
   `HubSubscriptionParser.parse(_:)`, the same one the import
   path uses.
3. `SigningWorker.otaUpdateMaterialRejection` read the paired
   device through a bare `store` that only exists as a local
   inside `signAndInstall`. The precheck now builds its own
   `DVTPairingStore` and swallows the throw with `try?`,
   matching the fallback the install path applies.

Each pin asserts the corrected reference form, so a future
edit that reintroduces the dangling form fails here first.

Run 7 got one layer deeper and exposed a fourth, in
`NetworkHubVault.save`: the M6 read-back compared the
round-tripped library with `==`, but `HubLibrary` has no
`Equatable` conformance — and adding one would ripple
through every public model type in its graph for that
single call site. The read-back now compares canonical
encodings: the value read back must re-encode to the exact
bytes `seal` produced from the value that was saved.
"""
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
FAVORITES = (ROOT / "GestaltX/LocationShared/FavoriteLocationStore.swift").read_text(encoding="utf-8")
HUB_MODEL = (ROOT / "GestaltX/NetworkHub/NetworkHubModel.swift").read_text(encoding="utf-8")
WORKER = (ROOT / "GestaltX/Signing/SigningWorker.swift").read_text(encoding="utf-8")
VAULT = (ROOT / "GestaltX/NetworkHub/NetworkHubVault.swift").read_text(encoding="utf-8")


def body_of(source: str, start_marker: str, end_marker: str) -> str:
    start = source.index(start_marker)
    end = source.index(end_marker, start)
    return source[start:end]


class FavoriteLocationStoreDecodedTests(unittest.TestCase):
    def test_no_bare_return_decoded_anywhere(self):
        self.assertIsNone(
            re.search(r"^\s*return decoded\s*$", FAVORITES, re.MULTILINE),
            "a bare `return decoded` references a name that only "
            "exists inside loadFavoritesResult()",
        )

    def test_load_favorites_switch_covers_all_three_states(self):
        body = body_of(FAVORITES, "public func loadFavorites()",
                       "public func saveFavorites")
        for case in (".stored(let favorites)", "case .corrupted:", "case .firstUse:"):
            self.assertIn(case, body)


class ExportNodeParserTests(unittest.TestCase):
    def test_export_node_reparses_with_the_real_parser(self):
        body = body_of(HUB_MODEL, "func exportNode(_ node: HubNode)",
                       "func exportDiagnostics()")
        self.assertIn("HubSubscriptionParser.parse(Data(text.utf8))", body)

    def test_result_struct_is_never_called_as_parser(self):
        self.assertNotIn("HubParsedSubscription.parse", HUB_MODEL)


class OTAUpdateMaterialRejectionStoreTests(unittest.TestCase):
    def test_precheck_builds_its_own_pairing_store(self):
        body = body_of(WORKER, "func otaUpdateMaterialRejection(variant:",
                       "private func verifyUpdateMaterial")
        self.assertIn("(try? DVTPairingStore().loadPeerDevice())?.udid", body)
        self.assertIn("?? material.deviceUDID", body)

    def test_precheck_has_no_bare_store_reference(self):
        body = body_of(WORKER, "func otaUpdateMaterialRejection(variant:",
                       "private func verifyUpdateMaterial")
        self.assertIsNone(
            re.search(r"(?<![\w.])store\.loadPeerDevice", body),
            "`store` is a signAndInstall local, not in scope here",
        )


class VaultReadBackComparisonTests(unittest.TestCase):
    def test_save_readback_compares_decrypted_plaintext_bytes(self):
        body = body_of(VAULT, "private func save(_ value: HubLibrary)",
                       "private func validateDirectory()")
        # The read-back decrypts the written file and compares the
        # plaintext bytes against the bytes captured at seal time.
        self.assertIn("sealWithPlaintext(library, key: key)", body)
        self.assertIn("openPlaintext(written, key: key)", body)
        self.assertIn("readBackPlaintext == plaintext", body)
        self.assertIn("throw HubError.storageFailure", body)
        # The decode check stays: the read-back plaintext must
        # still decode into a valid library.
        self.assertIn("decodeLibrary(readBackPlaintext", body)

    def test_save_readback_never_reencodes_the_decoded_value(self):
        # JSONEncoder does not guarantee key order; comparing a
        # re-encoding of the decoded library against the original
        # encoding fails on healthy data (run 8: 18 vault tests
        # threw storageFailure on exactly this). That form must
        # not come back.
        self.assertNotIn("encode(roundTripped)", VAULT)
        self.assertNotIn(
            "JSONEncoder().encode(roundTripped) == JSONEncoder().encode(library)",
            VAULT,
        )

    def test_seal_and_open_delegate_to_byte_level_forms(self):
        seal = body_of(VAULT, "private static func seal(_ library: HubLibrary",
                       "private static func open(_ data: Data")
        self.assertIn("sealWithPlaintext(library, key: key).ciphertext", seal)
        opened = body_of(VAULT, "private static func open(_ data: Data",
                         "private static func decodeLibrary")
        self.assertIn("decodeLibrary(openPlaintext(data, key: key)", opened)
        self.assertIn("func sealWithPlaintext", VAULT)
        self.assertIn("func openPlaintext", VAULT)

    def test_no_value_equality_on_hub_library(self):
        self.assertIsNone(
            re.search(r"roundTripped\s*==\s*library", VAULT),
            "HubLibrary has no Equatable conformance; comparing "
            "it with `==` does not type-check",
        )


if __name__ == "__main__":
    unittest.main()
