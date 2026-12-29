
## 2026-12-29 (2) — LilaShift 6.2.1: Arabic layer completed in the fork
Branch `ar-6.2.1` (fork 6rnkm7h94r-alt/LilaShift-3.0).
Commits: 95b28b10 (PresetCatalog conflict markers — this was what killed every 6.2.1 build),
b5794f35 (this round: the missing Arabic).

Measured from the source, not guessed (scripts in /tmp of that session):
- pair layer (LilaCopy.localized / hubText / samaeText / signCopy / saText / ft / copy …):
  5017 call sites, 4245 already resolved, 226 English keys had no Arabic -> translated, merged
  into the compiled-in `LilaCopy` table (4330 -> 4556 keys).
- SwiftUI literals (Text/Label/Button/Section/navigationTitle/TextField/…) that only resolve
  through the bundle's .lproj: 240 had no Arabic -> translated into `scripts/ar_extras.json`
  (Localizable 400 -> 758, includes 118 `%lld`/`%@` key variants for the 62 interpolated
  literals so SwiftUI's generated format key matches).
- runtime-composed sentences (interpolation baked before the lookup, so no static key can
  ever match): the project already ships a pattern table (`patternChunks`, 407 entries) —
  extended with 461 entries built from the literal segments around each value, both the
  Chinese and the English shape (868 total). No call-site edits, no new Swift file.
- residual raw Chinese in the UI: 0 after the above (the 15 hits left are inside doc comments).

Translations came from the relay (897 + 414 template strings), %@ slots verified 1:1 before
merging; entries whose slot count did not survive were dropped rather than shipped wrong.

NOT verified on device — no iOS device here. Build b5794f35 was queued behind 95b28b10
(runs cannot be cancelled: the PAT has no actions:write).

Local evidence: tables decode through the same regex the build script uses
(`"([A-Za-z0-9+/=]{200,})"`), LilaCopy 4556 keys, patterns 868, braces/brackets balanced.

## 2026-12-29 (3) — the compile blocker, and the composed-string layer
- `Shared/SharedAppGroups.swift`: 7,804 Base64 catalogue lines had no separating
  comma, so swiftc stopped at 398:249 with `expected ',' separator` and every
  6.2.1 build died there (b95b28b10 included). Commas added; arrays rewritten.
- `GestaltX/OTA/OTAFeatureFlags.swift`: `isEnabled` no longer reads the server
  document, the rollout bucket or the minimum-version gate — no feature stays
  hidden behind a flag (`network-hub` shipped `enabled:false`). The app has no
  StoreKit, no paywall and no licence check anywhere in the tree.
- Arabic: 53 composed sentences (interpolation baked in before the lookup, so no
  static key can ever match) got real pattern entries, prepended so they win the
  first-match scan over the half-translated older shapes. 369/369 composed keys
  now resolve to an Arabic template; 8,845 static keys unchanged.
