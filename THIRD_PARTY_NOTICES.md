LilaShift — Third-Party Notices

For the 5.5.0 sandboxed product target, historical elevation sources are kept in the corresponding source tree under their original licenses, but are not compiled, linked or redistributed inside the app. Descriptions of prior bundled builds below remain part of their attribution history.

Based on GestaltX by huamidev
Copyright (C) 2026 huamidev
https://github.com/huamidev

LilaShift is the enhanced version of GestaltX, maintained by @steam8871
(https://github.com/fafa888uk/LilaShift-3.0). The maintainer role covers
the LilaShift enhancements only: all upstream GestaltX work remains
attributed to its author, huamidev, below.

LilaShift is licensed under the GNU General Public License version 3.
The complete GPL v3 text is included with the app
(GestaltX/Licenses/GestaltX-GPL-3.0.txt) and in LICENSE at the repository
root. No warranty is provided.

How to read this file: each entry states how the material is used —
bundled code (shipped verbatim), adapted code (reworked from upstream),
reused data (values transcribed, code reimplemented), design reference
(ideas reimplemented, no code copied), or research reference (key names
and workflows cross-checked, no code or data copied). Only bundled and
adapted entries ship third-party code in the app.

1. GestaltX — upstream application baseline (bundled code, GPL-3.0)
Author: huamidev — https://github.com/huami1314/GestaltX
Historical repository URL: https://github.com/huamidev/GestaltX
License: GNU GPL v3; full text: GestaltX-GPL-3.0.txt (identical to LICENSE).
LilaShift originated from the GestaltX 1.0.7 baseline (upstream main
c60519c): the MobileGestalt editor, presets, backups, transactions,
staging model and interface. Selected fixes through GestaltX v1.1.1
(f34d5a7271c14e540edb58e328dc9c06f8f3368f), including the App Audio
Library, were adapted into LilaShift before 4.2.0. The complete v1.1.1
pairing/device-console and notification-capture stack is not bundled.
The upstream repository, now huami1314/GestaltX, was checked at main
311f78999d9f5f062f7e3b4c6374684782be5382 on 2026-11-27, and again at main
971e9dd3a9118dd7bc2c05fa02ff7fb3602ae790 on 2026-12-16 (17 commits, 33 files
since the previous review; latest tag remains v1.1.1). The 2026-12-16 review
adopted the data-integrity semantics for customization rollback ownership,
empty customization files and app-sound ledger scoping; other upstream changes
were already covered, equivalent, unrelated, or outside the normal app scope.
A source review does not imply that every upstream feature has been ported.

LilaShift 4.x adds China Unlock, a dashboard, a feature catalog,
compatibility and version checks, backup/restore engines, diagnostics
and the LilaShift branding. These enhancements are developed in this
repository on the same GPL-3.0 terms. LilaShift 4.x used
App Group group.com.huami.gestultx. Aurora uses group.com.fafa.lilashift.aurora.

2. worse_query (bundled code, GPL-3.0-or-later)
Author: Taj C (forcequit / forcequitOS)
Copyright (C) 2026 Taj C (forcequit)
Source: https://github.com/forcequitOS/worse_query
License: GPL-3.0-or-later, as stated in the source-file notices.
Included verbatim: GestaltX/worse_query.m and GestaltX/worse_query.h.
The original sandbox-escape implementation and its notices are
preserved. forcequitOS's fsgetpath research is also followed for
container identity discovery (GestaltX/GXCustomizationAccess.m).
GestaltX supplies its own application, document transactions and UI.

3. Ketamine / NeoSpring respring — SUSPENDED and removed 2026-11-14
   (formerly adapted code; see below)
The WebKit respring technique was adapted from Nouvborne/Ketamine
(GPL-3.0) — https://github.com/Nouvborne/Ketamine — whose own
implementation credits rooootdev's NeoSpring project
(https://github.com/rooootdev/neospring). The original WebKit technique
is by neonmodder123 — https://github.com/neonmodder123 — and the Swift
port by skadz108 — https://github.com/skadz108. NeoSpring states no
license anywhere (no LICENSE file, no license header; GitHub API
/license returns 404), so the adaptation had no verifiable
authorization. On 2026-11-14 the user decided (option c) to remove the
implementation: GestaltX/NeoSpringView.swift and all WebKit respring
code were deleted, and the Respring action was replaced by a manual
device-restart prompt that never claims to restart SpringBoard itself.
No respring code ships in this build. Ketamine and NeoSpring remain
credited here as the technique's sources; Ketamine's GPL-3.0 license
text is included in the app (GestaltX-GPL-3.0.txt). If a clearly
sourced, license-compatible implementation is found later, it may be
re-integrated only after independent audit and testing.

4. LCSign (design reference)
Author: huamidev — https://sign.lc
The runtime entitlement-reading approach in
GestaltX/GXEntitlementsReader.m is adapted from LCSign's
LCEntitlementsReader and reimplemented for GestaltX with strict Mach-O
bounds checks and effective SecTask lookup. No LCSign code is bundled.
No public license statement for LCSign was found, so none is asserted
here; it is listed as a design reference from the same author.

5. Erosion-CN (design reference and reused data, GPL-3.0)
Author: Kianuni — https://github.com/Kianuni/Erosion-CN
License: GNU GPL v3; full text: Erosion-GPL-3.0.txt (standard GPL v3 text,
identical to LICENSE). Erosion-CN is a Simplified-Chinese fork of Erosion.
Except for the splash-ad lock port noted below, no Erosion-CN code is
copied verbatim. Its ideas were reimplemented for GestaltX, and three
data tables were transcribed value-for-value:
- Design reference, reimplemented (LilaShift 5.8.0, build 58000062):
  the media/health feature-slot method — the optional-feature slot
  key set and its scan inclusion rules
  (GestaltX/MobileGestaltCacheLayout.swift,
  GestaltX/DeviceCacheOptions.swift, from Erosion-CN's
  MGCacheLayout.swift `optionalFeatureSlotKeys` /
  `mediaHealthSlotKeys`); the single-boolean slot validation
  (validity byte, value byte, zero padding —
  MobileGestaltCacheLayout.validateSingleBooleanSlot, from
  `validateSingleBooleanSlot`); the factory-baseline structure —
  first-record archive keyed by CacheUUID, recorded once and never
  overwritten, behind one originalSlotValue oracle — and the
  three-condition native test (slot resolves ∧ current bytes valid
  ∧ baseline on) with close-writes-baseline switch semantics
  (GestaltX/SlotBaseline.swift, GestaltX/GestaltManager.swift
  `stageFeatureSlot`, GestaltX/ContentView.swift media/health
  rows, from MGCacheDataCoordinator's `originalSlotValue`,
  GestaltStore's `isFeatureSlotNativeEnabled` and
  `mgFeatureSlotBinding`). The baseline archive itself is
  LilaShift's own storage, not Erosion-CN's vault system, and the
  #178/#266 anti-pollution baselines stay LilaShift's stricter
  DeviceAIEligibility table rather than the upstream prefix rules.
- Design reference, reimplemented: the Apple Intelligence readiness
  checkup idea (GestaltX/AIReadinessCheckup.swift, adapted from
  Erosion-CN's AppleIntelligenceCheckupCard); the in-place device-plist
  writer idea (GestaltX/DevicePlistWriter.swift, adapted from Erosion-CN's
  `writeFileAtomically` — the name only; our writer is an in-place pwrite
  writer with no atomicity claim, see its header); the `__cfstring` walk for CacheUUID discovery
  (GestaltX/GXMobileGestaltImage.m, adapted from Erosion-CN's MGImageReader);
  the clear-and-rebuild-cache mechanism (GestaltX/GestaltDocument.swift
  `rebuildCache`, adapted from Erosion-CN's `mgExecuteCleanCacheRebuild` —
  backup first, then delete the live cache so iOS regenerates it from the
  hardware on restart).
- Reused data, transcribed: the US regulatory-model A-number pairs in
  GestaltX/USRegulatoryModelMapping.swift (from Erosion-CN's
  `usRegulatoryModelNumber`); the native Apple Intelligence device list in
  GestaltX/DeviceAIEligibility.swift (from Erosion-CN's `isAppleIntellHD`);
  the native Audio Intelligence / Personal Translator slot baselines in
  GestaltX/DeviceAIEligibility.swift, taken from Erosion-CN's live device
  probes (iPhone 18 Pro Max iPhone19,7 and iPhone 15 Pro Max iPhone16,2,
  iOS 27); the 56 MobileGestalt keys in GestaltX/MGKeysTable.swift (from
  Erosion-CN's `MGCacheLayout.swift`, transcribed value-for-value with the
  upstream line number on each key — the data comes from Erosion-CN, not
  from MGKeys, despite the file name). Erosion-CN's own note warning that a full-US mapping can
  conflict on CN dual-physical-SIM + eSIM hardware is followed in
  GestaltX/Capabilities.swift (Full US stays an explicit opt-in).
- Design reference, reimplemented (LilaShift 3.0 MEDIUM port): the
  fake-supervision residue audit and cleanup (GestaltX/SupervisionAudit.swift,
  from Erosion-CN's ConfigView — deletes only a residue file, never a
  genuine MDM profile); the read-only battery-health and thermal telemetry
  reader (GestaltX/PowerTelemetry.swift, from Erosion-CN's PowerTelemetryView
  — APFS clonefile snapshot of CurrentPowerlog.PLSQL, never written); the
  read-only crash-diagnostics reader (GestaltX/CrashDiagnostics.swift, from
  Erosion-CN's CrashDiagnosticsView — parses .ips reports, never edits a
  system log); the .sgmodule / Stash rule generator and Surge injector
  (GestaltX/ProxyRuleGenerator.swift, GestaltX/ProxyRuleInjector.swift, from
  Erosion-CN's AppGroupHubView — writes one module file into a detected
  proxy client's own AppGroup container only); the AppGroup discovery and
  read-only container browser plus Safari bookmark export
  (GestaltX/AppGroupBrowser.swift, from Erosion-CN's AppGroupHubView —
  group identity read from the container xattr or metadata plist, never
  inferred from a name). The shared container-access and snapshot helpers
  (GestaltX/ContainerAccess.swift, GestaltX/SQLiteSnapshotHelper.swift)
  follow Erosion-CN's WorseQuery.grantAccess and SQLiteSnapshotHelper.
- Ported code (LilaShift 5.8.0, build 58000061): the splash-ad cache
  lock engine and page (GestaltX/AdLockEngine.swift,
  GestaltX/AdLockView.swift), ported from Erosion-CN v1.0.11's
  AdCacheBlockerView — the directory sentinel lock (purge, 0-byte
  0444 `.erosion_adlock` placeholder, directory 0555), the
  config-file lock (legal empty JSON/Plist payload, 0444), the
  restore path with read-back verification, and the
  never-touch safety list. Upstream's `wq` grant calls were adapted
  to LilaShift's own GXCustomizationAccess lease; the user
  interface was rewritten in LilaShift's style. The dedicated
  per-app path table in GestaltX/W6FileBrowser.swift
  (W6SplashAdPathTable) was upgraded to Erosion-CN v1.0.11's
  23 apps / 66 paths, each entry keeping its upstream source
  attribution and pending-verification status.
- Design reference, reimplemented (LilaShift 3.0 LOW port): the
  lock-screen asset tag (GestaltX/AssetTag.swift, from Erosion-CN's
  `ConfigView`); the Phone dialer keypad skin (GestaltX/DialerSkin.swift,
  from Erosion-CN's `KeypadManager`/`KeypadView`); the on-device AI model
  cache probe (GestaltX/ModelCacheProbe.swift, from Erosion-CN's
  `VoiceMemosAIView.probeAIModelCaches`); the lossless Voice Memos audio
  export (GestaltX/VoiceMemoExport.swift, from Erosion-CN's
  `VoiceMemosAIView`); the four-microphone phone list for spatial audio
  recording (GestaltX/LilaIntelligence.swift, from Erosion-CN's
  `GestaltHelpers.fourMicPhones`) and the MGCacheLayout key references in
  the same file's capability sources (from Erosion-CN's `MGCacheLayout.swift`).
Because LilaShift is itself GPL-3.0, this reuse stays under the same
license; the attribution above records where the data came from.
Upstream reviews: 2026-11-27 at Erosion-CN v1.0.7 / main
094df45ddaedb044385ada4a4bf0f22e6a6252cb, and 2026-12-16 at v1.0.11 / main
f449d1011b222690a222ba3da25390bfc668e4bd (16 commits, 34 files since the
previous review). File-browser safeguards from v1.0.8 were already adopted in
scope; dialer-prefix, region-baseline, charge-limit guardrail, ad-cache path
and proxy-rule updates were recorded as pending normal fixes, not yet bundled. The referenced MGCacheLayout and read-only
power/crash/SQLite helper files had no commits after 2026-11-13.
This review does not expand the application's device/OS support.

6. Erosion (design reference, GPL-3.0)
Author: lunginspector / jailbreak.party and contributors
Source: https://github.com/jailbreakdotparty/Erosion
License: GNU GPL v3; full text: Erosion-GPL-3.0.txt.
Reference for .tendies descriptor layouts and PosterBoard targets
(GestaltX/CustomizationThemes.swift, GestaltX/GXCustomizationAccess.m).
No Erosion code is copied. GestaltX adds its own native interface,
bounded archive validation, runtime container identity checks, isolated
wallpaper ownership records, verified writes and original-file recovery.

6b. WQ Files (design reference, GPL-3.0)
Author: kolbicz — https://github.com/kolbicz/WQFiles
License: GNU GPL v3; full text: LICENSE (standard GPL v3 text).
Design reference for the cache cleaner: per-app measurement and
cleaning of `Library/Caches` + `tmp` over the container access
channels, a freed-space report, and crash-log clearing
(GestaltX/CacheCleanEngine.swift, GestaltX/CacheCleanView.swift).
The same reference covers the cleaner enhancements in
GestaltX/CacheCleanCustom.swift: long-press "Add to Cache
Cleaner" custom folders in Always Select / Select by Hand modes
stored per app (following the app across container moves),
Select All / Invert / None / Large Caches (50 MB+) selection
sets, and a per-app cleaning log. The scan-checkpoint design in
GestaltX/CacheCleanCheckpoint.swift (results kept across
launches with a measurement timestamp, pull-to-refresh,
background continuation, and resume from a roughly once-a-second
checkpoint after a system kill, with restored results never
pre-selected) follows the same reference.
No WQ Files code is copied; the engine is LilaShift's own
implementation over its existing container lease, with a tiered
Design reference also for the line-G1 file organisation set
(GestaltX/W6FileOrganization.swift, GestaltX/W6FileOperations.swift,
GestaltX/W6FileStores.swift, GestaltX/W6FileOrganizationViews.swift):
extended open scope with Go to Path, favorites that follow an app
to its new container, the create/rename/delete/multi-select/move/
duplicate operation set, sorting with an A-Z index, recursive
search, largest files, recents, the pre-write safety backup vault
with Recently Deleted, ZIP extraction with traversal/symlink/
encryption refusals, the file-settings governance switches, the
browser settings page (inode, list style, font size) and the Apps
page filter with long-press copy. The favorites-by-app-identity
shape is cross-checked against QuinnTangO/3106's FileFavoritesStore
(GPL-3.0, https://github.com/QuinnTangO/3106). No WQ Files or 3106
code is copied; the engines are LilaShift's own implementation
over its existing container lease, with a tiered
safety policy (safe / cautious / never-touch) and read-back
verification that upstream does not have.
The W6 viewer line also follows WQ Files' documented behaviour
for the Get Info panel, permission self-lock repair and the
in-place plist / hex / SQLite editors (GestaltX/W6FileInfo.swift,
W6Permissions.swift, W6PlistEditor.swift, W6HexEditor.swift,
W6SQLiteBrowser.swift), again independently implemented with
backup-before-save and read-back verification.

6d. Wi-Fi full-folder sharing (design reference, GPL-3.0)
Design reference: WQ Files by kolbicz (GPL-3.0, §6b above) and
Erosion-CN by Kianuni (GPL-3.0, §5 above), whose Wi-Fi sharing
serves any browsed folder rather than a single drop folder:
PIN-gated HTTP browsing and download, folder ZIP download with
a 2 GiB cap, sequenced non-overwriting uploads, and a plain
not-encrypted warning. LilaShift's implementation
(GestaltX/FunTools/FunWiFiServer.swift) is its own code over
Network framework NWListener, with HTTP Basic Auth carrying the
PIN (random per start, or fixed in the Keychain) and 64 KB
streamed transfers; the legacy WiFiShare folder mode is kept.
No upstream code is copied.

6e. Cleaner safety depth (ported policy, GPL-3.0)
Ported from the 3106 project's CleanerSafetyPolicy
(QuinnTangO/3106, GPL-3.0; see also §"APFS staging vault"
for the same project's route plan):
GestaltX/CleanerSafetyPolicy.swift adapts its three defenses
for the cache cleaner — the 16-entry protected absolute-path
blacklist (taken verbatim, component-prefix matched),
(st_dev, st_ino) identity snapshots re-validated immediately
before deletion, and the three-stage confirmation gate bound
to one operation identifier. The upstream entry naming the
upstream app itself in the protected bundle-ID list is
replaced with this app's own bundle ID, and upstream helper
types are replaced by local equivalents. The policy is wired
into CacheCleanPolicy.refusalReason and the engine's
scan-time identity capture / pre-clean re-validation.

6f. Regitela / pathleak (mechanism port, GPL-3.0)
Author: ichitaso — https://github.com/ichitaso/Regitela
(pathleak itself by Taj C (forcequit), 2026)
License: GNU GPL v3; full text: LICENSE (standard GPL v3 text).
The container fallback scan (GestaltX/PathleakContainerScan.swift
and `pathleakChildPathsOfParent:` in
GestaltX/GXCustomizationAccess.m) ports Regitela's
ContainerBrowser mechanism: when the LaunchServices graph
cannot name containers, brute-force inode enumeration via
fsgetpath finds app / extension / system-service containers,
results are cached for the session, merged with graph results,
and every row is labelled with its source (graph / fallback).
The enumeration adds the 45-second deadline used by this
codebase's other fsgetpath scans.

6g. Folder deep analysis (design reference, GPL-3.0)
Design reference: Erosion-CN by Kianuni (GPL-3.0, §5 above),
whose FolderAnalysisSheet presents recursive folder
statistics plus a Top 100 largest-files ranking as a
standalone sheet. LilaShift's analysis page
(GestaltX/FolderAnalysis.swift) is its own bounded walk with
the same presentation shape; it complements (does not
replace) the browser's in-place largest-files list.

6c. CarrierSwitch (design reference, GPL-3.0)
Author: campsv — https://github.com/campsv/CarrierSwitch
License: GNU GPL v3; full text: LICENSE (standard GPL v3 text).
Design reference for the Standalone 5G tool: per-slot carrier
bundle symlink rebinding (Carrier1Bundle.bundle /
Carrier2Bundle.bundle under Library/Carrier Bundles/
BundleLinks), the target candidate order (numeric and named
bundle layouts), identity-checked backup, rename and read-back
with rollback, and the reversible directory-lock probe
(GestaltX/Facet/Carrier5G/). No CarrierSwitch code is copied;
the engine is LilaShift's own implementation over its existing
Facet access layer, with a stronger backup policy (the first
backup of each slot is kept permanently as the restore-default
original and is never pruned or overwritten).

6d. Regitela (design reference, GPL-3.0)
Author: ichitaso — https://github.com/ichitaso/Regitela
License: GNU GPL v3; full text: GestaltX-GPL-3.0.txt.
Design reference for the W6 file viewer's viewer set: in-browser
text / hex / plist / SQLite / Mach-O viewers, the Quick Look
entry and the file information page (GestaltX/W6FileInfo.swift,
W6HexEditor.swift, W6PlistEditor.swift, W6SQLiteBrowser.swift,
W6MachOInfo.swift, W6MediaPreview.swift). No Regitela code is
copied; the viewers are LilaShift's own implementations over its
existing browser, backup and audit-parser infrastructure, with
backup-before-save and read-back verification throughout.

7. Gester (design reference, MIT)
Author: sasobhabha; copyright (c) 2026 KAMUI contributors
Source: https://github.com/sasobhabha/Gester
License: MIT License; full text: Gester-MIT.txt.
Reference for PosterBoard descriptor providers, identifier regeneration
and the PosterBoard refresh flag (`PBF_RESET_FILE_PROTECTIONS`,
GestaltX/CustomizationStore.swift). No Gester code is copied; only key
names and descriptor conventions are followed. Line I2 (2026-12-29): the custom Dynamic Island subtype entry and the Store Demo Mode preset follow Gester's catalog (MIT, design reference only; no code copied), and localization/tr.json + localization/ar.json are synced from the GestaltX upstream catalog (GPL-3.0).

8. ZIPFoundation 0.9.21 (bundled library, MIT)
Author: Thomas Zoechling
Source: https://github.com/weichsel/ZIPFoundation
License: MIT License; full text: ZIPFoundation-MIT.txt.
Linked as a Swift Package (exact version 0.9.21) and used for ZIP archive
reading and decompression (GestaltX/CustomizationFiles.swift), pinned
to commit e7048f0569f0ba37df26f8357f560b9d25e9a284. The 0.9.21 release
fixes archive parsing, memory handling and symlink-containment issues.
LilaShift retains its own path, symlink, size and CRC guards.
No wallpaper theme assets are bundled.

9. Primer Octicons (bundled asset, MIT)
Author: GitHub Inc.
Project: https://github.com/primer/octicons
Source: https://raw.githubusercontent.com/primer/octicons/main/icons/mark-github-16.svg
License: MIT License; full text: Primer-Octicons-MIT.txt.
The GitHub mark SVG is bundled as
GestaltX/Assets.xcassets/GitHubMark.imageset/GitHubMark.svg and used as
the GitHub icon on the About page. GitHub names and marks remain GitHub
trademarks.

10. Data sources and research/workflow references
MGKeys supplies the reused name/version metadata explicitly identified
below. The other entries are research references: their application
code and assets are not bundled. LilaShift implements its own preset
catalog, plist model, backups, transactions and interface. Each upstream
retains its own license and copyright. No code from the AGPL-licensed
projects below has been ported.
- PoomSmart/MGKeys (MIT): https://github.com/PoomSmart/MGKeys
  Public MobileGestalt key mappings cross-checked
  (GestaltX/Capabilities.swift). The MGDatabase base table
  (GestaltX/MGDatabaseSeed.swift, iOS 27.2 baseline, master
  db9cf77f) transcribes the readable names and iOS version ranges
  from mapping-gestalt.h and keys_versions.py; 77 used keys are seeded,
  and the full upstream table is not bundled. The reviewed master
  db9cf77fa9d5330070b3dcb73fc1fd6a271fc421 remains current as of
  2026-11-27. The MIT copyright and license for this reused metadata
  are reproduced in full after the research-reference list.
- leminlimez/Nugget (AGPL-3.0): https://github.com/leminlimez/Nugget
  Key mappings cross-checked; no code ported.
- rooootdev/mond (AGPL-3.0): https://github.com/rooootdev/mond
  Key mappings cross-checked; no code ported.
- frs0n/GestaltEdit (GNU GPL v3.0 or later):
  https://github.com/frs0n/GestaltEdit
  Adapted code included — see the "GestaltEdit transplant" section
  below (the Medusa / iPadOS mode write set and CacheData marker
  patch, GestaltX/MedusaIPadOS.swift). License history verified
  2026-11-14: MIT at first release (2026-08-11), PolyForm Noncommercial
  1.0.0 (2026-08-20), then GPL v3 (2026-11-09, commit ed8192e, when the
  project adopted GPL-licensed worse_query). The earlier PolyForm
  statement in this file was outdated and is corrected here.
- kolbicz/WQFiles (GPL-3.0): https://github.com/kolbicz/WQFiles
  LaunchServices database discovery lookup researched
  (GestaltX/GXLaunchServicesDatabase.m); independently implemented,
  no code copied. License: GNU GPL v3; full text: GestaltX-GPL-3.0.txt.
  Not shipped in the IPA.
- campsv/CarrierSwitch (GPL-3.0): https://github.com/campsv/CarrierSwitch
  Per-slot carrier-bundle symlink rebinding researched
  (GestaltX/Facet/Carrier5G/); independently implemented,
  no code copied. License: GNU GPL v3; full text: GestaltX-GPL-3.0.txt.


MGKeys license (source: PoomSmart/MGKeys, revision db9cf77fa9d5330070b3dcb73fc1fd6a271fc421):
MIT License

Copyright (c) 2020 - 2026 PoomSmart

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

11. Test and build tools (not shipped in the app)
These tools are used to test or build LilaShift; their code is not
linked into the IPA and their license texts are not bundled in the
app. Each upstream retains its own license and copyright.
- pointfreeco/swift-snapshot-testing (MIT):
  https://github.com/pointfreeco/swift-snapshot-testing
  Snapshot tests for the key SwiftUI cards (GestaltXTests,
  ViewSnapshotTests). Pinned as an exact Swift Package dependency
  (1.19.7, test target only). License: MIT License, Copyright (c) 2019
  Point-Free, Inc. Not shipped in the IPA. The resolved dependency graph
  also pins swift-custom-dump 1.7.3, swift-issue-reporting 2.1.2 and
  swift-syntax 604.0.0; these remain testing/build dependencies and are
  not added as app target products.
- realm/SwiftLint (MIT):
  https://github.com/realm/SwiftLint
  Swift style and static checks, run in CI from .swiftlint.yml
  (minimal rule set). Not shipped in the IPA.

12. LilaShift 5.0.0 — Wave 1 additions (2026-11-28)
Wave 1 adds six new diagnostics/audit features (W1 device diagnostics,
W2 structured log, W3 IPA security audit, W4 MG key table, W5 network
probe, W6 file browser). The sources below were audited 2026-11-28;
no upstream source file was copied verbatim into this repository —
mechanisms were reimplemented in LilaShift's own Swift, and data tables
were transcribed or regenerated by LilaShift's own generators. Each
entry states the license and what was (and was not) taken.

- devicekit/DeviceKit (MIT, 5.10.0): https://github.com/devicekit/DeviceKit
  Identifier-to-model-name mapping (hw.machine strings such as
  iPhone18,4 → "iPhone Air") and per-model screen facts (diagonal,
  PPI, pixel resolution) transcribed into GestaltX/DeviceDiagnostics.swift
  (DeviceKitModelTable for iPhone screen facts, LilaDeviceIdentity for
  additional iPhone and iPad names, Source/Device.generated.swift blob
  b10138c73600522fd45bc2193138f1c035c60a94).
  No DeviceKit source code was copied; live readings (screen
  bounds/scale, biometrics, Low Power Mode, brightness, disk capacity)
  use public iOS APIs directly, and no DeviceKit dependency was added.
  License: MIT License; full text: DeviceKit-MIT.txt.
- Kianuni/WQGuard (MIT, v1.3.6, commit 307cf19f37864fa45bd1216bcd2ac908e92a9435):
  https://github.com/Kianuni/WQGuard
  Reimplemented design of the Mach-O parser (fat-binary slice cap,
  64-bit bounds checks, arm64/arm64e), CSBlob parser (SuperBlob magic,
  Slot 5 XML + Slot 7 DER), IPA package scanner (ZIP/ZIP64 validation,
  sandboxed extraction, Zip-Slip interception), threat catalog (rule
  IDs and pins, four-level verdict) and CVE radar structure — in
  GestaltX/IPAAuditMachO.swift, IPAAuditCSBlob.swift,
  IPAAuditScanner.swift, IPAAuditThreatCatalog.swift and
  IPAAuditCVE.swift. All 13 CVE radar CVSS scores and fix versions
  were re-verified against NVD / Apple security advisories; upstream
  scores were not used. Not ported: installed-app inventory engines,
  the lockdownd protocol stack, CSStore2/MCM forensics, proxy-client
  shields, wqguard-cli, CMS certificate-chain validation.
  License: MIT License; full text: WQGuard-MIT.txt.
- Kianuni/AppleLens (MIT, v1.2.0, commit 3e4919433ebaaa0797544603ef9e1da4ba961b4c):
  https://github.com/Kianuni/AppleLens
  Independent reimplementation of the iOS-portable subset of the
  macOS ReportLens / DiagnosticTranslator / Probe ideas — in
  GestaltX/W7AppleLensReport.swift (transparent report decoding,
  counts only), W7FaultTranslator.swift (the eight-rule fault
  translator with UAF model-download progress parsing) and
  W7EgressProbe.swift (cdn-cgi/trace lanes, QUIC h3 handshake,
  nine-endpoint TLS certificate checks) — no upstream code was
  copied. Not ported: the libproc AI radar, USB syslog_relay log
  stream, Mac unified log, MenuBar/CLI, system proxy-exception
  audit and Fake-IP verdicts (not possible inside the iOS sandbox).
  License: MIT License; full text: AppleLens-MIT.txt.
- GoldensHQ/worstgestalt (GPL-3.0 — not AGPL): https://github.com/GoldensHQ/worstgestalt
  Author: awesomenull; the worse_query escape chain is credited to
  Taj C / forcequitOS (see the upstream README "Licenses" section).
  Key-table data only. The 943-key table in GestaltX/AppleWikiKeyTable.swift
  was regenerated by LilaShift's own generator
  (scripts/generate_apple_wiki_key_table.py) from The Apple Wiki and
  verified key-by-key against upstream GestaltKeyMap.swift (943 keys,
  0 added, 0 missing). Not ported: preset pools (AGPL-sourced per
  upstream README), respring, device spoofing, bad_query backend.
  License: GNU GPL v3; full text: GestaltX-GPL-3.0.txt.
- The Apple Wiki — List of MobileGestalt keys (CC BY-SA 4.0):
  https://theapplewiki.com/wiki/List_of_MobileGestalt_keys
  Human-readable names for all 943 keys and English descriptions
  where the page provides them (671 keys; the other 272 have no
  description on the page and none was invented). Share-alike applies:
  redistributing this table requires keeping The Apple Wiki
  attribution and the CC BY-SA 4.0 statement under the same license.
- ahmadrezaei/ip-tools (MIT, main 6ea8045ba0efc40ff6168e49ddbe07338128cf60):
  https://github.com/ahmadrezaei/ip-tools
  Design of the NetCore layer reimplemented in GestaltX/W5NetworkProbe.swift:
  the ICMP echo codec (RFC 792 / RFC 4443, RFC 1071 checksum),
  unprivileged ICMP datagram socket, pinger/tracer structure and
  statistics, and the RIPEstat endpoints used (whats-my-ip,
  network-info, as-overview). No file was copied verbatim; the App
  target, BGP AS-path graph, WhoisFeature and SwiftUI views were not
  taken. Whether the unprivileged ICMP socket works inside the iOS
  27.x sandbox still needs a real-device check; a socket failure is
  reported honestly. License: MIT License; full text: ip-tools-MIT.txt.
- gewill/PingKit (MIT, design reference only — no code copied):
  https://github.com/gewill/PingKit
  The failed-send-counts-as-loss rule (adopted as .error samples in
  W5Pinger) and the local-network privacy-prompt / backgrounding notes.
  License: MIT License — see https://github.com/gewill/PingKit/blob/main/LICENSE.
- RIPEstat Data API (online data source, no code): https://stat.ripe.net/data
  Egress ASN lookup (whats-my-ip, network-info, as-overview). BGP data
  © RIPE NCC, provided through RIPEstat. Only the public egress IP is
  sent; private / CGNAT / link-local addresses are refused before any
  request. Offline lookups show the offline state with local
  measurements only.
- Kianuni/Erosion-CN (GPL-3.0, v1.0.8; splash-ad paths from v1.0.6/v1.0.7):
  https://github.com/Kianuni/Erosion-CN
  Wave 1 additions — see also entry 5 above. File-browser multi-select
  with batch share / pack-as-ZIP, split file import and recursive
  folder import with a keep-both-or-overwrite choice, streaming copy,
  container-root / metadata / ad-lock / MobileGestalt protection, and
  the splash-ad cache path table (7 apps + Taobao paths) as an
  updatable data table (W6SplashAdPathTable). Every splash-ad path is
  marked pendingVerification ("待核实") — upstream-reported, not yet
  confirmed on LilaShift's own device. Not ported: batch delete,
  ad-cache locking (0555/0444, .erosion_adlock), ad-path clearing, and
  any cross-app cleanup. License: GNU GPL v3; full text: Erosion-GPL-3.0.txt.
- kolbicz/WQFiles (GPL-3.0, main d4aae98ca01d416ea23c60a9fe5c074b5b810798):
  https://github.com/kolbicz/WQFiles
  Wave 1 additions — see also entry 10 above. Read-only cross-app
  file browsing (app list from the LaunchServices database, containers
  through LilaShift's existing ContainerAccess choke point) and
  per-app cache usage statistics. No cleanup was ported (no per-app
  clear, no "clear all"). License: GNU GPL v3; full text: GestaltX-GPL-3.0.txt.
- Kianuni/Camlo (GPL-3.0, v1.3.4, commit be573b398da45b3834cb11104748ce742e826c38):
  https://github.com/Kianuni/Camlo
  Wave 2 additions (W9 Camlo Studio). Design and parameter ranges
  reimplemented in LilaShift's own Swift — GestaltX/CamloStudio.swift,
  CamloStudioView.swift, CamloStudioCreationView.swift,
  CamloStudioLibraryView.swift and CamloTendiesInspector.swift — from
  Camlo's documented features (docs/FEATURES.md): the six morph curves
  (Curtain Rise, Burst Awaken, Silk Crossfade, Flash Morph, Holo Flip,
  AOD Gaze) with duration 0.35–1.40 s and tension 0–100%, the parallax
  depth range 25%–100% with six parallax groups, the eight particle
  styles (starfall, Tyndall, aurora, petals, snow, starburst, embers,
  fireflies), the video frame budget (12/18/24 FPS, 150-frame cap),
  the appearanceAware day/night pair, the Vision foreground-instance
  cutout, and the .tendies package X-Ray checks (canvas, CALayer
  count, LKState, transitions, textures) with Zip-Slip defense. No
  Camlo source file was copied verbatim; the particle fields are
  deterministic seeded layouts rendered with CoreGraphics, the cutout
  uses Apple's on-device Vision API, and the X-Ray reader is a
  read-only ZIPFoundation inspection. Not ported: the wallpapers/
  content, the Duo dual-screen engine, and direct PosterBoard writes
  (LilaShift exports static PNGs and a manifest JSON to Files/Photos
  only — writing to the Lock Screen is a separate second stage and
  is not done here). The 120Hz try-on preview is preview-only: no
  frame rate is measured or claimed. License: GNU GPL v3; full text:
  Camlo-GPL-3.0.txt.

13. LilaShift 5.0.0 — Wave 2 W10 AirCard (2026-11-29)
Wave 2 W10 adds three preview-only features (wallet card skin
preview, lock-screen passcode theme preview with .passthm
import/export, pairing-file structure check). The source was
audited 2026-11-28; no upstream source file was copied verbatim
into this repository — mechanisms were reimplemented in
LilaShift's own Swift, and data tables were transcribed with
their values checked against the upstream file.

- Mak5er/AirCard-iOS (MIT, v1.3.2): https://github.com/Mak5er/AirCard-iOS
  Author: Mak5er (@mak5er); the AirLift research underneath is by
  0xjohnny (@0xjohnnydev), and the MIT copyright holder is Johnny
  Franks (Copyright (c) 2026 Johnny Franks). Adapted code in
  GestaltX/W10AirCard.swift and GestaltX/W10AirCardViews.swift:
  card sizes and file names (cardBackgroundCombined@3x.png
  1536x969, @2x.png 1024x646, transit PDF), the AID → network
  prefixes (Visa / Mastercard / Amex / UnionPay / Discover / JCB),
  the keypad geometry (915x1148 grid, 305x287 cells, 225 circle
  tiles) and Latin / Russian / Ukrainian subtext tables, the
  .passthm entry naming
  (TelephonyUI-10/<lang>-<digit>-<subtext>--white[-bold].png),
  and the pairing-file sources (SideStore / LiveContainer /
  iLoader / AltStore / Jitterbug / Mac / PC). Not ported:
  RespringHelper.swift (NeoSpring, no license), the precompiled
  AirliftFFI.xcframework, LocalDevVPN, live card discovery, the
  airlift write path, and any write to Wallet, the lock screen,
  or another app's container — W10 previews and exports only.
  License: MIT License; full text: AirCard-MIT.txt.

14. LilaShift 5.0.0 — Reloc virtual-location port (2026-11-29; MFi route retired in 5.1.2 stage 2)
- Reukix/Reloc (AGPL-3.0-only, v1.0.6, commit 8946413):
  https://github.com/Reukix/Reloc
  Author: Reukix. Virtual Location: fixed pin, road / freehand route
  simulation, virtual joystick, MFi-v3 accessory GPS over iAP2 with
  NMEA injection, GPX import / export, JSON backup of places and
  routes, anti-snapback proxy rules, and a PiP-guided Location
  Services refresh. The MFi route was retired in LilaShift 5.1.2
  (stage 2): the accessory engine, the credential import and the
  Reloc page are deleted, and DVT developer simulation is the only
  virtual-location route. What remains is only the transport-free
  pieces the DVT page reuses, now in GestaltX/LocationShared/ (see
  GestaltX/LocationShared/NOTICE.md): GPX import/export (GPXCodec),
  place search (NominatimSearchClient), route geometry (RoutePoint,
  RouteWaypoint, RouteGeometry), TargetLocation, and the favorites
  store (FavoriteLocationStore). All retained files are marked
  AGPL-3.0-only. Not taken: no MFi credentials of any kind — upstream
  ships none, and this port bundles none (no .p7b / .pk8 file in the
  repository, no bundled signer). The corresponding source ships with
  this repository under the same AGPL-3.0-only terms. License: GNU
  Affero General Public License v3; full text: Reloc-AGPL-3.0.txt
  (byte-identical to the upstream LICENSE).

15. LilaShift 5.1.0 — DVT developer-simulation virtual location (2026-11-30)
- jkcoxson/idevice (MIT, idevice-ffi v0.1.68, commit c8fff6d7fb2690eaeb591ce510754effa7b1e19b):
  https://github.com/jkcoxson/idevice
  Copyright 2026 Jackson Coxson. DVT engine baseline: the Rust
  library is not vendored — GestaltX/DVTPort/FFI/build-xcframework.sh
  clones the pinned commit at build time and assembles
  IDevice.xcframework; the only checked-in upstream-derived artifact
  is GestaltX/DVTPort/FFI/IDeviceFFI.h, a hand-written reviewed subset
  of the cbindgen-generated header (DVT path only). The Swift engine
  (GestaltX/DVTPort/Core/) is LilaShift's own new work, written from
  the protocol description in records/dvt-port-audit-2026-11-30.md.
  License: MIT License; full text: idevice-MIT.txt.
- GeoPortApp/geoport-desktop (GPL-3.0, v5.0.3, commit df94568173f988545e5f6cc6695b68a3be0a429d):
  https://github.com/GeoPortApp/geoport-desktop
  Author: davesc63 / GeoPortApp. Flow order only (discover →
  developer-mode gate → tunnel probe → DVT set → hold session →
  clear); its DVT calls are stale against current pymobiledevice3
  and no GeoPort code was copied. License: GNU General Public License
  v3; full text: GeoPort-GPL-3.0.txt (byte-identical to the root LICENSE).
- doronz88/pymobiledevice3 (GPL-3.0, commit a7821be5833160bf33e4035f172f841bd41c5343):
  https://github.com/doronz88/pymobiledevice3
  Protocol logic only (RSD handshake, DTX capability handshake,
  simulateLocationWithLatitude:longitude: / stopLocationSimulation),
  re-expressed in Swift/Rust-FFI terms; no pymobiledevice3 code was
  copied. License: GNU General Public License v3; full text:
  pymobiledevice3-GPL-3.0.txt (byte-identical to the root LICENSE).
- jkcoxson/LocalDevVPN (StosVPN License, Copyright (c) 2025 SideStore Team):
  https://github.com/jkcoxson/LocalDevVPN
  https://apps.apple.com/us/app/localdevvpn/id6755608044
  Not bundled and no code reused: LilaShift only opens the external
  app via the localdevvpn://enable?scheme=gestaltx URL to connect its
  loopback tunnel (10.7.0.1). The DVT page states that the simulated
  location is developer simulation (isSimulatedBySoftware = true),
  that apps with their own location checks may refuse it, and that
  effectiveness on iOS 27.0.1 / iPhone Air is unverified. No shared
  MFi credential is bundled; DVT needs no MFi credential. See
  GestaltX/DVTPort/DVT-NOTICE.md.

16. Custom Resolution (clean-room, mechanism reference only)
- Jond-ie/ResSet27 (no declared licence for its original
  contributions, per its own NOTICES.md):
  https://github.com/Jond-ie/ResSet27
  LilaShift's Custom Resolution (GestaltX/ResolutionEngine.swift,
  GestaltX/ResolutionView.swift) copies NO ResSet27 code. Only the
  publicly documented mechanism facts are followed: the two
  integer keys `canvas_width` / `canvas_height` in
  /private/var/mobile/Library/Preferences/com.apple.iokit.IOMobileGraphicsFamily.plist,
  native size from UIScreen.nativeBounds, and write-then-read-back
  verification. The write channel (LilaShift's own hotd0g token
  channel), the preset data (compiled from published device
  specifications), the pre-write backup, the 50%–150% native band
  guard and the post-apply confirmation watchdog are LilaShift's
  own design; the reference tool has no backup, no relative band
  and no watchdog. Panel resolutions are published hardware facts,
  not code.

Not used here: Leaflet, gcoord, libimobiledevice, Feather,
SideStore, AltStore and LiveContainer code does not appear in this
tree (the app source store only reads the public AltStore source
JSON format; see "On-device app signing"); they
belong to other projects (WLOC web tooling and the LilaShift 2.0
signing/install research) and are deliberately not claimed above. The
app icon is a user-supplied photograph, and the AppMark is the app's own
mark; neither is third-party material.

LilaShift is not affiliated with Apple or any credited project. Upstream
sandbox-escape OS support is not a guarantee that the MobileGestalt
system cache is writable, or that capability flags produce working
hardware features. A verified file write does not prove a feature works.


## Network Hub dependencies

- **Yams 6.2.2** (<https://github.com/jpsim/Yams>), commit `a27b21e0c81c5bf42049b897a62aaf387e80f279`. Copyright (c) 2016 JP Simard. MIT license in [Yams-MIT.txt](GestaltX/Licenses/Yams-MIT.txt).
- **LibYAML** (<https://github.com/yaml/libyaml>), as included in that same commit of Yams. Copyright (c) 2006–2016 Kirill Simonov and 2017–2020 Ingy döt Net. MIT license in [LibYAML-MIT.txt](GestaltX/Licenses/LibYAML-MIT.txt).
- **sing-box v1.14.11** (<https://github.com/SagerNet/sing-box>), commit `dd41fd809165ededc39f55d8017713cc7a223b30`. Copyright (C) 2022 by nekohasekai. License: GPL-3.0-or-later with the upstream naming condition; full text in [sing-box-GPL-3.0-or-later.txt](GestaltX/Licenses/sing-box-GPL-3.0-or-later.txt). Corresponding source: <https://github.com/SagerNet/sing-box/tree/dd41fd809165ededc39f55d8017713cc7a223b30>. LilaShift is an independent project: it is not affiliated with, and is not endorsed by, sing-box or SagerNet, and the sing-box name is used only to identify this upstream component.
- **Corresponding source (Network Hub Packet Flow core)**: the core shipped in the IPA is built from this repository's `NetworkHubTunnelCore/` source plus sing-box v1.14.11 at commit `dd41fd809165ededc39f55d8017713cc7a223b30` (<https://github.com/SagerNet/sing-box/tree/dd41fd809165ededc39f55d8017713cc7a223b30>); the full source-availability statement, including how to match a distributed version to its Git commit and the build instructions, is in [docs/CORRESPONDING-SOURCE.md](docs/CORRESPONDING-SOURCE.md).


## On-device app signing

- ZSign (zhlynn), MIT, https://github.com/zhlynn/zsign/tree/9299685bab7ef99827e06e5dfda93af747386590
  The build imports the signing library only. Apple framework includes, cleanup of signing objects, exact bundle matching, the provisioning-profile (provider) loading migration and removal of the desktop requirements printer are maintained in SigningEngine/prepare.py. The bridge (SigningEngine/Sources/ZSignBridge, LilaShift's own code) additionally sets each asset's application-identifier match key to the component that asset signs before signing, so the exact matcher also hits wildcard-issued and single-profile-reused assets; the vendored sources themselves are not changed by this. License: ZSign-MIT.txt.
- OpenSSL 3.6.5, Apache-2.0, https://github.com/openssl/openssl/tree/openssl-3.6.5
  XCFramework distribution: https://github.com/krzyzanowskim/OpenSSL/tree/0a6149bff4fb00921ce0ec1811f726b166638095. License: OpenSSL-Apache-2.0.txt.
- isideload (nab138), MIT, https://crates.io/crates/isideload
  Research reference only for the free Apple ID signing flow in
  SigningEngine/Sources/SigningEngine/AppleIDSigning.swift: anisette v3
  provisioning message names, GrandSlam field names and Xcode developer
  service action/parameter names were cross-checked against its public
  documentation. The Swift implementation is original; no isideload
  code is copied or linked. AltStore, SideStore and Feather are not
  used and no AGPL code was ported.
- App source store (GestaltX/AppStore/, original LilaShift code,
  GPL-3.0-only): subscribes to the public AltStore source JSON
  format (apps.json) and follows the subscribe -> browse ->
  download -> sign -> install -> auto-update product flow also
  seen in Feather (GPL-3.0) and BatSign (licence unverified, so
  idea only). AltStore itself is AGPL-3.0. Per-file check
  2026-12-21: no upstream code, assets or text were copied; the
  parser, update planner and UI are original. Source-listed apps
  belong to their own authors and are not bundled.

5.7 development modules
-----------------------
RoutePlaybackEngine, JoystickView, NetworkDoctor, SideloadUpdateTracker
and NextFeaturesTests retain AGPL-3.0-only. The license text is included
in GestaltX/Licenses/Reloc-AGPL-3.0.txt. The project source, integration
changes, and build scripts are available at
https://github.com/fafa888uk/LilaShift-3.0/tree/codex/5.7.0-aurora

## Facet transplant (5.7 development)

- **Facet v0.2.3** (bundled code, GPL-3.0) — Copyright (C) 2026 huami.
  Source: https://github.com/huami1314/Facet/releases/tag/v0.2.3
  License: GNU GPL v3; full text:
  GestaltX/Licenses/GestaltX-GPL-3.0.txt (identical to LICENSE).
  Transplanted into GestaltX/Facet/: Access/Hotd0gShim.{h,m},
  Access/StatusBar.{h,m}, Core/Hotd0g.swift, Core/PlistStore.swift,
  Core/BinaryPlist.swift, Core/StoredFile.swift, Core/SpringBoard.swift,
  Core/StatusBarStore.swift, Core/StatusBarArchive.swift,
  Core/IconThemeStore.swift, Core/BadgeStore.swift, Core/CardStore.swift,
  Core/WalletCard.swift, Core/Skins.swift, App/StatusBarTool.swift,
  App/IconThemeTool.swift, App/BadgeTool.swift, App/WalletCardTool.swift,
  App/NeoSpringView.swift, and App/FacetGlass.swift (Facet's
  LiquidGlass.swift). App/FacetBackupsView.swift is Facet's
  BackupsView cropped to the four transplanted modules (wallet card
  face, custom icons, app badges, status bar); App/FacetModule.swift
  is LilaShift's integration layer (availability gate, shared models,
  wallet model trimmed from Facet's AppModel). Core/FacetSupport.swift
  carries Facet's FacetLog core and LineCollector. NeoSpringView is
  adapted from Nouvborne/Ketamine's GPL-3.0 respring implementation
  (original WebKit technique: neonmodder123; Swift implementation:
  skadz108; https://github.com/rooootdev/neospring). Facet's own
  notices credit, for this layer:
  hotd0g by Simon Münch (lostfnm), GPL-3.0,
  https://github.com/lostfnm/hotd0g (the shim is based on it; see the
  copyright header in Hotd0gShim.{h,m}); AirBeep by LinkPass888,
  GPL-3.0, https://github.com/LinkPass888/AirBeep (hotd0g shim
  structure; Facet's call-recording tone paths and silent audio assets
  were NOT transplanted); NeoSpring / Ketamine, GPL-3.0 (see above);
  Nugget by leminlimez and GoldenNugget by GoldensHQ, AGPL-3.0
  (verified against both repositories' LICENSE files, 2026-12-15;
  Facet's own notice does not state their license),
  https://github.com/leminlimez/Nugget and
  https://github.com/GoldensHQ/GoldenNugget — reused material is
  limited to the status-bar override struct layout (Access/StatusBar
  {h,m}), SpringBoard preference key names/domains
  (Core/SpringBoard.swift), and iOS 27 archive layout/defaults
  (Core/StatusBarArchive.swift); no Nugget/GoldenNugget code is copied
  verbatim. AGPL-3.0 material is combined with this GPL-3.0 work under
  GPLv3 section 13; the AGPL-3.0 full text ships as
  GestaltX/Licenses/Reloc-AGPL-3.0.txt. No TrollStore (.tipa)
  entitlement material is bundled.
- **Facet v0.2.6** (bundled code, GPL-3.0) — Copyright (C) 2026 huami.
  Source: https://github.com/huami1314/Facet/releases/tag/v0.2.6
  License: GNU GPL v3; full text:
  GestaltX/Licenses/GestaltX-GPL-3.0.txt (identical to LICENSE).
  The Control Center controls (iOS 18+ ControlWidget) are adapted
  from Facet v0.2.6 Sources/App/BadgeIntents.swift and
  Sources/Widgets/FacetWidgets.swift: GestaltX/Facet/App/
  BadgeIntents.swift carries the shared badge / SpringBoard App
  Intents (compiled into both the app and the extension, with the
  respring request re-routed through an App Group flag the app
  consumes, since the extension process cannot present the
  NeoSpring view), and the LilaShiftWidgets extension target
  (LilaShiftWidgets/LilaShiftWidgets.swift) carries the three
  ControlWidget buttons — clear badges and respring, clear all
  badges, refresh SpringBoard — running those same intents with
  the Facet core sources above (BadgeStore / Hotd0g / Hotd0gShim /
  GXHotd0gAccess) compiled into the extension, so the controls
  reuse the app's existing write paths instead of a second
  implementation.

- **Facet v0.4.12** (bundled code, GPL-3.0) — Copyright (C) 2026 huami.
  Source: https://github.com/huami1314/Facet/releases/tag/v0.4.12
  License: GNU GPL v3; full text:
  GestaltX/Licenses/GestaltX-GPL-3.0.txt (identical to LICENSE).
  Font computation layer only, transplanted into GestaltX/Facet/Core/:
  FacetFontSubset.{h,m} (on-device TrueType subsetter: splits one
  multi-script font per writing system — latin / han / japanese /
  korean — and carries the font-editor transforms, glyph scale and
  line-gap scale) and FontPatcher.{h,m} (adapts an ordinary font to a
  system font's identity and metrics: fvar/STAT/names, units-per-em
  scaling). Both are pure computation over in-memory font data. The
  four system-font name tables HiraginoKakuGothic-names.json,
  AppleSDGothicNeo-names.json, CJKSymbolsFallback-names.json and
  PingFangUI-names.json are data extracts of the corresponding iOS
  system fonts' `name` tables (see
  GestaltX/Facet/Core/FontNameTables-SOURCE-NOTE.md). GestaltX/Facet/Core/
  FacetFontEngine.swift is LilaShift's Swift bridge over the two
  engines. NOT transplanted: SystemFontTool's apply path,
  SystemFontPorter, FacetKRWFile and the Terminus/RemoteCall write
  channels — prepared fonts cannot be installed into the system
  slots from this port, and no surface may claim otherwise.

## APFS staging vault (2026-12-29)

- **3106 v3.2.14** (mechanism reference, GPL-3.0) — QuinnTangO/3106.
  Source: https://github.com/QuinnTangO/3106/releases/tag/v3.2.14
  License: GNU GPL v3; full text:
  GestaltX/Licenses/GestaltX-GPL-3.0.txt (identical to LICENSE).
  The staging-vault transaction policy — clonefile CoW
  staging, a pre-replace backup sibling, read-back
  verification and residue recovery — reimplemented as
  GestaltX/APFSStagingVault.swift against LilaShift's own
  file channels. No 3106 code is copied verbatim; the backup
  sibling suffix and all copy are LilaShift's own.

- **3106 v3.2.14 route plan** (policy reference, GPL-3.0) —
  QuinnTangO/3106, itself aligned with Erosion-CN v1.0.19
  (Kianuni, GPL-3.0). The per-path route discipline for
  hotd0g file grants (Library local-carrier only, Containers
  and Media Photos only, other mobile paths local-swap then
  bookmark then fid; MobileGestalt's directory excluded) is
  implemented as GestaltX/Hotd0gPathPolicy.swift.

## Watch cross-version pairing (2026-12-29)

- **Facet v0.2.6** (write-set transplant, GPL-3.0) — Copyright (C) 2026 huami.
  Source: https://github.com/huami1314/Facet/releases/tag/v0.2.6
  License: GNU GPL v3; full text:
  GestaltX/Licenses/GestaltX-GPL-3.0.txt (identical to LICENSE).
  The NanoRegistry pairing-compatibility write set — the five
  keys `maxPairingCompatibilityVersion`,
  `minPairingCompatibilityVersion`,
  `minPairingCompatibilityVersionWithChipID`,
  `minQuickSwitchCompatibilityVersion` and
  `IOS_PAIRING_EOL_MIN_PAIRING_COMPATIBILITY_VERSION_CHIPIDS`
  in `com.apple.NanoRegistry`, with per-key first-write
  snapshots and key-scoped restore — implemented as
  GestaltX/R2WatchPairing.swift over the already-transplanted
  PlistStore (which gained the `nanoRegistry` domain case).
  The tool page, copy and read-back verification are LilaShift's
  own; no other Facet v0.2.6 material is bundled.

## Splork — MobileGestalt cache token route (experimental, 2026-12-22)

- splork by huami1314, GPL-3.0-only,
  https://github.com/huami1314/splork (commit 316686f, imported
  2026-12-22). `GestaltX/Splork/CacheTokenAccess.{h,m}` carries
  splork's MobileGestalt cache read/write actions (read cache info, a
  reversible read/write self-test, writing the CacheExtra region code
  `h63QSdBCiT/z0WU6rdQv6Q` with first-write backup and full readback,
  and restoring that backup). No other CacheExtra key is written
  through this route, and a verified file write is not, by itself,
  evidence that any feature has taken effect.
- Token acquisition and the iOS 27.3+ parent grant:
  `GestaltX/Splork/GXMGTokenAccess.{h,m}` and
  `GestaltX/Splork/GXHotd0gAccess.{h,m}` imported from GestaltX 1.2.4
  by huami1314, GPL-3.0-only, https://github.com/huami1314/GestaltX
  (build 12230121; the 1.2.0 import of 2026-12-22 was refreshed to
  the 1.2.4 baseline in the 6.4.13 full-source audit, under the
  user's explicit approval to process that source). Splork's own
  cache-token implementation (commit 316686f, above) is retained
  for reference; the live route runs through this GestaltX
  backend, which superseded it. GXMGTokenAccess issues a
  containermanagerd type3 sandbox token for the MobileGestalt cache
  directory using only an ordinary signed App Group: legacy
  Library/Caches symlink query (class 7 / part 3, flags 0x8100000000)
  on iOS ≤ 27.2, and on iOS 27.3+ — where
  `-canonicalURLForPart:partDomain:error:` canonicalisation defeats
  the legacy symlink — a single-App-Group symlink-swap race
  (flags 0xA300000000) after GXHotd0gAccess grants the App Group
  parent directory (direct bookmark first, then the
  PhotosFileProvider traversal and LocalStorage fid channels).
  This replaces the earlier `SplorkParentGrant` adapter that routed
  splork's parent grant through LilaShift's Facet `hd_grant_path()`;
  the adapter is removed. Port adaptations are wiring only, each
  noted in the file headers: GXHotd0gAccess.m drops the unused
  `GXProbeShim.h` import, and GXMGTokenAccess.m's imports of
  `GXCacheDirectory.h` / `GXEntitlementsReader.h` resolve to
  LilaShift's already-vendored copies (GXCacheDirectory byte-identical
  to GestaltX 1.2.0's; the reader provides the same usableAppGroups
  contract). The route additionally needs
  `com.apple.developer.siri` in the signing profile or the
  VoiceShortcuts mach-lookup exception (declared in the app
  entitlements) for the hotd0g connection on iOS 27.3+.
- Built on: hotd0g by Simon Münch (lostfnm), GPL-3.0,
  https://github.com/lostfnm/hotd0g (commit 74196365) — sandbox-escape
  research underlying splork, GestaltX's backend above, and
  LilaShift's existing Facet shim.
- App Group container query / legacy symlink technique: worse_query by
  Taj C (forcequitOS), GPL-3.0, https://github.com/forcequitOS/worse_query
  (already vendored in LilaShift for the Tier-C lease path).
- Unified MobileGestalt token route and hotd0g integration lineage:
  GestaltX by huami1314, GPL-3.0, https://github.com/huami1314/GestaltX
  (LilaShift's upstream).
- GPL-3.0 full text: see `GestaltX/Licenses/GestaltX-GPL-3.0.txt`
  (already bundled) and the LICENSE file in the splork repository.

## App Liquid Glass (WeChat/QQ experiment switches, 5.7 development)

- **WCLab** (research reference and reused format facts, GPL-3.0-only) —
  Copyright (C) 2026 huami1314 (huamidev).
  Source: https://github.com/huami1314/WCLab (checked at
  f4ca825b49b75d0740f8d4f3a7c52d79ee79e2e8, 2026-12-19).
  License: GNU GPL v3; full text: GestaltX/Licenses/GestaltX-GPL-3.0.txt
  (identical to LICENSE). The WeChat mmexpt cache layout
  (Library/WechatPrivate/<account>/mmexpt/exptappkey.cache +
  exptappitem.cache), the Liquid Glass experiment key
  clicfg_ios26_redesign_enabled, the synthetic-exptId range and the
  lock-after-write behaviour were cross-checked against WCLab's
  WCLabExptEngine/WCSandbox. No WCLab code is copied:
  GestaltX/Facet/AppGlass/WeChatExptEngine.swift is an original Swift
  reimplementation of the format, and container access reuses
  LilaShift's existing Facet hotd0g channel.
  Phase-2 WeChat Lab (2026-12-20) additionally transcribes the
  feature ids, experiment keys/values, categories and
  Simplified-Chinese/English copy from WCLab's
  Sources/Resources/WCLabFeatures.json at the same commit into
  GestaltX/Facet/AppGlass/WeChatLab.swift (reused data, GPL-3.0;
  per-file check: every upstream Swift file carries an SPDX
  GPL-3.0-only header and the repository LICENSE is GPL v3).
  The manifest is built in; upstream's unsigned remote JSON is
  not fetched. Store/view code is LilaShift's own.
- **LiquidGlassHelper** (research reference, GPL-3.0) — by zhosix.
  Source: https://github.com/zhosix/LiquidGlassHelper (checked at
  e6a8d0c536c25a6dc73dce836e423e3b4d7a5de7, 2026-12-19).
  License: GNU GPL v3 (full text as above). The WeChat key and the QQ
  preference key qq_liquid_glass_enabled_<uin> in
  Library/Preferences/com.tencent.mqq.plist were cross-checked
  against it. No code is copied.
  60000015: the Douyin writer (GestaltX/Facet/AppGlass/
  AppGlassDouyin.swift) implements the same AWEStorage mechanism
  this project documents for TikTok — UNIFYTABLE rows under domain
  com.aweme.AWEStorage.foundation, the 30 Aweme liquid-glass
  experiment keys, ttzip/bplist block handling and the lg_lock_*
  anti-revert triggers — re-implemented in LilaShift's own store
  idiom against Douyin's container (Douyin and TikTok share the
  Aweme storage stack; Douyin's glass UI behind these keys is
  shipping on real devices). Its vendored single-file Zstandard
  decompressor (Sources/Vendor/zstddeclib.c) is compiled into
  LilaShift as GestaltX/Facet/AppGlass/Vendor/zstddeclib.c for
  ttzip unwrapping; zstd is Copyright (c) Meta Platforms, Inc.
  and affiliates, dual-licensed BSD/GPLv2, and the BSD-style
  license is selected.
- **GlassForSlabs** (research reference, GPL-3.0) — by VincentGan260.
  Source: https://github.com/VincentGan260/GlassForSlabs (checked at
  ce11e14ee4f40572efba494d5b8e4ecf70330bdb, 2026-12-19).
  License: GNU GPL v3 (full text as above). The multi-app catalog
  facts (Weibo WBAB2 dictionaries and version invalidation,
  Taobao, Xiaohongshu, Bilibili, X TFSFeatureSwitches
  overrideConfig, WeCom MemoryMappedKV append format, QQ
  preference/gray keys and trusted account sources) and the
  WeChat snapshot/lock/restore workflow were cross-checked
  against it (re-checked 2026-12-20 for the Weibo/X/WeCom/QQ
  writers). No code is copied; the writers in
  GestaltX/Facet/AppGlass/ and GXAppGlassArchivePatch.{h,m} are
  independent implementations. (Douyin was read-only probe only
  at that check; its writer landed in 60000015 — see the
  LiquidGlassHelper entry above.)
  Phase-2 batch status/restore (2026-12-20,
  GestaltX/Facet/AppGlass/AppGlassBatch.swift) is LilaShift's
  own code over those writers; per-file check at ce11e14: the
  repository LICENSE is GPL v3 (README: GPL-3.0-or-later) and
  no upstream file is copied.
  **Update (2026-12-26, upstream port):** the statement above
  covered the state through 60000020. On branch
  port/upstream-glass-20261226, code from GlassForSlabs v2.2
  (checked at 36bb555, 2026-12-23) IS now copied, under GPL:
  GestaltX/Facet/AppGlass/Upstream/ZBTikTokStore.m and
  TikTokCodec.{h,m} — the Aweme five-point liquid-glass writer
  originally written for TikTok in GlassAssistant 2.0.0/2.1.0
  (ssdsl0126, GPL-3.0-or-later, based on WCDuoGlass) and
  integrated by GlassForSlabs — are ported with their upstream
  headers intact and retargeted at Douyin
  (com.ss.iphone.ugc.Aweme, same Aweme storage stack); the
  porting notes inside ZBTikTokStore.m list every adaptation.
  GestaltX/Facet/AppGlass/Upstream/ZBGlassCompat.{h,m} is the
  LilaShift-written compatibility layer for upstream's
  ZBBackend/ZBStoreCommon helper surface (a handful of helper
  functions are carried over verbatim from those files, marked
  in ZBGlassCompat.m; the container/grant backend itself is
  LilaShift's, over Facet's Hotd0gShim).
  **TikTok update (2026-12-30):** the TikTok catalog entry
  (com.zhiliaoapp.musically) no longer routes through the
  ported store. GestaltX/Facet/AppGlass/AppGlassTikTok.swift
  is a native LilaShift implementation written from the
  storage-format facts recorded here and in the 2026-12-26
  survey (UNIFYTABLE rows and the nested two-subkey group,
  the FvS1 chunk/__metadata envelope and its sizes state
  machine, the bplist00 / ttzip01+zstd record wrappers); no
  upstream code is used by that file. The ported store above
  remains in tree as the Douyin route's writer. The native
  writer's ttzip re-wrap uses the same vendored zstd 1.5.7
  (BSD, LICENSE in GestaltX/Facet/AppGlass/Upstream/Vendor/
  Zstd/) for compression as well as decompression.
  **Xiaohongshu update (2026-12-26, same branch):**
  GestaltX/Facet/AppGlass/Upstream/ZBXHSStore.m from the same
  GlassForSlabs v2.2 is also ported (configCenter JSON + MMKV
  v3 dual-write kept consistent, device-family prefix model
  matching, global / phone profiles, legacy-lock cleanup; its
  config profiles derive from RedGlassSwitch's published
  activation-profile / phone-profile, GPL-3.0). AppGlassStore's
  Xiaohongshu status / enable / restore route through it
  whenever its inspection can read the config (the toggle maps
  to its phone-profile mode 1, matching the profile
  LilaShift's own writer already shipped), with the earlier
  Swift writer kept as fallback.
  **QQ update (2026-12-26, same branch):**
  GestaltX/Facet/AppGlass/Upstream/ZBQQStore.m from the same
  GlassForSlabs v2.2 is also ported (preference key
  qq_liquid_glass_enabled_<uin> as the main switch plus the
  UnitedConfig MMKV v5-7 dual-write with CRC-checked codec and
  per-account baseline backups); AppGlassStore's QQ status /
  enable / restore route through it whenever it can reach the
  QQ container, with LilaShift's earlier Swift writer kept as
  the fallback for containers its metadata scan cannot find.
  The writer's vendored
  single-file Zstandard library (facebook/zstd 1.5.7, BSD,
  GestaltX/Facet/AppGlass/Upstream/Vendor/Zstd/, LICENSE
  included) is compiled in as well and replaces the decode-only
  zstddeclib.c previously vendored under
  GestaltX/Facet/AppGlass/Vendor/ (removed; LilaZstd.h's
  decompression declarations are now satisfied by the full
  library).
  **Douyin correction (2026-12-26, same branch):** the ported
  TikTok writer was recalibrated against GlassAssistant
  (ssdsl0126, GPL-3.0-or-later,
  https://github.com/ssdsl0126/GlassAssistant) — the upstream
  project the GlassForSlabs writer derives from — using its
  real-device iteration notes (persistDataKey is the record
  the reader actually adopts; the FvS1 chunk/__metadata
  format and sizes state machine), following the Douyin-
  native open-source survey of 2026-12-26. The writer now
  syncs landing points by existence (persistDataKey
  mandatory; groupData / settings / ab_chunk synced only
  when present), keeps empty-placeholder and entirely
  missing groupData rows untouched instead of refusing the
  whole operation, and LilaShift's legacy 30-flat-key sqlite
  writer is retired (its key table was LiquidGlassHelper's
  TikTok inference, with no Douyin-side evidence).
  GlassAssistant is registered here as the origin and
  calibration source of the Douyin writer; no code beyond
  the GlassForSlabs port's existing TikTokCodec lineage was
  copied in this correction.
  Per-file check (2026-12-19): the three repositories' LICENSE files
  are GPL v3, their source headers are GPL-3.0-only or unmarked
  under the repository license, and no AGPL or unlicensed material
  from them is used. WeChat, QQ and the other named apps are
  trademarks of their owners; LilaShift is not affiliated with them
  and does not inject into or re-sign their apps.
  **Dianping / JD update (2026-12-26, same branch):**
  GestaltX/Facet/AppGlass/Upstream/ZBDPStore.{h,m} and
  ZBJDStore.{h,m} are ported from blzs Glass Assistant
  (xiaotong123520/blzs, GPL-3.0-or-later) — its DianpingGlassStore
  (itself a port of GlassForSlabs' ZBDPStore) and JDGlassStore
  (from GlassForSlabs' ZBJDStore) — with upstream file headers
  retained. Key names, file paths and write algorithms are
  upstream's; the container/grant/file helper surface (blzs
  GlassPortCommon GP*) is mapped onto LilaShift's ZBGlassCompat
  equivalents (ZBResDict/ZBFailDict/ZBDiscover/ZBWithContainer
  added there for these two stores), and the container handed to
  each store is first verified by AppGlassStore's
  MCMMetadataIdentifier-matched discovery, which closes the
  container-identity gap the blzs Dianping port noted. Dianping
  writes the Halo archive key enable_home_liquid_tabbar and
  freezes the file; JD writes its three landing points (theme
  plist, gray plist, preference) as one transaction.
  **Meta family update (2026-12-26, same branch):**
  GestaltX/Facet/AppGlass/AppGlassMetaOverrides.swift ports
  GlassAssistant's (ssdsl0126, GPL-3.0-or-later)
  FacebookOverrides / InstagramOverrides / MessengerOverrides
  merge-and-restore structs and the FacebookMapping adminMc
  validator with their semantics intact (only the managed
  group/parameter is touched; other groups keep current
  values; restore merges the baseline parameter back).
  AppGlassMeta.swift is LilaShift's glue over them: AppGroup
  container discovery by metadata identifier, the mapping
  validation gate before Facebook writes, per-account
  Instagram handling, first-write snapshots with an
  absent-file sentinel, and read-back-verified writes.
  Facebook's upstream evidence is Frida-side only (no
  full-package device record); the catalog does not claim
  device verification for it.
  **YouTube update (2026-12-26, same branch):**
  GestaltX/Facet/AppGlass/Upstream/ZBYTStore.{h,m} is ported
  from blzs Glass Assistant's YouTubeGlassStore (itself a port
  of GlassForSlabs' ZBYouTubeStore, GPL-3.0-or-later), file
  header retained in adapted form. It patches only the two
  experiment flags (enableLiquidGlassEffect /
  liquidGlassEffectStyle) inside YouTube's cold-config
  BlobStore archive — player components only; the home tab
  bar does not read these flags and the catalog copy says so.
  The GP* helper surface is mapped onto ZBGlassCompat as with
  the Dianping/JD stores, and the Swift glue resolves the
  container through AppGlassStore's metadata-verified
  discovery first.
  **Probe mode and Xiaohongshu increments (2026-12-26, branch
  port/r2-blzs):** GestaltX/ProbeCatalog.swift,
  GestaltX/ProbeStore.swift, GestaltX/ProbeHotUpdate.swift and
  GestaltX/ProbeView.swift implement the probe mode (read-only
  scan with transactional boolean flips, deep raw-byte scan,
  experimental guessed-key writes, hot-updatable schemes and the
  130-app probe directory) as original Swift code written against
  the data facts — key names, scan limits, candidate-key tables,
  conflict-key exclusions, scheme key tables and the remote
  config shape — published by blzs Glass Assistant
  (xiaotong123520/blzs, GPL-3.0-or-later), GlassAssistant
  (ssdsl0126, GPL-3.0-or-later) and LiquidGlassHelper (zhosix,
  GPL-3.0). GestaltX/XHSGlassExtras.swift and the bundled
  GestaltX/XHS-activation-profile.json /
  GestaltX/XHS-phone-profile.json carry the Xiaohongshu profile
  key tables cross-checked between GlassForSlabs
  (VincentGan260, GPL-3.0), LiquidGlassHelper and RedGlassSwitch
  (anothermio-pixel, GPL-3.0; backup package format, transaction
  and device-mapping facts), with XHSDuoGlass (GPL-3.0) as a
  cross-check source for the 34-key subset. The probe diagnostic
  export (GestaltX/ProbeDiagnosticsExport.swift) follows the
  diagnostics export design documented by blzs (GPL-3.0-or-later)
  and is merged into LilaShift's existing diagnostics centre.
- **Drift / Pocket Poster** (research reference for video wallpaper
  generation, checked 2026-12-20) — Drift by soci-art (AGPL-3.0,
  https://github.com/soci-art/Drift) and Pocket Poster by
  leminlimez (GPL-3.0, https://github.com/leminlimez/Pocket-Poster).
  Only interoperability format facts were cross-checked: the
  CollectionsPoster descriptor layout, CAML keyframe loop structure
  and Wallpaper.plist/userInfo field names. No code and no template
  bytes are copied; GestaltX/CamloVideoWallpaper.swift generates
  every file with its own Swift code.
- **ForceDuoApp** (research reference for Duo full-screen
  adaptation, GPL-3.0) — by 34306.
  Source: https://github.com/34306/ForceDuoApp (checked
  2026-12-20, version 2.1).
  License: GNU GPL v3 (full text as above), the same license as
  LilaShift. Only interoperability format facts were
  cross-checked: the CoreServicesStore v2 header and hash
  tables, the verified 592/604/608-byte Bundle record layouts
  and field offsets, the recorded SDK version triple, the
  uint16 store checksum at offset 6 and its validation through
  the CoreServicesStore framework. No code is copied;
  GestaltX/Facet/Duo/DuoAdaptationEngine.swift,
  DuoAdaptationView.swift and GestaltX/GXDuoStoreChecksum.m are
  independently implemented and stricter than upstream (unknown
  layouts refused, natively adapted apps never written back to
  a guessed legacy SDK). Access uses LilaShift's existing
  hotd0g channel; no new sandbox escape is added. iPhone Duo
  and Douyin are trademarks of their owners; LilaShift is not
  affiliated with them and does not modify or re-sign their
  apps.

- Yoroin/GlobalRefresh-PiP (no license file found 2026-12-20):
  only the transparent-PiP high-refresh idea was cross-checked;
  no code copied. GestaltX/GlobalRefreshView.swift is an
  independent clean-room implementation on public AVKit API.
  The 58000048 three-mode switch (video-call / playback /
  minimal low-frame) is clean-room code; mode A aligns the
  publicly documented parameter facts of the upstream default
  combination (300x0.1pt, clear non-opaque content at full
  alpha, 30 fps changing content) after the legacy scheme
  failed on device. No source code was read or copied.

- Nugget (leminlimez, AGPL-3.0): thermalmonitord disabled.plist
  key and MobileAsset tvOS-seed OTA-block keys cross-checked
  2026-12-20; GestaltX/SystemTweaksView.swift is an independent
  implementation, no code copied.

- SigCheck (MIT, via hjbbn146/vellum; Vellum is not fully open
  source and no closed module is copied): signing-health check
  idea cross-checked 2026-12-20; implementation independent.

- **MiniWatts** (research reference and reused format facts,
  Apache-2.0) — Copyright 2026 ZhaoHe Studio, by ResistanceTo.
  Source: https://github.com/ResistanceTo/MiniWatts (checked at
  f39623f, 2026-12-20). License: Apache License 2.0; full text:
  GestaltX/Licenses/MiniWatts-Apache-2.0.txt. Per-file check: no
  SPDX headers in upstream Swift files; the repository LICENSE
  is Apache-2.0 and its NOTICE credits ios-charging-monitor
  (ChargeSpeed, MIT, Greg Wilson) for the dlsym/IOKit method.
  Only interoperability facts were used: resolving
  IOPSCopyExternalPowerAdapterDetails / IOPSCopyPowerSourcesInfo
  with dlsym, the UsbHvcMenu/UsbHvcHvcIndex PD profile fields,
  the 0xFFFF placeholder entry, and that adapter voltage x
  current is a negotiated ceiling, not live power. No MiniWatts
  code is copied; GestaltX/BatteryPowerDiagnostics.swift and
  BatteryPowerView.swift are LilaShift's own. Since build 58000053
  the reader also samples selected HID PMU and charger sensors for
  cell and input power and temperature, following the approach
  credited to ChargeSpeed (https://github.com/gregsramblings/ios-charging-monitor,
  MIT) and MiniWatts (Apache-2.0). The full upstream sensor array,
  widgets and Live Activities are not included.

- **AirBeepSwap** (research reference, GPL-3.0) — by FlechazoPh.
  Source: https://github.com/FlechazoPh/AirBeepSwap (checked at
  eeb1c24, 2026-12-20). License: GNU GPL v3 (full text as
  above). Per-file check: no SPDX headers in upstream Swift
  files; the repository LICENSE is GPL v3 and its About page
  credits AirBeep (LinkPass888, GPLv3) and airlift MIT
  research. Only the product idea was used: user-audio custom
  disclosure-tone replacement with waveform preview.
  GestaltX/Facet/Core/CustomCallTone.swift is LilaShift's own
  conversion (original format + exact frame count) over the
  existing CallToneStore backup/restore; no code or audio
  assets are copied.

- **Placard** (research reference, GPL-3.0) — by frs0n.
  Source: https://github.com/frs0n/placard (checked at 7f470dd,
  2026-12-20). License: GNU GPL v3 (full text as above);
  upstream README states incorporated code retains its upstream
  license. Per-file check: no SPDX headers in upstream Swift
  files; repository LICENSE is GPL v3. Only the product ideas
  were used: installed-wallpaper inventory and a configurable
  community catalog. GestaltX/WallpaperCatalogIncrement.swift
  and WallpaperCatalogView.swift are LilaShift's own; the
  catalog source is off by default, user-configured HTTPS
  only, packs are validated with the existing tendies
  inspector, and no third-party wallpaper assets are bundled
  (artwork copyright stays with creators).

- **Samae** (research reference and reused format facts,
  GPL-3.0) — by Mikasa-san. Source:
  https://github.com/Mikasa-san/Samae (checked at 307bdaa,
  2026-12-21). License: GNU GPL v3 (full text as above).
  Per-file check: the repository LICENSE is GPL v3 and the
  Swift files examined (KeypadThemeStore, DialerThemeStore,
  IconThemeStore, IconThemeRepoBrowser, DialerThemeTool)
  carry SPDX GPL-3.0-only headers; Samae's own
  THIRD_PARTY_NOTICES.md credits Facet (huami), hotd0g,
  blobswap, NeoSpring, AirBeep and Nugget, and bundles
  ZIPFoundation (MIT, already credited above). Only
  interoperability facts and product ideas were used: the
  TelephonyUI passcode-cache locations and digit-file naming,
  whole-desktop presets (layout + applied icon theme), and
  the Cowabunga-format online icon-theme repository shape
  with its default public source. GestaltX/SamaeBeauty/ is
  LilaShift's own implementation over its existing Facet
  hotd0g / blobswap channel and container lease; no Samae
  code or assets are copied, and no third-party theme
  artwork is bundled (downloaded theme copyright stays with
  its creators, credited in the list from the source JSON).
  Line B addition (2026-12-29): the storage-class grant
  shape — a dedicated forced grant for the WebClips root
  with a 20-second denial cooldown, in the shape of Samae's
  grantStorageClassPath — is reimplemented as
  Hotd0g.grantStorageClass in GestaltX/Facet/Core/Hotd0g.swift
  and used by the Samae home-preset restore path; no Samae
  code is copied.
  Line F2 addition (2026-12-29): the preference-key batch
  catalog. The key tables of Samae's SpringBoard.swift
  (SBTweak catalog) and SoftwareUpdateCatalog.swift were
  extracted key-by-key — key names, target domains, value
  kinds, slider ranges and descriptions — and re-expressed
  as data in GestaltX/Facet/Core/KeyCatalogSU.swift (the
  full software-update directory: 111 keys in 10 groups) and
  GestaltX/Facet/Core/KeyCatalogSystem.swift (Photos 21,
  Settings 16, Phone 19, Developer 11 and 49 further system
  keys). The rendering, staging, backup, read-back and
  restore mechanism (KeyCatalog.swift, KeyCatalogView.swift)
  is LilaShift's own code over its existing PlistStore; keys
  already carried by the Facet SpringBoard catalog and the
  whole iOS 27.3 experimental segment of the source catalog
  were deliberately not duplicated.
- **Signer** (design reference, MIT) — by llamajose.
  Source: https://github.com/llamajose/signer (checked
  2026-12-21). License: MIT (full text in
  GestaltX/Licenses/Signer-MIT.txt). Only the product idea
  was used: sign-time options that enable 120 Hz, request
  increased memory, edit Info.plist and batch rename /
  re-icon apps while signing. LilaShift's implementation
  (SigningEngine/SigningEnhancements.swift and
  GestaltX/Signing/SigningEnhanceView.swift) is independent;
  no Signer code or assets are copied.
- **Feather / Ksign / RyukSign** (design reference, GPL-3.0) —
  Feather by khcrysalis (https://github.com/khcrysalis/Feather),
  Ksign and RyukSign are GPL-3.0 on-device signing apps. Only
  the product shape was used for plugin injection
  (GestaltX/PluginInject/, 2026-12-21): tweak dylibs placed
  under Frameworks/, an LC_LOAD_DYLIB / LC_LOAD_WEAK_DYLIB added
  to the main executable, .deb payloads unpacked from
  Library/MobileSubstrate/DynamicLibraries, and a warning when
  a substrate dependency (ElleKit / CydiaSubstrate / Substitute)
  is not injected alongside. No code, assets or text from any
  of the three is copied; the Mach-O editor, deb reader,
  dependency check, store and UI are LilaShift's own Swift
  implementation, licensed GPL-3.0-only like the rest of the
  app. ElleKit, CydiaSubstrate and Substitute themselves are
  not bundled; users import their own copies as plugins.
- **em_proxy / EMP loopback** (design reference + reused
  public key data, AGPL-3.0) — by Jackson Coxson (jkcoxson).
  Source: https://github.com/jkcoxson/em_proxy (checked
  2026-12-22). License: GNU AGPL v3. Only the product idea
  was used: a companion app answers WireGuard on
  127.0.0.1:51820 and reflects 10.7.0.1 packets back to the
  device, plus the standard demonstration key pair upstream
  intentionally publishes for interoperability (keys/README.md:
  the keys are public and cannot be used for anything else),
  reused as data so Shadowrocket's include-route and the
  stock WireGuard client config interoperate. LilaShift's
  implementation (GestaltX/DVTPort/Core/EMPResponder.swift)
  is an independent pure-Swift implementation from the
  WireGuard protocol specification; no em_proxy or boringtun
  code is copied or bundled, and no Rust component ships.
  boringtun (Cloudflare, BSD-3-Clause,
  https://github.com/cloudflare/boringtun) was evaluated and
  not used. iamgasgass/iLoaderX was evaluated and not used:
  its custom SideInstaller License is not GPL-compatible for
  code reuse, so nothing was taken from it.
- **CarCanvas** (research reference, GPL-3.0-or-later) — by
  LinkPass888. Source: https://github.com/LinkPass888/CarCanvas
  (checked 2026-12-21). License: GNU GPL v3 or later; its
  vendored hotd0g/worse_query is GPL-3.0-or-later and NeoSpring
  derives from placard (GPL-3.0). Upstream images carry no
  license and are not used. Only the product ideas were used:
  cache-path whitelist, CPBitmap trailer signature validation,
  Light/Dark filename distinction, backup before overwrite,
  read-back verification, and routing compressed caches through
  the system's own CPBitmap reader/writer (dynamically resolved
  UIImage category with ABI checks, GXCPBitmapCodec). GestaltX/CarPlayWallpaper.swift and
  CarPlayWallpaperView.swift are LilaShift's own independent
  implementation over the existing hotd0g channel; no upstream
  code or image assets are copied.
- **siri-llm** (research reference, MIT) — by SirilLM.
  Source: https://github.com/SirilLM/siri-llm (checked
  2026-12-22). LilaShift bundles no siri-llm code: the Siri LLM
  page only generates import links to the upstream proxy module
  and rewrite files hosted in that repository, and stores the
  user's own relay key in the Keychain. Interception runs in the
  user's proxy app. (This entry consolidates the attribution
  that used to sit on the Siri LLM page itself; 58000062.)

## GestaltEdit transplant (Medusa / iPadOS mode, 2026-12-26)

- **GestaltEdit v3.0.4** (adapted code, GPL-3.0 or later) —
  Copyright (C) 2026 frs0n.
  Source: https://github.com/frs0n/GestaltEdit (v3.0.4).
  License: GNU GPL v3; full text: GestaltX/Licenses/GestaltX-GPL-3.0.txt.
  Transplanted into GestaltX/MedusaIPadOS.swift: the `.iPadOS`
  preset's complete write set from GestaltTweaks.swift — the seven
  CacheExtra keys (Stage Manager flag `qeaj75wk3HF4DwQ8qbIi7g`, the
  four Medusa capability keys `mG0AnH/Vy1veoqoLRAIgTA`,
  `UCG5MkVahJxG1YULbbd5Bg`, `ZYqko/XM5zD3XBfN5RmaXA`,
  `nVh/gwNpy7Jv1NOk00CMrw`, the device-is-iPad key
  `uKc7FPnEO++lVhHWHFlGbQ`, and the iPad app array
  `9MZ5AdH43csAUajl/dU+IQ` = [1, 2]) — and the
  `enableIPadOSCacheData()` CacheData device-class marker patch
  (hex-slice heuristic location, ±offsets, five guards, left point
  set to "3"), including GestaltEdit's own four failure messages
  (zh-Hans wording follows GestaltEdit's bundled zh-Hans
  localization). The marker location method originates with
  Nugget (leminlimez/Nugget, AGPL-3.0); only GestaltEdit's GPL
  implementation is ported — no Nugget code is included.
  LilaShift's integration around the port is its own: the marker
  original record (MedusaMarkerOriginal) in the existing
  OriginalValues journal, the review-diff/write-allowlist
  explanation of the marker byte, and the atomic staging through
  GestaltManager.stageIPadOSMode. GestaltEdit marks this preset
  risky upstream; the port keeps the experimental label and risk
  warnings in the UI.

## Sideload update tracking (2026-12-26)

- **Sideload update tracking** (design reference, MIT) —
  IPA Watch, https://github.com/ahalotaibi/IPA-Watch
  Copyright (c) 2026 IPA Watch contributors
  License: MIT. Permission is hereby granted, free of charge, to
  any person obtaining a copy of this software and associated
  documentation files (the "Software"), to deal in the Software
  without restriction, including without limitation the rights to
  use, copy, modify, merge, publish, distribute, sublicense,
  and/or sell copies of the Software, and to permit persons to
  whom the Software is furnished to do so, subject to the
  following conditions: The above copyright notice and this
  permission notice shall be included in all copies or
  substantial portions of the Software. THE SOFTWARE IS PROVIDED
  "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED.
  LilaShift bundles no upstream code: the release-channel
  filtering, version comparison, badge and notification state
  machine and installer-handover rules were reimplemented in
  original Swift in GestaltX/SideloadUpdateCore.swift and
  GestaltX/SideloadUpdateView.swift (checked against upstream
  v1.3.8, 2026-12-26).
## Full-integration round 2 — beautification line (2026-12-26)

- **Samae** (research reference and reused format facts,
  GPL-3.0-only) — by Mikasa-san, https://github.com/Mikasa-san/Samae
  (see the earlier Samae entry for the per-file check). This round
  cross-checked, as text only: PosterStore / VideoWallpaperStore
  (PosterBoard descriptor store layout, schema 61, provider ids,
  the single-active-collections-provider rule — writing one
  descriptor to both collections providers traps PosterBoard —
  and the video descriptor shape), StatusBarStore /
  StatusBarArchive (already transplanted; format re-verified),
  ResolutionStore (canvas_width / canvas_height bounds
  320–4096 / 480–4096), DialerThemeStore (TelephonyUI-10 in the
  Phone container, per-variant native-size rendering),
  CarPlayWallpaperStore (system CPBitmap writer first, template
  fallback with signature + geometry validation) and CardStore /
  Skins (card-face editor and cache invalidation). All
  implementations in this round (GestaltX/PosterBoardStore.swift,
  GestaltX/PosterBoardView.swift, the DialerSkin per-variant
  render, GestaltX/Facet/Core/WalletSkinPack.swift) are
  LilaShift's own code written from those facts; no upstream
  code or image assets are copied or bundled. The wallet gallery
  artwork is generated on device from LilaShift's own palette
  data.
  Line F2 addition (2026-12-29): the same project's
  SpringBoard.swift / SoftwareUpdateCatalog.swift key tables
  were additionally extracted key-by-key for the
  preference-key batch catalog; see the earlier Samae entry
  for the full F2 note (KeyCatalogSU.swift /
  KeyCatalogSystem.swift, 227 keys, data-only reuse over
  LilaShift's own PlistStore mechanism).
- **Line H beauty/theme round (2026-12-29)** — Samae (GPL-3.0,
  as above): the Control Center layout editor
  (GestaltX/ControlCenterLayout.swift) reuses the
  ControlsIconState.plist / ModuleConfiguration.plist shapes
  documented by Samae's ControlCenterStore, and the subject
  cutout (GestaltX/SubjectCutoutService.swift) adapts the
  method of Samae Studio's SubjectCutoutService (Vision
  foreground-instance mask + CIBlendWithMask); both are
  LilaShift implementations over LilaShift's own access layer
  and error copy. Facet (GPL-3.0, as above): the batch PNG icon
  import (GestaltX/Facet/App/IconBatchImport.swift) follows
  Facet's bundleID.png folder-import shape and reuses
  LilaShift's existing icon writer. Pocket Poster's Clear
  Collections / video-wallpaper shapes (GPL-3.0, via the
  GestaltX line already credited) are reused in
  GestaltX/PosterBoardStore.swift. No upstream code or assets
  are bundled beyond what the entries above already cover.
- **Facet** (bundled code and research reference, GPL-3.0) — by
  huami, https://github.com/huami1314/Facet (v0.2.3 transplant
  above; 0.2.6 checked as text this round). Reused facts:
  StatusBarArchive carrier-badge (badgeString) support for the
  primary and secondary SIM, ToneStore's iOS 27 repair for a
  disclosure-tone path that is missing or replaced by a
  directory (EISDIR treated as absent), the folder import of
  bundle-ID-named icon PNGs, and the wallet additions (text
  overlay, batch apply, .json skin packs, backup thumbnails,
  full-size preview, 1536×969 crop). Status-bar material remains
  subject to the AGPL-3.0 note in the Facet transplant entry
  above (struct layout and archive layout/defaults originate
  with Nugget / GoldenNugget, AGPL-3.0; no AGPL code is copied).
  Implementations are LilaShift's own or extend the already
  transplanted GPL-3.0 files in GestaltX/Facet/.
## R2 tools & system line (2026-12-26)

A second integration round (checklist items 177, 179–192,
229–236, 237–259). Everything below is reused data or research
reference only: the implementations are LilaShift's own code
over its existing channels, and no upstream code or assets are
copied.

- **Samae** (research reference and reused data, GPL-3.0) — by
  Mikasa-san. Source: https://github.com/Mikasa-san/Samae.
  License: GNU GPL v3 (full text as above). Facts reused this
  round: the configuration-profiles container paths and plist
  shapes for the profile switches and the Lock Screen footnote;
  the two-layer OTA block (the SUQueryCustomerBuilds preference
  in both software-update domains, restored with an explicit
  YES rather than a key deletion, and the three internal device
  flags); the 34-key UIKit private-key table with its scopes;
  the Screen Time agent disable mechanism (preference files
  moved aside with backups); the 43-entry hidden system-app
  catalog; the SplashBoard launch-snapshot route; the app
  sound directory set and format list; and the X app
  feature-switch archive format (override archive, persisted
  gate key). GestaltX/R2*.swift files are LilaShift's own
  implementations of these facts.

- **Facet** (research reference and reused data, GPL-3.0) — by
  huami (huamidev). Source:
  https://github.com/huamiGit/Facet. Facts reused this round:
  the Home Screen organizer's layout model (IconState pages,
  folder dictionaries with their own page lists, Dock kept
  untouched, layout snapshots, and the app/widget conservation
  check including apps inside folders) and the AirDrop
  everyone-always-on preference keys in the sharingd domain.
  The organizer and the AirDrop page are LilaShift's own
  implementations; the on-disk snapshot directory is
  LilaShift-named.

- **GestaltEdit** (research reference and reused data,
  GPL-3.0) — see also the GestaltEdit transplant section above.
  Facts reused this round: the supported-device table for the
  Siri AI route (16 iPhone and 36 iPad product types with their
  US regulatory models), the two device-identity spoof targets
  and the two-stage identity-restore semantics (purpose-tagged
  backup, device-match check, only the three identity keys
  restored); the Apple Watch key catalog (items 237–259:
  groupings, key strings, the boolean typing of the Watch
  Siri AI keys, the 28-code unsupported-region set and its
  three region-key write rules, the seven region codes and six
  resolution tiers of item 259); and the face-patch guard
  semantics of item 258. The per-build Watch offset table
  itself is NOT imported: the integration ships the guard
  framework with an empty table and the UI states that the
  table is not loaded.

- **HermesEnabler** (reused data, MIT) — by Jinwoo Kim,
  https://github.com/pookjw/HermesEnabler
  copyright (c) 2026 Jinwoo Kim. License: MIT License; full
  text: HermesEnabler-MIT.txt. The watchOS Gestalt keys and
  build-layout facts behind the Watch catalog above were
  adapted from this project's research, as recorded in the
  upstream file headers. No HermesEnabler code is copied.

- **Gester** (design reference, MIT) — see entry 7 above
  (copyright (c) 2026 KAMUI contributors; full text:
  Gester-MIT.txt). The Watch interface-restart step of the
  Watch write protocol follows the same project's respring
  design reference; no Gester code is copied.

## System overwrite, pass suffix and residue cleanup (2026-12-29)

- **lara** (mechanism reference, AGPL-3.0) — rooootdev/lara.
  Source: https://github.com/rooootdev/lara
  License: GNU AGPL v3; full text:
  GestaltX/Licenses/Reloc-AGPL-3.0.txt.
  The feature audit in GAP-LARA.md compared this toolbox's
  font/custom/card overwrite, file manager, OTA and Screen
  Time feature set against LilaShift's own channels. The
  scoped custom overwrite (mobile-root targets only,
  size-preserving, snapshot/read-back/restore), the wallet
  pass.json suffix edit and the Library residue rule subset
  were reimplemented as GestaltX/SystemOverwrite/ against
  LilaShift's own file channel. No lara code is copied
  verbatim; kernel-exploit, sandbox-escape and RemoteCall
  mechanisms were audited and not adopted.

- **lara-f2** (mechanism reference, AGPL-3.0) — Ping-2o/lara-f2.
  Source: https://github.com/Ping-2o/lara-f2
  License: GNU AGPL v3; full text:
  GestaltX/Licenses/Reloc-AGPL-3.0.txt.
  Its post-exploit feature list (VFS overwrite, sandbox
  escape, APFS ownership/mode editing, app decryption,
  OTA/ScreenTime via launchd disabled.plist) was audited
  item by item in GAP-LARA.md; the file-layer subsets that
  LilaShift's existing channels can serve are covered by the
  lara entry above and by the file-service lines, and the
  kernel primitives themselves were not adopted.
## Line F1 key batches and tweak completion (2026-12-29)

- **Facet v0.2.6** (key catalog completion, GPL-3.0) — Copyright
  (C) 2026 huami. Source:
  https://github.com/huami1314/Facet/releases/tag/v0.2.6
  License: GNU GPL v3; full text:
  GestaltX/Licenses/GestaltX-GPL-3.0.txt (identical to LICENSE).
  The eleven catalog tweaks the local SpringBoard catalog was
  missing (status-bar RSSI and single-tap, no-SIM alert
  suppression, screen-sharing notifications, window resizing,
  icon fly-in, App Switcher snapshots, parallax, Quick Action
  truncation, Raise-to-Wake haptics, internal widgets), the
  `companionDomains` paired-domain mechanism and the `chronod`
  and `coreMotion` preference domains are implemented in
  GestaltX/Facet/Core/SpringBoard.swift and
  GestaltX/Facet/Core/PlistStore.swift, following the source
  catalog's key/domain pairings. The icon fly-in entry also
  covers the Erosion GlobalPrefs item of the same key; no
  duplicate entry is kept.

- **Samae** (key catalog data, GPL-3.0) — by Mikasa-san.
  Source: https://github.com/Mikasa-san/Samae (see the earlier
  Samae entries for the per-file license check). Key/domain
  pairings reused as data: the status-bar preference catalog
  (17 keys across the global, UIKit, system-status,
  system-status-UI and performance-trace domains), the
  SpringBoard formal batch (global-domain Home Screen and
  Power keys), the 25 device-gated Camera user preferences in
  GestaltX/Facet/Core/SpringBoard.swift, the five status-bar
  hide switches (config fields and disabled archive entries in
  GestaltX/Facet/Core/StatusBarStore.swift and
  StatusBarArchive.swift, including the tethering entry and its
  strict subclass validation), the eight UIKit boolean keys in
  GestaltX/R2UIKitKeys.swift, and the
  `SolariumDisableOuterRefraction` global-domain key (the same
  key the Erosion-CN GlobalPrefs write set carries). All
  implementations are LilaShift's own over the existing
  PlistStore / StatusBarArchive / R2UIKit write paths with
  their per-key snapshots, read-back verification and restore;
  no Samae or Erosion-CN code is copied in this line.
