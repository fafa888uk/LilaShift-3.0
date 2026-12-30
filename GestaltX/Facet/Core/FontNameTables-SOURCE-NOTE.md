# Font name tables — source note

The three JSON files in this directory are data tables, not code:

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

Note: the matching Chinese table (`PingFangUI-names.json`, present
upstream since Facet v0.4.5) has not been ported yet; LilaShift holds
no equivalent PingFang name data. It is the immediate follow-up data
item for the Chinese slot.
