<!-- SPDX-License-Identifier: AGPL-3.0-only -->
# NOTICE — Virtual Location (Reloc port)

The Virtual Location feature in this directory (`GestaltX/RelocPort/`) is
ported from **Reloc** by **Reukix**:

- Upstream: https://github.com/Reukix/Reloc
- Upstream version ported: **v1.0.6** (tag `v1.0.6`, commit
  `8946413`, "Release v1.0.6: freehand routes, virtual joystick,
  GPX/backup, anti-snapback & 5-language UI")
- Upstream license: **GNU Affero General Public License version 3 only
  (AGPL-3.0-only)**. The full text is bundled with this app as
  `GestaltX/Licenses/Reloc-AGPL-3.0.txt`, byte-identical to the upstream
  `LICENSE` (SHA-256
  `0d96a4ff68ad6d4b6f1f30f713b18d5184912ba8dd389f86aa7710db079abcb0`).

## What was taken

- `GestaltX/RelocPort/Core/` — 10 Objective-C files copied verbatim from
  upstream (ASN.1 DER, iAP2 wire, MFi signer, stream socket, virtual
  accessory transport), each carrying its `SPDX-License-Identifier:
  AGPL-3.0-only` line; 12 Swift adapters and 1 credential store, also
  marked AGPL-3.0-only.
- `GestaltX/RelocPort/UI/` — 8 SwiftUI views adapted from upstream
  (anti-snapback rules, configuration, favorite editor, freehand
  drawing overlay, joystick pad, map picker, places sheet, protocol
  logs), each marked AGPL-3.0-only and noting its upstream origin.
- `tests/RelocPortCoreTests.swift` — 12 tests for the ported core,
  AGPL-3.0-only.
- Three files are LilaShift's own new work, not copies, and are marked
  `GPL-3.0-only` per this repository's convention: `RLTheme.swift`,
  `RLVirtualLocationPage.swift`, `RLCredentialImportView.swift`.

## What was NOT taken

- **No MFi credentials.** Upstream ships no credential files, and this
  port bundles none either: there is no `.p7b` / `.pk8` file in this
  repository, no bundled signer, and the upstream `loadBundledMFiSigner`
  bundle path was deleted, not moved here. To change the location the
  user imports their own MFi-v3 certificate (`.p7b`) and private key
  (`.pk8`) through the Credentials tab; the files are validated before
  anything is saved and stay in the on-device sandbox. Without imported
  credentials the feature plainly reports that the location cannot be
  changed — it never pretends to work.
- The upstream brand name was replaced with LilaShift in user-facing
  copy, except for the `Reloc JSON` backup file format name, which is
  a format name, not a brand claim.

## Distribution

The corresponding source for this feature ships with this repository,
under the same AGPL-3.0-only terms as upstream. LilaShift itself remains
licensed under the GNU General Public License version 3 (see `LICENSE`
at the repository root); no second root `LICENSE` file was added for
this port — the AGPL-3.0 text lives with the other bundled license
texts in `GestaltX/Licenses/`. Full third-party attribution is in
`THIRD_PARTY_NOTICES.md` §13 and `docs/OPEN_SOURCE_REFERENCES.md`.