## Line I1 tools round (2026-12-29)

- **3106 v3.2.14** (mechanism reference, GPL-3.0) — QuinnTangO/3106.
  Source: https://github.com/QuinnTangO/3106/releases/tag/v3.2.14
  License: GNU GPL v3; full text:
  GestaltX/Licenses/GestaltX-GPL-3.0.txt (identical to LICENSE).
  Line I1 items reimplemented against LilaShift's own channels,
  no upstream code copied verbatim: the Ringtones.plist index
  mapping of RMXRingtoneService (GestaltX/RingtoneLibraryMapping.swift,
  hooked into FunRingtones import/delete); the confirmed iOS 27.3
  CSStore record-layout family with bundleSize 0x260 from
  LaunchServicesStore (appended to GestaltX/GXLaunchServicesParser.m);
  the GestaltBootSafetyPolicy three-class write gate
  (GestaltX/GestaltBootSafetyPolicy.swift); the DGZ three-channel
  AI diagnostics organisation (GestaltX/AITriChannelDiagnostics.swift);
  the AdSniffer lexical fingerprint + media-magic scoring design
  (GestaltX/AdSniffer.swift, fingerprint names cross-checked with
  Erosion-CN v1.0.19 below); the DeepSlim static slimming target
  classes (GestaltX/DeepSlim.swift); the RMXHub third-party proxy
  App Group rule injection (GestaltX/ProxyRuleGenerator.swift,
  GestaltX/ProxyRuleInjector.swift);
  the RMXVoice hard-link dedup export merge
  (GestaltX/VoiceMemoDedupExport.swift); and the .3106fullbackup
  full-package shape — manifest plus per-item pre-restore backup —
  applied to LilaShift's own data only
  (GestaltX/FullBackupPackage.swift).

