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

Attribution for the engine release these tables ship with lives in
`THIRD_PARTY_NOTICES.md` under the Facet v0.4.12 entry
(https://github.com/huami1314/Facet/releases/tag/v0.4.12).
