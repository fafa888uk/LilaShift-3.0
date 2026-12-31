<!-- SPDX-License-Identifier: AGPL-3.0-only -->
# NOTICE — Shared location pieces (kept from the Reloc port)

The Reloc MFi virtual-location route retired in LilaShift 5.1.2
(stage 2): the MFi accessory-GPS engine, the credential import,
the Reloc page and all Reloc-only UI are deleted. DVT developer
simulation is the only virtual-location route.

What survives here (`LilaShift/LocationShared/`) is only the
transport-free pieces the DVT page reuses, ported from **Reloc**
by **Reukix**:

- Upstream: https://github.com/Reukix/Reloc
- Upstream version ported: **v1.0.6** (tag `v1.0.6`, commit
  `8946413`)
- Upstream license: **GNU Affero General Public License version 3
  only (AGPL-3.0-only)**. The full text is bundled with this app
  as `LilaShift/Licenses/Reloc-AGPL-3.0.txt`, byte-identical to the
  upstream `LICENSE` (SHA-256
  `0d96a4ff68ad6d4b6f1f30f713b18d5184912ba8dd389f86aa7710db079abcb0`).

## What was kept

- `GPXCodec.swift` — GPX 1.0/1.1 parse + export (Reloc brand
  strings renamed to LilaShift; `UTType.relocGPX` renamed to
  `locationGPX`).
- `NominatimSearchClient.swift` — place search (Apple
  `MKLocalSearch` + keyless OSM Nominatim fallback; the
  `Reloc/1.0` User-Agent renamed to `LilaShift/1.0`).
- `RouteGeometry.swift` — `RoutePoint`, `RouteWaypoint` and the
  pure-geodesic `RouteGeometry` enum, extracted verbatim from
  `TrajectoryEngine.swift`.
- `TargetLocation.swift` — the `TargetLocation` struct,
  extracted verbatim from `NMEAGenerator.swift`.
- `FavoriteLocationStore.swift` — `FavoriteLocation` + the
  favorites load/save, extracted from `CredentialStore.swift`.
  The UserDefaults key stays `reloc.favorites` so favorites
  saved by 5.0.0 / 5.1.x keep working; it is a storage key,
  not user-visible copy.

All five files are marked AGPL-3.0-only.

## What was deleted with the Reloc route

- The 10 verbatim Objective-C files (ASN.1 DER, iAP2 wire, MFi
  signer, stream socket, virtual accessory transport) and the
  bridging-header imports for them.
- `RelocViewModel`, the MFi credential store
  (`RLLocationCredentialStore`), `AccessoryLocationSession`,
  `IAP2Link`, `NMEAGenerator` (except `TargetLocation`),
  `TrajectoryEngine` (except the geometry types above),
  `JoystickDriver`, `LiveCoreLocationMonitor`,
  `LocationRefreshPresenter`, `BackgroundKeepAlive`, and the
  Reloc settings / anti-snapback / JSON-backup parts of
  `CredentialStore`.
- All 8 Reloc SwiftUI views (`RLVirtualLocationPage`,
  `RLCredentialImportView`, `ConfigurationView`, `MapPickerView`,
  `PlacesSheet`, `FavoriteEditorSheet`, `FreehandDrawingOverlay`,
  `JoystickPadView`, `AntiSnapbackRulesSheet`,
  `ProtocolLogsView`, `RLTheme`).
- The `Reloc JSON` backup format: no backup import/export of
  places and routes remains.

## What was NOT taken

- **No MFi credentials.** Neither the port nor the retained
  pieces bundle any credential: there is no `.p7b` / `.pk8`
  file in this repository, no bundled signer. DVT needs no
  MFi credential at all.

## Distribution

The corresponding source for the retained pieces ships with
this repository, under the same AGPL-3.0-only terms as
upstream. LilaShift itself remains licensed under the GNU
General Public License version 3 (see `LICENSE` at the
repository root). Full third-party attribution is in
`THIRD_PARTY_NOTICES.md` §14 and
`docs/OPEN_SOURCE_REFERENCES.md`.