- **Erosion-CN v1.0.19** (data-table reconciliation, GPL-3.0) —
  Kianuni/Erosion-CN.
  Source: https://github.com/Kianuni/Erosion-CN/releases/tag/v1.0.19
  License: GNU GPL v3; full text:
  GestaltX/Licenses/GestaltX-GPL-3.0.txt (identical to LICENSE).
  The splash-ad per-app path table in GestaltX/W6FileBrowser.swift
  was reconciled entry by entry against v1.0.19 (one added path);
  the smart sniffer's exact SDK folder-name map and media magic
  classification informed GestaltX/AdSniffer.swift; the deep
  slimming page's social/short-video target classes informed
  GestaltX/DeepSlim.swift; the AppGroup hub organisation informed
  GestaltX/AppGroupHub.swift; the voice-memo AI model check
  informed GestaltX/VoiceMemoAICheck.swift; the AI report offline
  parser informed GestaltX/AIReportImport.swift; the dual-vault
  (sandbox + system vault, SHA-256 mirrored) factory-backup shape
  informed GestaltX/DualVaultBackup.swift. All reimplemented in
  LilaShift's own code and copy; no upstream UI text is shown.

- **AltGallery** (source directory data, AltStore format) —
  bebound/AltGallery.
  Source: https://github.com/bebound/AltGallery
  The all-apps.json catalog URL is added as one of the seeded
  app sources in GestaltX/AppStore/AppSourceCenter.swift; only
  the public source URL is bundled, no catalog content is copied
  into the app.

