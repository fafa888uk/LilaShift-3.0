# Font name tables — source note

The four JSON files in this directory are data tables, not code:

- `PingFangUI-names.json` — `name` table records of the system
  PingFang UI font family (Chinese slot; 232 faces).
- `HiraginoKakuGothic-names.json` — `name` table records of the system
  Hiragino Kaku Gothic font family (Japanese slot).
- `AppleSDGothicNeo-names.json` — `name` table records of the system
  Apple SD Gothic Neo font family (Korean slot).
- `CJKSymbolsFallback-names.json` — `name` table records of the system
  CJK Symbols Fallback font (Japanese slot fallback).

Each file is a list of name records (`platformID` / `platEncID` /
`langID` / `nameID` / `value`) extracted from the corresponding iOS
system font's `name` table. They carry no license header of their own;
the string values include the font vendors' own copyright notices
(e.g. SCREEN Graphic Solutions for Hiragino, Sandoll Communications
for Apple SD Gothic Neo), which are reproduced verbatim as data.

Provenance: taken from Facet v0.4.6 (GPL-3.0 project),
`Sources/Resources/`, alongside the `FacetFontSubset` engine port —
see the Facet v0.4.6 entry in the repository's THIRD_PARTY_NOTICES.md.
They are used to rebuild the multi-face system font collections
(PingFang / Hiragino / Apple SD Gothic) around a subsetted imported
font while keeping the system fonts' own names and identities.

The Chinese table (`PingFangUI-names.json`) was ported as a
follow-up: it has been present upstream since Facet v0.4.5 (the file
is byte-identical in v0.4.5 and v0.4.6) and was not part of the
v0.4.6 delta, so it was initially missed. With it, all four script
slots (Chinese / Japanese / Korean plus the CJK symbols fallback)
now hold their name-table data.

## Resource checksums

SHA-256, UTF-8 with LF line endings, before bundling:

```
09accf3ce2b76eb319615364bc5226c3d51d64cff6e8fa3dd54d743ca3afcd66  AppleSDGothicNeo-names.json
3d98f53e40f8095597e27655ed1d954c6cf10ebff23cd72ed56b96cc8ecd8d4e  CJKSymbolsFallback-names.json
c54d66271ba9857a7a6d2b4ce01870d826fb02226a79e2a5b1c81f8549927a61  HiraginoKakuGothic-names.json
1c1c993493bdd9b43d63b35b940f8a005b867ff99fcc66e7ef4ab7727754d3fa  PingFangUI-names.json
```