17. Bark push protocol (protocol reference, MIT)
Author: Finb
Source: https://github.com/Finb/Bark
License: MIT License; full text: Bark-MIT.txt.
The Bark Push page (GestaltX/BarkPush/BarkPush.swift) implements the
public Bark HTTP push protocol (POST /push and the GET call format)
as LilaShift's own code; no Bark code is copied. The device key is
user-supplied and stored in the keychain.

## Experimental kernel channel (2027-01-01)

18. Terminus (bundled code, GPL v3)
Author: Revealer-team
Source: https://github.com/Revealer-team/Terminus
License: GNU GPL v3; full text: Terminus-GPL-3.0.txt (the vendored
tree also carries its own copy of the GPL v3 text).
The kernel read/write backend of the experimental kernel channel
(KernelChannel/Vendor/Backend/) is bundled from
upstream commit ab98ffe002422df52f26d3480f6e839ac982f51f, taken via
the Facet project's vendored copy, which adds upstream's KASLR
memory-pressure fix (413245e) and the local carrier-safety patches
recorded in the tree's VENDORED.md. It is not unmodified:
LilaShift's KernelPrimitives and KernelLiveProof layers inside
the tree adapt the backend to the lab surface, and every local
change is recorded per file in the tree's VENDORED.md and in
KernelChannel/Vendor/VENDORED-MANIFEST.md. The SpringBoard remote-call
engine beside it (KernelChannel/Vendor/RemoteCall/) is the
same upstream project's demo remote-call sources, bundled via
Facet; its layout resolver (demo_target) has since been upgraded
with the live-proof layer of entry 20. Per-file provenance: KernelChannel/
Vendor/VENDORED-MANIFEST.md. The channel glue, profile gate, undo
journal and lab page are LilaShift's own code. Two components
inside the backend tree keep their own MIT licenses, bundled in
the tree and in the license list: libgrabkernel2 by alfiecg24
(libgrabkernel2-MIT.txt) and partial by dhinakg (partial-MIT.txt).

19. Cyanide (adapted recipe, AGPL-3.0)
Author: kolbicz
Source: https://github.com/kolbicz/Cyanide
License: GNU AGPL v3; full text: Cyanide-AGPL-3.0.txt.
The kernel channel's backlight-fade and wake-animation payloads
(KernelChannel/KernelBackend.m) adapt the wake-animation
settings recipe — the SBScreenWakeAnimationController per-source
settings objects, their _backlightFadeDuration ivar, and the
speed-multiplier and content-settings duration/speed/delay
slots — from the Cyanide home ports. The implementation is
written against the remote-call API of entry 18; no Cyanide
code is bundled.

20. Cyanide-terminus (bundled code, GPL v3)
Author: kolbicz
Source: https://github.com/kolbicz/Cyanide-terminus
License: GNU GPL v3; full text: Terminus-GPL-3.0.txt.
The live-proof layer of the kernel channel's layout resolver
(KernelChannel/Vendor/RemoteCall/demo_target.{h,m}) — the
snapshot-based candidate scans, the live kstackptr frame proof,
the page-bounded shared-cache slide scan, hardware-MTE
pointer canonicalization and the newer-process list walk — is
ported from the rc_layout resolver of the Cyanide-terminus
project's vendored Terminus tree. rc_layout is a Cyanide-owned
addition inside that GPL-3.0 tree; its provenance is recorded
in the file headers and in KernelChannel/Vendor/Backend/
VENDORED.md. The Cyanide project's AGPL-3.0 parts (tweak
recipes, installer, controls) are not bundled; see entry 19.

21. Vetted static layout rows for listed builds (bundled data, GPL v3)
Source: the GPL-3.0 offsets table for iOS build 24A446
(offsets_24a94425.h) in the same Cyanide-terminus tree as
entry 20. License: GNU GPL v3; full text: Terminus-GPL-3.0.txt.
A minimal set of vetted static values — for iPhone18,4 /
24A446, the thread kstackptr offset 0x150 and the shared-cache
slide field offset 0x644 inherited from that build's base
table — is compiled into the layout resolver
(KernelChannel/Vendor/RemoteCall/demo_target.m) as a pointed
hint only: the values are never trusted blindly. When the live
scan cannot prove a unique slot, a listed value is adopted
only after a pointed re-check against the threads the scan
already walked (at least one strict frame confirmation, and
no rival slot strictly ahead). Unlisted (machine, build)
pairs get no hint and still fail closed. Added in the 6.4.13
full-source audit after the live proof on iPhone18,4 / 24A446
was traced to the missing listed-build rows.
