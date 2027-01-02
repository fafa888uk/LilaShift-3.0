# Changelog

English | [简体中文](CHANGELOG_ZH-CN.md)

## [6.4.14] - Build 60000051

- Signing failures are now self-describing: every guard on the signing path records its stage, the component it stopped on and the original diagnostic code, and the signing page shows all three under the last result. No verdict logic changed — this round only adds observability, so the next real-material run names the guard that actually fires.
- Beautify Center rebuilt: one page under one name, six groups and thirty entries in a fixed order. The advanced-settings rows deep-link to their own switch via preset anchors instead of landing on the top of a general page, the four always-on rows merge into one, the wallet card keeps a single (Facet) implementation, the detection card is slimmed to a status strip, and probes are cached instead of re-run on every visit.
- Health Center is folded into the Apple Watch section; the old entry remains as an alias, so saved links, favourites and recents land in the Watch area instead of a dead end.
- The Beautify hub no longer lists itself in its own favourites and recents — the open-and-reopen loop is closed — and both sections are filtered to beautify entries.
- Loopback pairing on cellular: the page now explains the three-stage chain (tunnel up, local service unreachable over cellular by design, pairing verification waits on the service) and points at Wi-Fi instead of failing silently.

## [6.4.13] - Build 60000050

- Full-source audit release: every module re-checked against its upstream sources, with the signing chain walked end to end on the real failure case (WeChat 8.0.80, bound profile, rename re-sign). Signing preflight, execution and read-back now share one set of invariants; the archive verifier de-duplicates executables and the protected-extension strip is idempotent.
- In-app update: team compatibility is checked before the download starts, every failure reason carries its own next step, and failures that cannot be fixed on-device link straight to this device's page on the direct-install site.
- App Glass experiments: the support banner and the write buttons now agree — on builds where the file channel is blocked the experiment writes are disabled with the reason shown, and "already present" is only ever reported from a real read-back of the target app's preference file.
- Device reading: the iOS 27.3.1 stable-route copy is patch-aware, the library-missing and legacy-route failures have their own wording, and the DVT pairing diagnostics name the failing stage with its FFI codes.
- Kernel channel lab: the live proof on iPhone Air (iPhone18,4, iOS 27.0.1) was traced to the missing listed-build static rows; a minimal vetted row set is restored as a hint only (exact build match, pointed re-check, fail-closed otherwise), and the two kstackptr failure shapes now report separately with counts.
- Dozens of smaller audit fixes: no more silent failures in file operations, backups, icon/badge/wallet tooling and settings transfer; empty pages show an empty state with a reason; dead settings and an unimplemented statistics toggle were removed rather than left as decoration.

## [6.4.12] - Build 60000049

- Signing keeps the original bundle ID by default: renaming only happens after explicit confirmation when the chosen profile does not cover the original ID, and the signing page states up front whether this run renames, and to what. Wildcard profiles are recognized automatically — the original ID, every extension and the profile's full entitlements are used as-is.
- The extension-strip path no longer dead-ends silently: when stripping cannot open, the page names the exact condition that blocks it, and legacy imports without an extension-point table get a one-tap re-import entry that rebuilds the record instead of a warning with nowhere to go.
- Token verdict fixed: every verdict call site now receives the signing classification, so bound-bundle and wildcard installs read "no token needed for this signing" on the system-tweaks page and in the feature badges instead of a false "token not imported or stale" banner.
- Virtual location (DVT loopback): the channel check keeps its in-progress state instead of resetting, a dropped pair-verify is retried once automatically, and verified pairing evidence survives leaving and re-entering the page. A failed check now shows the dialed port, the discovered candidate ports, the failing stage and the underlying error code.
- The experimental kernel channel ships in the build as its own lab app (separate target, arm64e): the entry stays off by default behind the device-profile gate, with session consent and the undo journal in place; the release app itself is unchanged.

## [6.4.11] - Build 60000048

- Home returns to the compact single-section layout of 6.4.9 (compact rows for the main features, hero card beside the main section on wide screens) while keeping everything 6.4.10 added: the Apple Intelligence rename with its China-unlock subtitle, model spoofing, the permission overview and the support badges.
- Cloud backup: a pending record that has no matching version on the server no longer wedges every later attempt — it is cleared and the backup continues; checking a pending record now asks the server first, and a record that is already stored is only verified, never cleared or re-uploaded; automatic-backup failures keep their reason and show it on the page.
- Node names: percent-encoded names in structured formats (vmess, sing-box, SIP008, Clash) are decoded on import and written back into the stored configuration, so display, export and share links agree — no literal %20 and no double encoding.
- App signing gains a second path: when extensions do not match the profile, the user can tick them one by one, confirm the per-extension impact, and sign the main app with the mismatched extensions stripped (network-tunnel extensions can never be stripped); the stripped set is stored on the signing record and reproduced on renewal.
- Shared-group routing is finished: the archive source, the persistence fingerprints and the diagnostics surface all resolve through the really-granted groups, fingerprint history migrates once (including records held in the source-declared group suite), and diagnostics no longer reports groups as unavailable when they are usable.
- Support badges aggregate for real: the home Apple Intelligence and one-tap unlock entries roll up the per-item eligibility results, the eSIM badge uses the same eligibility check as the writing wizard, eligibility evaluation is capped by the device language, and the page now states plainly that "unverified" does not mean "unavailable".
- Upstream follow-up: wallpaper packages skip macOS metadata folders and restore a missing descriptor marker; one diagnostics string is reworded neutrally.

## [6.4.10] - Build 60000047 · Development candidate

- Feedback fixes from the 6.4.9 device pass: the cloud-backup scope check now recognises every signing line's real group family (direct-install line, partner line's measured random family, self-declared) instead of one hardcoded name; the rename dialog pre-flights extensions against the chosen profile and says plainly when a single-ID profile cannot cover them; provisioning profiles can be imported in bulk (multi-select or a zip) and are matched per component; signing failure records now carry a timestamp so an old result can no longer pose as a fresh failure.
- The IPA safety audit indexes entries up to the 2 GiB signing-pipeline limit; entries that exceed limits or cannot be parsed are skipped and named in the report instead of aborting the whole audit. The dialer theme, voice memos and app sounds resolve their data containers through the full discovery chain instead of a cache-only read, and a failed dialer lookup shows the decisive discovery step.
- Home is rebuilt as a status hero plus two task bands: the core three (eSIM writing, Apple Intelligence — renamed from the China-AI wording, with 国行强开 as its subtitle — and one-tap unlock) as large cards, then a supplement band (model spoofing, VPN, signing, virtual location, signing health, network probe, beautify, cloud backup, local backup, software update, node subscriptions). Band icons are a single-ink line set with one gradient accent; pending permission states move into a hero suggestion slot instead of a permanent warning line. One-tap unlock gains a free region choice (default LL/US) on the existing write path.
- Performance pass against the frame-drop audit: scrolling cards use a reduced static shadow grade, tool-page group panels drop their shadows, the home no longer invalidates on every session-log line and the modified-values report is memoised per snapshot, the header surface stopped swapping materials mid-scroll, favourites decode once per page, signing icon previews decode once, OTA date formatters are shared, and app-source rows resolve through an index. The liquid-glass customiser previews on a pre-composited gradient and its sliders commit on release.
- New: a permission overview that reads the install's real grants and the imported profiles (VPN/tunnel, per-component groups judged by the device's own signing-line family, profile type, certificate expiry, device coverage, self-renewal, cloud-backup eligibility) with a non-forcing guidance card; a whole-device splash-ad scan that batches the path table and the container sniffer with evidence and confidence on every row, one-tap locking with per-item read-back, and a local lock registry with one-tap restore-all; per-feature support badges (available / system unsupported with the requirement / actionable / kernel channel / unverified) computed automatically from the device's real model, system, channel and signing state, with an available-only filter on the tools page. A new built-in app source (早早睡软件源) joins the first-launch defaults.
- Device acceptance pending.

## [6.4.9] - Build 60000046 · Development candidate

- Home is a first-screen showcase now: five headline features (AI unlock, eSIM writing, virtual location, ID signing, beautify) plus a "Why LilaShift" panel. Everything else lives on the Tools page, grouped and fully expanded.
- Cloud backup: certificate-signed installs can bind automatically — the device proves itself with a key kept in its own Keychain, uploads are confirmed against the server's receipt hash and a read-back check, and packages signed with other certificates stay local-only with the reason shown on the page.
- Glass batch checks no longer stall after a timed-out read; the batch runs three at a time and reports progress as entries land.
- The built-in routing rules are the v9 split-routing set (7,999 rules), locked against export or editing; imported configurations keep working exactly as before.
- Bark push notifications join the tool directory. The font engine gains CJK punctuation spacing. A main-thread stall watchdog records jank on-device, and Release links a startup order file.
- On iOS 27.3+, the MobileGestalt token route can use the SystemGroup container path when the signature grants it.
- Device acceptance pending.

## [6.4.8] - Build 60000045 · Development candidate

- Retry a transient IPA download failure once. Eligible public downloads can use the same release asset after verifying its identity, size and digest.
- Cancel during transfer or inspection. The retry does not repeat signing or installation, and all package checks still apply.
- Device acceptance pending.

## [6.4.7] - Build 60000044 · Development candidate

- Signing starts with your certificate and matching provisioning profiles. Exporting a supported build to Files is separate from installing it. A new certificate does not change whether the executable is protected.
- Virtual location checks the built-in loopback, local service and pairing separately. Network diagnostics distinguish repeated route notifications from a confirmed network change.
- The local, read-only IPA report explains permissions and components. It recognizes standard directory markers and still rejects unsafe or ambiguous paths.
- Home adapts to available width and larger text. Tool search runs off the main thread. A new optional catalog is included in the default list; removed sources stay removed.
- This is a test build. Device acceptance and frame-rate measurements are pending.

## [6.4.3] - Build 60000040 · Virtual location tunnel default, cloud backup binding fixes

- Virtual location: on the Full package, a fresh install now defaults the tunnel provider to LilaShift's built-in loopback instead of LocalDevVPN (which was delisted from the App Store), and the built-in loopback leads the provider list. A provider you picked yourself is never changed. Free packages, which have no tunnel extension, now default to the Shadowrocket route instead of the delisted app.
- Cloud backup: the binding code field now normalises the code as you type or paste it (grouping hyphens and case), shows how many characters are still missing, enables Bind only at the full 8 characters, and reports a specific reason when binding fails (expired vs. incorrect). Binding requests time out after 20 seconds instead of hanging with the page greyed out.
- Known issue: this build has not yet completed on-device item-by-item acceptance.

## [6.4.2] - Build 60000039 · Update import hardening, font archive picker fallback

- Update import: the "import update package" step has been hardened — cases where the system rejected the import on some devices (error code 1) now go through multiple fallbacks, and if it still fails, the message shows exactly which step it stopped at.
- Font import: archive files (.zip) can now be selected in the picker; selecting one prompts you to unzip it first and then import the font files inside.
- Known issue: this build has not yet completed on-device item-by-item acceptance.

## [6.4.1] - Build 60000038 · Wallet card scan fix, font installer message fix

- Wallet Card Face: the scan now checks both Passes directory levels before reporting that no cards were found, fixing cases where cards existed but the scan looked at the wrong level and claimed the Wallet was empty. Scan errors are now titled by their real cause instead of always saying "Not connected".
- Font Installer: a font whose name duplicates a system font now gets a clear explanation instead of a generic registration failure, and an already-registered font is no longer misreported as a failure under non-English system languages.
- Known issue: updating from 6.4 inside the app may still fail at the "import update package" step (cause under investigation); downloading from the website or reinstalling from the direct-install site is unaffected.

## [6.4] - Build 60000037 · Stage Manager restore fix, TikTok glass, exact glass restore, cloud backup

- Stage Manager (iPadOS mode): turning the mode off from the presets, or restoring it from its tool page, now writes back every recorded original value — including the device-class marker — so the mode can be fully turned off again. Devices that enabled the mode on an older version and no longer have recorded originals are restored to the verified factory state instead of being silently left on, and the restore result now says which of the two was applied.
- App glass: new TikTok liquid glass for the international TikTok app (bottom tab bar), adapted to TikTok 48.3.0. Fully quit TikTok before toggling it.
- App glass: turning glass off for QQ, Xiaohongshu and WeCom now restores the exact values recorded before it was turned on, instead of writing fixed off values — entries that did not exist before are removed again, and values that were already on (for example from a server-side rollout) stay on. A Xiaohongshu store that turns out to be encrypted is detected and refused with an explanation rather than written blindly. The QQ card now states its requirements: iOS 27 or later, non-SE models, a supported theme; verified against QQ 9.3.95.
- Cloud backup: backups can be uploaded to the cloud — encrypted on the device first — and restored after the app is deleted and reinstalled. The encryption key stays in the device Keychain and is never uploaded. Devices that are not bound on the install site can instead export an encrypted backup file together with a separate key file, and import both to restore.

## [6.3] - Build 60000036 · Toolbox integration, VPN auto-reconnect, large IPA import fix

- VPN: auto-reconnect is now backed by a persisted connection intent. If the tunnel drops or the extension is killed, on-demand is re-armed from the saved intent even after an app relaunch, the tunnel extension handles sleep/wake, and a probe-first watchdog revives a proven-dead core without disturbing an idle healthy tunnel.
- Toolbox: a large integration pass — expanded system tweak catalog (status bar, SpringBoard, UIKit, Camera and more), full file operations (favourites, recents, recursive search, large-file finder, safe backup and recently deleted, ZIP extraction), Control Center widgets (clear badges, respring), beautification (installed-wallpaper gallery, Control Center layout editor, Vision cutout, video wallpapers), signing App ID quota, deep slim, ad-rule sniffing and import/export, full backup packages, and more.
- App Signing: importing a large IPA (for example a several-hundred-MB package forwarded from WeChat or another app) could fail with a misleading "file is empty or exceeds the import limit" error. The import size budget is now raised across the board — the whole package may be up to 2 GiB, a single entry up to 2 GiB, and the total extracted size up to 4 GiB. Large files are streamed to disk and verified in chunks instead of being held in memory, and the main executable is now read through memory mapping, lowering peak memory use during inspection.
- Persistence: all MobileGestalt and system plist writes follow the in-place write protocol (pwrite at offset 0, trailing truncate, full sync, inode and owner preserved), and iOS 27 no longer receives uncached-key injections that reset the cache on reboot.

## [6.2.1] - Build 60000035 · Siri eligibility fix for device-identity spoofing

- Spoof flow: staging a spoofed identity now also stages the region code (LL) in the same batch when the current region code is CH, with the original value recorded in the identity backup and kept (like the group switch and Siri mode) when the identity is restored. Previously the spoof page never touched the region code, while Siri's eligibility verdict hard-requires a non-CH region code, so a spoof-only flow could never pass: Siri stayed on "updating" and ignored voice input with no hint why.
- Spoof page: new read-only Siri eligibility self-check section. It shows the current region code, the device language, the AI group-switch value and type, and a Siri-language check item, each judged against the eligibility gates, so a failing gate is visible instead of silent.
- Copy: the model-download note now points to the self-check when downloads have finished but Siri still does not respond, instead of suggesting to keep waiting for downloads.
- No other behavior changes; everything else is identical to 6.2.0 (60000034).

## [6.2.0] - Build 60000034 · Live Update engine, local library, guarded appearance controls

- Live Update: a signed, data-only resource update engine. Resource manifests are Ed25519-signed and SHA-256 checked, with strict schema validation, anti-replay sequence checks, downgrade rejection, client compatibility gating, staged rollout and one-tap rollback / restore-to-built-in. It carries data only (appearance parameters, intro copy, media and text resources) — native code still ships in full IPA updates. Appearance parameters delivered this way stay off until the user opts in. The Live channel opens with this version; a first test manifest is published on the beta channel only.
- Local library: card faces and other artwork can be picked from an in-app local library in addition to the photo picker.
- App glass: batch check/restore report per-app progress; installed app build numbers are shown from the local inventory cache.
- Appearance controls: additional guards on appearance-related tools; motion and design-token refinements.
- Scope note: app-glass key sets remain built into the app in this version (they are not yet served through Live Update). Douyin glass remains marked unavailable.
- Verification status: formal release. The seven new features shipped without per-item device verification; follow-up fixes land in 6.2.1 and later.


## [6.1.8] - Build 60000033 · Taobao single-key badge set, SpringBoard localization, Douyin marked unavailable

- App glass (Taobao): the badge fix shipped in 60000030 deviated from upstream on two layout keys; this build narrows it to one — `enablePreserveSystemTabbarContainer` stays "false" (isolated by the 60000031 single-key build as the key that owns the badge fix), `enableSystemTabBarStackedLayout` returns to the stock "true" (with both keys "false" the selected home tab's icon was not rendered).
- Localization: the SpringBoard tweaks page was showing raw English for 100 strings (46 tweak titles, 46 tweak descriptions, 8 section names) because they had never been added to the string catalog. All 100 are now in the catalog with full translations for every shipped language (including Simplified and Traditional Chinese).
- App glass (Douyin): marked unavailable. Multi-device probes proved Douyin 41.6.0's tab-bar glass is assigned per account by Douyin's servers and no local write takes effect (including offline cold starts); the card now says so and offers no switch, and batch check/restore skip it. Re-evaluate after a Douyin app update.
- Scope: formal release on top of 6.1.5 (60000030) containing exactly the three changes above.

## [6.1.2] - Build 60000027 · App glass access-channel repair: ZB stores and Meta group containers move to the GX lease channel

- App glass: the JD / QQ / TikTok / Xiaohongshu stores granted access only through the legacy token shim and located containers through the LS proxy or a container-root walk. On iOS 27.0.1 with bound-bundle signing both are refused (EPERM), so those apps could not be used at all (device report against 60000026). Their backend now takes the GX lease channel first (the same four-way access dispatch the Swift stores use) and resolves containers through the GX generic resolver (launch cache / inventory hint / inode scan, identity-verified) before the proxy and root-walk routes.
- App glass: Douyin container resolution gains the same GX resolver step between the inventory lookup and the container-root walk, so an inventory miss no longer ends at the root EPERM.
- App glass: Facebook / Instagram / Messenger located their shared group container by granting and listing the AppGroup root as the main path; that listing is denied on device. They now resolve through GX verified group containers first, with the root scan kept as fallback.
- Dianping / YouTube were re-audited: their entries already grant through the shared ZB container wrapper, which now rides the GX channel as well; no change was needed.
- All 17 glass apps were audited end to end (writer, container resolution, grant channel, file targets); the remaining known failure mode is per-app target-file drift after third-party app updates, which only device checks can settle.
- Verification status: not device-verified. Automated suites are green in CI; per-app glass effects (JD/QQ/TikTok/Xiaohongshu/Douyin/Facebook/Instagram/Messenger first) still require on-device confirmation.

## [6.1.1] - Build 60000026 · Stability repair pass: VPN background drops, staging fixes, privacy export, honest states

- VPN: the tunnel's network-change detection now includes interface names, so a real network change actually triggers core recovery instead of leaving a connected-but-dead session; pending resets are cancelled when the network drops and re-checked before they run; session-generation guards stop a late stop task from killing a freshly reconnected tunnel, and a manual stop can no longer be overridden by a late "connected" callback. A new on-device diagnostic timeline (local only, capped, no IPs, domains, configs or secrets) records why a tunnel stopped.
- Identity and AI: fixed no-op staging on the Siri AI identity, region automation and OTA block pages — drafts silently returned the original values while the pages claimed success. AI experiment records now use typed reads with guarded save/delete and a disposition flow for unfinished records; identity backups are three-state and an unreadable backup can no longer be overwritten; backups referenced by an unfinished AI experiment are protected from deletion.
- Privacy: the de-identified diagnostics export is whitelist-based (unknown and sensitive keys are dropped) with an independent re-check before sharing; the private backup path is unchanged.
- Voice memos: export runs as a structured task with a verified ZIP (member set, CRC and byte comparison read back before sharing) and honest partial-success reporting instead of all-or-nothing failure.
- Carrier 5G: recommendations are made only on positive carrier identification — previously every non-CMCC binding, including read failures, was steered to the CMHK bundle. A per-slot evidence card separates device support, plan, binding and acceptance; no state claims the feature is effective.
- App glass: state aggregation now matches the write-verification standard (unreadable means "unknown", never "closed"), multi-container writes and partial restores report real counts, and labels say "written, pending verification" instead of claiming the interface took effect.
- Network check: reverse-DNS outcomes are classified (timeout/failure/cancelled score 0 and mark the report incomplete instead of counting as "no record"); blocklist results keep per-source accounting; a run-generation guard fixes the stuck page.
- Preferences restore distinguishes applied / already matching / journal pending verification (a damaged or foreign journal is never consumed). Duplicate-file scan reports scanned, skipped, failed and limit states honestly and re-verifies each file before deletion.
- Licenses: the sing-box declaration is synced to the locked v1.14.11 and an automated consistency check now covers version declarations across the notices, docs and build pin.
- Verification status: not device-verified. Automated suites are green in CI; VPN long-session behaviour, Face ID after identity change, iMessage/FaceTime, standalone-5G residency and per-app glass effects still require on-device confirmation.

## [6.1.0] - Build 60000025 · Fix batch: network probes, Stage Manager page simplified, old-model AI experiment, 5G honesty, VPN cards

- Network probes fixed from device reports: the network-environment check is time-boxed step by step and returns partial results instead of spinning forever, and shared-egress queries retry once when the network context changes instead of failing with a pool error.
- The Multi-Window (Stage Manager) page is simplified to two large Chinese buttons (Enable / Restore) with three short risk lines; the preset-catalog text wall and the truncated English mode picker are gone. Home Organizer is now findable by searching 「桌面」.
- New "Old-Model AI Experiment" path: pre–15 Pro devices can spoof an iPhone 15 Pro identity plus the AI key set through a narrow, reviewed identity transaction, with identity-only restore and full rollback on the same page; iMessage/FaceTime risk is stated up front. The Siri AI identity page warnings now cover iMessage/FaceTime, the full-US tier's regulatory model number becomes an opt-in switch (off by default), and grouped restore follows the backup snapshot instead of the current mode.
- Independent 5G states its limits honestly: when the current channel cannot read the carrier bundle, the one-tap button is disabled with the reason shown instead of failing after the tap. The VPN page is reorganized into cards.
- Verification status: not device-verified. Compilation is proven by the CI build only; the current public release remains 6.0.0 (60000014).

## [6.1.0] - Build 60000024 · Stage Manager / Multi-Window joins Home's Common section under one name

- Stage Manager (iPadOS mode) gets a dedicated page pinned at the end of Home's Common section: the full preset-catalog description and risk notes, the existing stage → apply flow through `stageIPadOSMode` (no second write path), a restore entry, and the restart note. It previously existed only as a row on the main preset page and in the Preset Lab.
- One name everywhere: the feature is now 「多任务小窗」 / "Multi-Window" — the dedicated page's title, the main preset row's Chinese title (the "Stage Manager" localization's zh-Hans value), and the Preset Lab list (which now prefers each entry's Chinese name over the English title). Sentences naming the system's own Stage Manager setting keep the system name.
- Verification status: not device-verified. Compilation is proven by the CI build only; the current public release remains 6.0.0 (60000014).

## [6.1.0] - Build 60000023 · Full-integration release: complete Stage Manager write set, per-app glass write-set reconciliation, probe mode with a 130-app catalog, PosterBoard wallpaper store, sideload update tracking, Watch subsystem framework, sponsor wall

- Stage Manager / multi-window now writes the complete key set (7 MobileGestalt keys plus the guarded CacheData device-class patch) instead of the single master key that had no effect on iPhone; the page is renamed to plain language ("多任务小窗" / Multi-Window).
- Per-app liquid glass reconciled app by app against full upstream write sets: TikTok (11 keys), Bilibili International, Dianping/JD, the Meta family, X (full seven-key set), YouTube, the Solarium key union, QQ, and WeChat's default-lock cache. Independent-5G adds the roaming key group; one-tap restore now writes thermal and OTA originals back instead of deleting them, and the shared container inventory is cached so restores read in seconds.
- Probe mode (new, experimental): scans other apps' config files (plist/JSON deep scan, stringified-JSON drilling, read-only MMKV/SQLite byte scan), flips boolean keys inside a backup-verify-rollback transaction, and ships a 130-app probe catalog plus 8 hot-update scheme definitions; remote probe configuration is version-monotonic with a bundled fallback. Diagnostics export merges into the existing diagnostics centre as a redacted ZIP.
- Xiaohongshu gains the global-edition profile (34 keys) next to the slab edition, a baseline transaction store with backup-package verification, and plugin-marker detection; the model strategy is family-prefix matching.
- Beautification: PosterBoard wallpaper store (.tendies import with a single-active-provider guard, generated video-wallpaper CAML packages), icon-theme folder batch import, status-bar carrier badges (archive route, reboot-to-apply on iOS 27+), a 56-design procedurally generated wallet skin gallery with batch apply and skin-pack import/export, per-variant dialer rendering, and the call-tone directory-collision fix.
- New tools: profile switches, two-layer OTA update block, UIKit private keys (34), Screen Time disable/restore, AirDrop always-on, AI home-screen organizer (user-supplied endpoint, preview before write), system-app launcher (43 apps), X in-app glass archive surgery, launch-artwork and app-sound reconciliation, and a container duplicate-file scan built in-house. Gestalt increments: 6th Dynamic Island layout tier, Siri AI identity spoof/restore (two-stage), region automation intent, top-level Gestalt field editing, recursive backup-diff view, and an access-route guard checklist.
- Watch subsystem framework: 23-key catalog with a WatchConnectivity transfer core, region linkage tables and class guards; the watch-side helper target and the cache-offset table are not loaded yet, and the page says so honestly — nothing is presented as working.
- WeChat lab: the Duo search-style key as its own feature, and an experimental insert path for accounts the server has not rolled the glass keys out to (synthetic entry, per-field verification, full-backup rollback, risk labelled in the UI).
- Sideload update tracking (new): tracks GitHub releases per recorded app (Stable/Beta/Nightly channels), compares versions honestly (unverifiable builds are never reported as updates), notifies once per version, and clears the badge only after the user confirms the install.
- Sponsor wall on the About page: the first 13 sponsors by nickname and group nickname, no amounts, no account IDs.
- Verification status: not device-verified. The full local Python wiring suite is green (522 tests) and every changed Swift file passes a syntax parse; compilation is proven by the CI build only. The current public release remains 6.0.0 (60000014) and the rollback point.

## [6.0.0] - Build 60000009 · Full-source audit against upstreams: container enumeration rebuilt on the lease route, GestaltX lease dispatch and token channel restored, Facet grant cascade removed, appearance restored to the device-accepted build

- Container Manager root cause found and fixed. Sandbox-extension tokens are issued per exact path: a token for the Application root only authorises listing that root — every app container beneath it is a separate access decision, so all 368 containers' metadata plists were unreadable and the page fell back to showing only LilaShift itself (60000008 field report). The old code only ever tried the token channel and mis-stated the cause as "the token does not cover the containers". Enumeration now comes from the LaunchServices inventory (identity + container path) and every container is entered under the same per-path lease the cache cleaner and splash-ad lock already used (the WQ Files route); reads, measurement and cache deletion inside containers take the lease first, and the diagnostic text no longer blames the token for a channel problem. On random-bundle (token) installs the helper still only needs to mint the root tokens.
- Core access layer restored to upstream GestaltX 1.2.4. `GXCustomizationAccess.acquirePath:` had lost its four-way dispatch (imported-token sentinel → MobileGestalt token route → selected hotd0g route → worse_query) and kept only the worse_query loop, so on iOS 27.3+ every lease caller outside the core read/write path had no fallback; the upstream `GXSandboxToken` imported-token channel was missing entirely. Both are restored (the token store is shared with the Facet token UI), including the -4 create-and-retry, the sentinel no-op release, the LiveContainer active-group exclusion, and the generic container resolver. A device commit now always runs under the one writability-verified lease instead of a separate probe lease, and the writability verdict trial-opens the cache file itself (directory-level checks passed while the file open was refused with EPERM in the 60000004 field failure). Cached failure verdicts now expire in 2 s and are invalidated the moment tokens are imported or cleared.
- Facet grant cascade removed. Both grant layers treated an ancestor grant as covering every subpath; on device it does not (the WebClips EPERM record proved it), so per-container grants in App Liquid Glass, the QQ container + Preferences grants, the wallet's Passes→Cards step and the badge store's FrontBoard grant were silent no-ops after the first root grant. Grants are now per exact path in the Swift layer and the shim, a child token no longer fake-grants its parent, and the unsandboxed probe no longer mistakes the helper's Media token for a TrollStore install. Also fixed: call-tone rollback now includes the file that failed read-back (it previously stayed replaced while the message claimed a rollback), icon-layout writes use the hardened verified write, the wallet no longer plants "corrupted" cache files for cache leaves that never existed, badge clear/restore verify by read-back before dropping the snapshot, preference snapshots write through the token channel instead of a rename-based atomic write, the SpringBoard preferences page no longer builds its baseline on a failed read, and the Facet gate probes each tool's own target (FrontBoard for badges, Passes for wallet) instead of opening every tool on one SpringBoard probe. Splash-ad purge no longer chmods through symlinks, its safety gate resolves symlinks and refuses system areas the way upstream Erosion does, and its lock write is an O_NOFOLLOW in-place write with a content read-back.
- Network fixes from the same audit: EMP reflection packets get a recomputed IPv4 header checksum and a real replay window; VMess alterId from sing-box JSON is consumed; Clash wireguard/anytls outbounds convert instead of importing as dead nodes; Loon remote-proxy sections, socks4 links and Hysteria v1 are named instead of silently dropped or mis-converted; unusable nodes show their conversion issue on the detail page; redirecting subscriptions keep their cache validators; the EMP responder stops when the route no longer needs it and starts from the location page's copy action; quota-reminder failures are counted and surfaced next to the switch.
- Appearance restored to the device-accepted 58000050 baseline: glass cards are real frosted material again (the near-opaque gradient fill is gone), the page backdrop is back to its three accepted layers, the brand slogan is back on the first screen, and the per-card compositing group is removed. The health centre's background-sync switch now rolls back when the entitlement is missing instead of showing ON while nothing is registered; the wallpaper catalog source toggle saves the moment it flips. Explanatory small print was removed from the home experimental section, System Adjust, the battery page header, the Duo page, the eSIM wizard card and the token page; the Full-US region-mode risk warning and other functional disclosures stay.
- Verification status: not device-verified. Local repository checks are green (full Python wiring suite — 50 modules including the new 60000009 guard tests, Node contracts, license check, localization at 2958 strings); the Swift changes are not compiled locally and are proven by the CI build only. 60000008 remains the current public release and the rollback point.

## [6.0.0] - Build 60000008 · Whole-file import failures fixed (sub://, legacy Shadowrocket links, share routing), copy-out export, container enumeration repair, swipe-back smoothness

- Whole-file zero-parse imports fixed. sub:// subscription links are unwrapped robustly (a "#name" suffix on the wrapped segment, a fragment on the inner URL, and double-Base64 wrapping no longer kill the link; pasted, QR-scanned and in-app imports share the same path, and bare https URLs stay strict — userinfo and fragments are still rejected). The share-sheet inbox now routes sub:// and one-tap payloads to the remote subscription flow instead of local parsing.
- Legacy v2rayN/Shadowrocket single links import: a vless/vmess link whose authority segment is one Base64 blob (method:uuid@host:port) is decoded and its v2rayN parameter names are mapped (peer→sni, pbk→publicKey, sid→shortId, fingerprint→fp, tls/xtls→security/Reality, obfs→transport); the stored node is the standard URI. xtls=1 (retired) and unsupported vmess ciphers are rejected by name.
- Bad nodes no longer sink whole files: YAML/JSON arrays tolerate non-dictionary elements and skip bad entries one by one with a rejected count. Five named Chinese errors replace the generic "no supported nodes" line (proxy-providers-only config, HTML login page instead of subscription content, remote-sections-only config, managed config with remote nodes only, bare subscription link pasted as text). Shadowrocket .conf Reality rows that carry pbk without security=reality now convert, and .conf files are recognised by the share inbox. The pending-import card now opens a preview on tap; discarding needs its own button plus a confirmation.
- Copy-out export: a node can be copied as a standard Xray URI link and a subscription as its https URL or a sub:// wrapped link (long-press / swipe menus and the node detail page), with toasts naming the format — nodes and subscriptions can move from LilaShift to Shadowrocket and similar clients the same way they come in.
- Container-dependent pages repaired: container enumeration is diagnostic-first and the app list comes from the installed-app inventory, so True Cache Clean, Container Manager and the splash-ad lock page no longer report zero containers without a reason; the Facet write-path gate is tiered by signing method (bound-bundle and wildcard certificates pass without tokens, free-sign is told it cannot, random-bundle keeps the token path), and the sentinel no longer treats finalized builds of a blocked train as usable. The in-app token-helper download link now points to helper 1.0.5.
- One-click restore also lives on the My page (prominent entry under the brand header, same page as the Tools entry). Navigation: the recent-use write is deferred past the push transition, removing the swipe-back hitch reported on 60000007.
- Verification status: not device-verified. Local repository checks are green (Python suite, Node contracts, license check); the Swift changes are not compiled locally and are proven by the CI build only. 60000007 remains the current public release and the rollback point.

## [6.0.0] - Build 60000007 · Full import-conversion coverage with named Chinese errors, one-tap restore to recorded originals

- Network Hub imports now either convert or say exactly why not, in Chinese, at import time. Root cause of the reported "cannot be safely converted" case: leftover-parameter rejection — Xray spiderX (spx) on Reality links and mihomo client-local fields (tfo/mptcp) sank otherwise valid nodes; spx is now consumed by the TLS layer, tfo/mptcp are consumed as dialer hints, and any remaining unknown field raises a named unsupportedParameter error instead of the generic English sentence.
- Reality uTLS fingerprint is optional end to end (Xray semantics): URI/YAML/JSON imports no longer require fp/client-fingerprint/utls, and conversion fills the chrome default when Reality lacks uTLS. VLESS encryption: "none" passes; mlkem768x25519plus gets its own unsupportedEncryption explanation (upstream sing-box does not implement it); other values are named individually.
- Transports and Clash coverage: httpupgrade added (URI plus the Clash ws-opts upgrade flag), grpc mode gun passes while multi is named, xhttp/splithttp raise unsupportedTransport naming XHTTP; Clash xudp maps to packet_encoding, the convertible smux subset becomes multiplex (brutal-opts/only-tcp are named-rejected), and dialer-proxy gets the chainedProxy explanation.
- anytls and wireguard are supported end to end: anytls share links, sing-box JSON and Go-core outbound registration (anytls.RegisterOutbound); wireguard share links convert to a sing-box endpoint. The tunnel core's go.mod/go.sum are updated for the new registrations.
- One-tap restore (Tools > Backup & Restore): a new aggregate page scans every store that recorded an original value, lists what will be restored with counts, asks for confirmation, then restores item by item through the same verified paths the individual pages use — MobileGestalt whole-table restore to the earliest recorded device backup under the write lease, plus the Facet/plist stores — reporting per-item outcomes and a final cold-reboot instruction. It returns the device to the state LilaShift first recorded; it is not a factory reset. Feature registry grows to 99 entries (95 visible), directory to 84 pages.
- Verification status: not device-verified. Local repository checks are green (Python suite, Node contracts, license check); the Swift and Go changes are not compiled locally and are proven by the CI build only. 60000006 remains the current public release and the rollback point.

## [6.0.0] - Build 60000006 · Token-session repair, tiered token card, iOS 26 legacy flags, write-path hardening, third-party names removed from user-visible copy

- Token consume no longer poisons the session: the consumed-signature cache is only written after at least one token consumes successfully, and the home card re-check forces exactly one retry, so a single transient refusal no longer marks tokens stale until the app is restarted.
- Home token card is tiered by signing method: wildcard / bound-bundle-ID signings (which grant access directly) now show a muted "this signing does not need a token" instead of a red stale warning; only random-bundle-ID signings see the stale state, with a one-tap guide explaining that post-reboot token expiry is normal, plus a clipboard hand-off to the token helper. Returning to the foreground now auto-detects a freshly copied token on the home page too. The in-app token-helper download link now points at the official site (the old repository release link is dead).
- Upstream port re-verified line by line against the current upstream release: the 27.3.1 container-path resync and the removal of the post-race legacy fallback were already present verbatim. The unreleased upstream iOS 26 legacy query flags fallback (0x0900000000 / 0x0800000000) is cherry-picked into the legacy token path, so iOS 26.x devices can still obtain tokens when the standard flags miss.
- Write-path hardening, aligned with the current upstream Facet release: pre-write format validation for plist and status-bar stores, byte-exact read-back on the token write path, rollback of original bytes on failed writes, transactional badge-store writes, and preferences-daemon cache flushes around plist reads and writes.
- All user-visible copy no longer names third-party projects or authors: the About page drops the original-project/author rows, license rows are listed by license type only (full texts unchanged and still bundled), feature copy uses LilaShift's own wording throughout, and the tutorial now states the different-ID signing rule for the token helper. The companion token-helper app update (1.0.5, auto-generate on open) is tracked separately.
- Verification status: not device-verified. Local repository checks are green (Python suite, Node contracts, license check); the Swift changes are not compiled locally and are proven by the CI build only. 60000005 remains the current public release and the rollback point.

## [6.0.0] - Build 60000005 · Acquire-route correction: D layer direct on iOS 27.3+, coverage-verified legacy leases below

- Root cause, from 60000002 field evidence: on iOS 27.3+ the legacy worse_query lease can return a handle whose scope covers only the group container's own Library/Caches — a fake success. Reads under it return stale bytes (an iPhone Duo on 27.3 read its pre-write region back after a cold reboot while GestaltX itself, on the same device, read the new value) and writes under it die with EPERM at the real open. Upstream GestaltX never consults worse_query for the cache on this OS; its customization access dispatches straight to GXMGTokenAccess.
- Fix: on iOS 27.3+ the acquisition now dispatches straight to the D layer (GXMGTokenAccess), exactly like upstream, and never enters the worse_query loop. Below 27.3 the loop keeps its order, but a granted lease is accepted only after a coverage proof — a trial read of the real cache file under the held handle whose bytes must parse as a plist (the equivalent of the token-path prefix check the GX layer runs before consuming a legacy token); a lease that fails the proof is released as a fake success and the next group, then the D layer, is tried.
- Every acquisition outcome now records route evidence (`lastAcquireRouteEvidence`: which route was taken and what the coverage verification decided), so a field report can settle in one look whether a bad read or write ever held real cache access.
- Verification status: not device-verified. Local repository checks are green (Python wiring suite including the new acquire-route contracts, Node tests, license check); the Swift changes are not compiled locally and are proven by the CI build only. 60000004 remains available for rollback.

## [6.0.0] - Build 60000004 · Write-path EPERM repair, home-page probe bound, two-tier region mode, definite failure copy

- Write EPERM repair (60000003 closed-loop + 60000004 write-fix merged): one apply now runs under a single writability-verified lease. After a granted handle, writability is proven before any write (the GX layer's cachesWritable verdict on the D-layer route, an access(W_OK) check under the held lease as fallback); an unusable handle is released and re-acquired inside the same operation, bounded at 3 attempts. Total failure stops before writing and reports the diagnostics evidence (parent route, canRace, cachesWritable, errno) instead of a bare "errno=1". The device writer's three open-stage failures (lstat pre-check, open, fstat descriptor check) now carry distinct messages.
- Home page always settles: the live-access verdict behind the home device card was a synchronous probe on the main thread with no overall bound, so on some devices the page froze at "not checked" forever. The probe is now asynchronous, single-flight and hard-bounded at 10 seconds, and a timeout settles the page as "not checked" with a reason.
- Two-tier region mode on the China one-tap cards: "Region Code Only (LL)" (default, unchanged write set) and "Full US (LL + LL/A)", which also writes the sales suffix and — only when the device model is in the verified mapping table — the matching US model number, behind a prominent risk warning (a suffix or model that mismatches the hardware can make the system rebuild the whole configuration cache from factory values at restart). Restore covers all three keys.
- Failure copy names the cause: the parent-grant failure (-43 / canRace=false) now tells the user the signing profile lacks the parent-grant requirement and how to re-sign; the protected-group failure (-47) names the group; the signing-health page lists the App ID registration requirements (Siri + App Groups). The live-access probe is throttled so repeated page visits no longer re-run the full acquisition.
- Verification status: not device-verified. Local repository checks are green (Python wiring suite including the new write-lease and region-mode contracts, Node tests, license check); the Swift changes are not compiled locally and are proven by the CI build only. 60000002 remains available for rollback.

## [6.0.0] - Build 60000002 · Facet token coverage repair: multi-token import, accurate missing-Library prompt, stricter signing-health verdict

- Sandbox token import no longer loses tokens: pasted token text is now split into segments and matched per segment, so a helper export carrying several tokens (Application container, Media, Library) is extracted, consumed and stored token by token. The previous whitespace-flattening pass merged space/newline-separated tokens into one malformed blob and only the first token survived — the direct cause of the signing-health page reporting "covers 1 path" after a two-token import on the 60000001 device run.
- Facet availability prompt names the real cause: when tokens are imported but none covers /private/var/mobile/Library, the Facet gate now says the imported tokens are missing the Library path and asks for a Library token from the helper, instead of falling through to the signing-mismatch message; that message is kept for the case where no token is active and the bundle identifier genuinely mismatches.
- Signing-health verdict tightened: "usable" now requires Library coverage. Without it, the home version card and the signing page report the intermediate state "imported, covers N paths, Library missing" instead of claiming every feature is available.
- Companion release: LilaShift Token Helper 1.0.4 adds a Library-root token (issued through a subpath grant when the Library root itself cannot be resolved), so users on random-bundle-ID certificates can cover the path the Facet gate and the Facet features actually need.
- Verification status: not device-verified. Local repository checks are green (Python wiring suite including the new token-coverage contracts, Node tests, license check); the Swift changes are not compiled locally and are proven by the CI build only. 60000001 remains available for rollback.

## [6.0.0] - Build 60000001 · Version line opens at 6.0: the 58000065 combined release under the new major version

- Major version bump: marketing version 5.8.0 → 6.0.0 and build 58000065 → 60000001, applied consistently to the Xcode project, the Aurora candidate identity (Configuration/AuroraCandidate.json) and the signed-candidate export chain (the acceptance archive is now produced and verified as LilaShift_6.0.0.ipa).
- Carries everything in 58000065 unchanged, plus one fix: the live-announcement prompt and the OTA update prompt are kept out of UI-test launches, so the announcement sheet no longer blocks automated navigation checks on a fresh install (real-device behaviour unchanged).
- Verification status: not device-verified. This build is packaged through the package-only Codemagic workflow without the XCTest gate (release decision for this round); the deferred test-side fixes and the full test pass return with the next version. 58000063 remains available for rollback.

## [5.8.0] - Build 58000065 · Combined release: everything in 58000064 + subscription-import fixes + the 5.0 look restored + performance batch + Custom Resolution + in-app tutorials removed + feature capability labels + high-refresh coverage on every tab

- Carries everything in 58000064 unchanged: iOS 27.3+ read/write through the GestaltX route in the formal pages, and the ad-hoc pre-signed Full package with embedded entitlements.
- Subscription import fixes (the failures Codemagic build #23 exposed): Surge / Loon / Quantumult X .conf files are no longer misrouted into the JSON parser by their `[Proxy]`-style section headers; non-URI lines in a URI list are now counted as rejected instead of being silently dropped (an invalid Reality node is reported as such); Clash YAML with duplicate keys is parsed through a libyaml event-stream fallback with last-key-wins semantics instead of failing outright; structured formats (sing-box / Clash / Xray) keep the canonical `shadowsocks` scheme name again.
- The 5.0 look is back: purple accent and light-lavender glass tokens, the 5.0 purple-gradient primary button, and the light page background with purple glow spots return across Home, the tool directory, Device Overview, Me, the signing center, Network Hub, App Sources and the Samae / Facet pages. The larger accessibility type sizes stay.
- Performance batch: the diagnostics cache is split into three invalidation domains with incremental backup verification and debounced refresh; App Sources shows the local snapshot first, caches filter results and shares one icon cache; images go through a single image service and downloads through one bounded streaming downloader.
- New feature — Custom Resolution (clean-room): writes the documented canvas size keys through the token channel with a pre-write backup, a 50%–150% native band guard and a 90-second confirmation watchdog that restores the previous size if the new one is not confirmed.
- Wallet: the WebClips grant path now has the same 8-second timeout protection as the card grant path, so a stuck grant reports its reason instead of hanging the page.
- In-app tutorials are removed: the per-feature tutorial buttons, markers and the bundled tutorial data are gone. The only entry left is "User Guide" under Me, which opens the tutorial on the website, so guides can be updated without an app release. Every feature entry keeps its one-line description.
- Feature capability labels: every feature is annotated from live signals — whether it can run on this device / iOS / signing setup, what must be enabled first, and whether enabling it is recommended, with a one-line reason. Features whose state cannot be determined automatically say so instead of guessing.
- High refresh: the refresh-rate hint (request 80–120 Hz while scrolling, release when idle or when the page disappears) now covers every main tab — Tools, Me, Create and Network Hub join Home and Beautify Center.
- Duo and Thermal pages now state up front that on iOS 27.3 the legacy channel may be sealed off, in which case reads and writes on those pages are unavailable and re-importing a token will not help.
- Verification status: not device-verified. Local repository checks are all green (Python wiring suite, Node tests, license check, and the NetworkHubCore Swift test suite run locally); Swift compilation of the app itself is proven by the CI build only. 58000063 remains available for rollback.

## [5.8.0] - Build 58000064 · Formal release: iOS 27.3+ read/write via the GestaltX route in the formal pages + ad-hoc pre-signed package with embedded entitlements

- iOS 27.3+ reads wired into the formal pages: Device Info, the China eSIM wizard, feature-page read-backs and the other formal pages now fall back to GestaltX's MobileGestalt cache route (parent grant + race, legacy fallback) when the legacy read channel fails; iOS 27.0–27.2.1 read behaviour is unchanged. In 58000063 that route was only reachable from the developer/diagnostics experiment entry while the formal pages kept using the legacy channel iOS 27.3 sealed off — the direct cause of "device read failed" / "not read yet" on 27.3 / 27.3.1.
- iOS 27.3+ writes on the same chain: writes and reads share one access chain, and the version sentinel now releases by actual access result (a writable handle opens the gate; without one the write stays blocked with the reason shown). Every write is verified by an immediate fresh read-back, a write with no verified pre-write backup never proceeds, and restores travel the same chain.
- Bridge cleanup: the in-house bridged direct-call wiring is removed; the formal read/write paths call only through the GestaltX access layer, matching the upstream structure.
- Package shape aligned with GestaltX's official package: the IPA is now ad-hoc pre-signed with embedded entitlements (the App Groups and the VoiceShortcuts / siriactionsd mach-lookup exceptions travel with the package), so re-signing tools can detect and keep them; the 58000063 unsigned package carried no embedded entitlements at all, leaving the final signature entirely to the certificate's provisioning profile.
- Read/write failures now state the reason, including the App Groups actually found in the final signature — a group missing from the signing profile is visible at once instead of a bare "read failed".
- Verification status: Wallet card taps and the iOS 27.3+ parent-grant channel are not verified on a real device; Swift unit tests were not run (no local Xcode toolchain — CI proves compilation only). 58000063 remains available for rollback.

## [5.8.0] - Build 58000063 · Test build: wallet restored to the upstream implementation + Home cleanup + performance batch 1 + GestaltX parent-grant port (experimental), not device-verified

- Wallet: the whole wallet implementation is restored verbatim to the upstream Facet v0.2.3 original (Skins / CardStore / WalletCard / WalletCardTool). The 58000059–58000062 in-house thumbnail pipeline and scan rewrite — the layers that arrived together with the card detail-tap crash — are removed entirely; the earlier "revert" only swapped one call site and left the rewritten functions in place, which is why 58000062 still crashed. On top of the restored original, thumbnails are decoded once at scan time into a bounded cache before the cards are published, so list rows and the detail hero no longer decode on every render. If this build still crashes on card tap, a device .ips log is required to pin the exact frame.
- Home cleanup: the "?" tutorial buttons leave every Home card (device overview card included) along with the corner padding reserved for them, and the visible one-line summaries leave the shortcut/recent/search cards — Home entries are icon + name only. Tutorials remain under Profile → Tutorials; feature pages keep their own help entries.
- GestaltX parent-grant backend (experimental): the splork MobileGestalt cache route lands as an experimental D-layer, with token acquisition replaced wholesale by the GestaltX 1.2.0 hotd0g parent-grant backend (direct bookmark, Photos traversal and fid channels) instead of the earlier hd_grant_path adapter; both app variants declare the VoiceShortcuts / siriactionsd mach-lookup exception (byte-identical in Full and Free) that the 27.3+ connection needs. Reached only from the developer/diagnostics area — not wired into Home or any feature path — and file-level verified only; whether the parent grant yields a writable directory on iOS 27.3+ still needs a real device.
- Performance batch 1: all foreground due checks (signing expiry, source refresh and friends) now run through a single coordinator with a 60-second minimum interval instead of firing independently on every appearance, and the Home status card reads SigningCenter's cached overview instead of recomputing it.
- Test build only: not a stable release, no OTA / site change; 58000062 remains available for rollback. Not verified on a real device; Swift unit tests were not run (no local Xcode toolchain — CI proves compilation only).

## [5.8.0] - Build 58000062 · Stability build: regression fixes + Home grouping/sort adjustment (styling unchanged) + signing-check cleanup, not device-verified

- Wallet card detail-tap crash: scan thumbnail production reverted to the long-proven pipeline (the 58000059 / 58000061 output changes were the regression's covariate; the detail open path is incompatible with the new output), and the detail photo picker now decodes bounded. The exact native crash frame still awaits a device .ips log; this build needs device re-verification.
- App source loading chain: catalog downloads get their own timeout budget (30 s stall / 60 s total, no longer inheriting the 600 s IPA branch), the parse deadline is a real race, network errors surface the underlying URLError code and stage, and loading can be cancelled. The 91Sign source itself is slow (2–7 s TTFB); the old generic message hid the real cause.
- Cross-App Cache Usage page now scans in batches of 10 with partial results, an 8 s per-app deadline, progress text and a stop button — no more endless spinner.
- Node import page gains a visible subscription address field with a paste button (the old field was an unlabelled secure field whose input was masked by dots); an empty address now focuses the field with an inline hint.
- New tiered cache cleaner + storage analysis (design reference: WQ Files, no code copied): per-app cache ranking, a safe tier (Library/Caches, tmp), a per-item confirmation tier, and hard-excluded system areas; freed space is reported from read-back deltas only. On iOS 27.3 the page labels itself experimental.
- Wallpaper catalog errors split by cause, and loading auto-saves the source draft first.
- Home grouping and sort adjustment (styling unchanged): scenario groups — Signing & Install, Device Boost, Network & Location, Beautify, Cleanup & Tools — lead, high-frequency features sit at the front of each group, and the eSIM wizard, splash-ad lock and cache cleaner join their groups near the front.
- Signing Health cleanup: the wildcard-certificate, container-entitlement (MCM) and channel-signing-summary rows and the English debug footer are removed, the token card title drops the "(blobswap)" jargon, a one-line overall verdict heads the page, and a Bundle ID mismatch is explained in one plain sentence only when it actually blocks the expiry read — no more red cross.
- Usage-copy cleanup: Home entries show icon + name only; standalone how-to paragraphs leave feature pages, and all tutorials live under the new "Tutorials" entry on the Profile tab, grouped with the same names and order as Home.
- About cleanup: the Full Source Code and Disclaimer cards and the upstream-attribution footer leave the legal page surface; upstream copyright, the full GPL-3.0 text and source addresses remain inside Third-Party Notices and the license pages.
- This build has not been verified on a real device; 58000060 / 58000061 remain available for rollback.

## [5.8.0] - Build 58000061 · Development candidate, device acceptance pending (not a stable release)

- New "Splash Ad Cache Lock" (ported from Erosion-CN, GPL-3.0): checks other apps' containers against a dedicated table of 66 paths across 23 apps, locks each target (purge + read-only placeholder + locked directory mode) or restores it, with read-back verification after every operation and real failure reasons. Stops locally cached splash ads only; live network ads still need a proxy ruleset. Needs the container access channel: from iOS 27.3 beta 2 that channel is blocked by the system, and the page says so instead of offering dead actions.
- Fixed Wallet Cards crashing on open: the automatic scan on page entry is now per-card fault tolerant, checks file size before reading, validates pixel dimensions and builds bounded thumbnails; one malformed card loses only its own thumbnail instead of killing the page.
- Fixed large app sources spinning forever while parsing: date formatters are now shared instances and parsing has a 20-second deadline that surfaces a concrete error (the 32MB source download cap is unchanged).
- Token Helper download now points at the official self-hosted URL (the old GitHub repository went private and its link died).
- New step-by-step eSIM wizard for the China-model iPhone 18 Pro Max (A3718): a device self-check and iOS capability label come first, then six guided pages with confirm-to-continue on key steps; steps that modify system values verify by read-back before advancing. iOS 27.3 blocks new core writes, so a 27.3 device is told on the first step that it cannot add eSIMs.
- This build has not been verified on a real device; 58000060 remains available for rollback.

## [5.8.0] - Build 58000037 · Development candidate

- Backup and plist imports now go through a copy-mode document picker with format sniffing and routing; an unverifiable own-backup proof warns instead of rejecting, preference restore asks for confirmation, and imports read asynchronously with a busy notice. Device acceptance pending.
- Pairing channel card and full-width acceptance layout; OTA variant is chosen by Packet Tunnel presence; network leak checks fall back across multiple servers; VPN rule limit raised to 20,000 with grouped trie matching. Device acceptance pending.
- Fix English subtitles on Home (Duo adaptation and 32 catalog entries now localized), certificate expiry now reads imported signing material, VPN status guides to setup. Device acceptance pending.
- Home reorder by task with status card, favorites and recent; App Liquid Glass writers for Weibo/X/WeCom plus QQ/Bilibili container fixes; global high refresh; thermal/OTA tweaks and signing health check. Device acceptance pending.

## [5.7.0] - Build 57000009 · Development candidate

- Start from 5.6.0 and require the phone, tablet and package checks before delivering a candidate.

## [5.6.0] - Build 56000001 · Released

- Home now separates reported hardware facts, available storage and pending checks. All five tabs use a shared lavender background.
- Shared-file discovery preserves the selected tab. Tools support categories, favorites, recently opened items, custom order and visibility.
- Preferences can be exported, compared and restored with conflict detection and a checked local copy. Network configurations remain separate.
- The subscription manager distinguishes cancellation, failures and partial updates. Node sharing removes private fields.
- Create adds a searchable personal gallery, crop previews, file conversion, export and cache controls. Version history shows errors with a retry action.
- Simulator component checks are separate from product validation. No release or on-device upgrade is claimed.

## [5.5.2] - Build 55020001 · 2026-12-12

- Resume an interrupted introduction without granting consent. Use the existing tabs for category shortcuts.
- Preview device restore changes and verify the selected bytes again. Show source metadata for new backups.
- Respect automatic check and download preferences, separate ignored builds by channel and distinguish verified downloads from installs.
- Await subscription refreshes and ask for fresh location evidence on return to the foreground.

## [5.5.1] - Build 55010001 · 2026-12-12

- Fix DVT virtual location "VPN interface detected, developer service unresponsive": RemotePairing port is no longer hardcoded to 49152; on silence the app discovers `_remotepairing._tcp` candidates via Bonjour and verifies each through the tunnel. Pairing button becomes secondary once paired.
- New install pipeline (AFC upload + installation_proxy) with FFI features enabled; unit-tested, device install pending acceptance.
- Diagnostic discipline rollout, log-field whitelist export, OTA resumeData session-identifier compatibility check.
- Localization governance batch 1: equivalent-key call-site convergence, key set unchanged.

## [5.5.0 Build 55000020] - Official Release

- Fixed the on-device launch-artwork failure that 55000019's real-device test exposed: the store opened the target app's data container to build its directory handle before acquiring the device-access lease, so the sandbox refused every operation with EPERM ("Operation not permitted") even though the page itself now opened. The directory is now constructed inside the lease, matching the customization and dialer-skin stores, and the App Sounds store — which had the identical ordering bug — is fixed the same way. New source-order regression pins keep the directory construction inside the lease closure in both stores.
- The cross-app file browser (W6) now enumerates and measures directories through leased GX entry points that do the file work inside the lease and return only results, and its remaining lexical path gates are removed; the splash-ad path check and cross-app cache stats run their scans under the lease when a container is not directly readable.
- Lease-candidate groups now keep their signing order instead of being re-sorted alphabetically, dead no-op access calls and a dead single-group API are removed, the voice-memo export copies under the lease, and the model-cache probe reports the real denial instead of a gate's.
- Notification-sound capture is now a LilaShift feature: the capture page reuses the app's own DVT pairing record, checks the LocalDevVPN loopback tunnel and the device log service, and is wired into the App Audio Library. On this build the device library cannot yet open the log stream itself, so the page runs every check and then stops with that reason shown — it never pretends a sound was captured. The W12 guides were rewritten to LilaShift's own pairing and capture flows and no longer send users to the upstream app.
- Full brand and design pass: the original logo, made transparent, is now the app icon, in-app mark and About artwork; status and brand colors are trait-adaptive with audited contrast in light, dark and increased-contrast modes, and the primary button gradient was deepened so its label stays legible end to end; content cards use an opaque surface while Liquid Glass stays on functional layers only; the typography scale is back on system text styles with monospaced digits for data; the home tab is reordered into device overview, featured tools, recent changes and all categories; search uses the system searchable behavior; a first-launch brand splash and a three-page introduction were added, and the safety notice gained a browse-first read-only exit that only asks for confirmation at the first write; the About page is reorganized into brand, contact-the-author (fa@fafa888.uk and fafa5@muse.ai, Mail links with a prefilled subject), resources, legal and a footer; the duplicate "Backups" row in the profile tab was a name collision — the classic restore hub is now labeled "Restore", leaving "Backups" to the backups page alone.

## [5.5.0 Build 55000019] - Candidate

- Completed the container-access fix that 55000018 started. The same lexical path check still guarded the remaining features whose targets live outside this app's own containers, and each was refused on every device: the dialer skin (the Phone app's data container) and proxy module injection (a proxy client's AppGroup container) now run their file work while holding the device-access lease, like the three stores fixed in 55000018; the four SystemGroup features — asset tag writes and fake-supervision cleanup now write under the lease, while crash-report scanning and powerlog telemetry read directly and report the real error instead of a gate's invented one, and report cleaning keeps a reachability check before deleting; the shared AppGroup full scan now enumerates the parent directory under a GX lease instead of coming back empty.
- The version sentinel's gate is now one predicate, `VersionSentinel.gatesFunction`, used by the App Sounds tile, System Settings, the restore engine and the cross-app browser/stats: a confirmed blocked build and a build that cannot be read at all still refuse up front with guidance, and an unparsable build string fails open to the on-device lease probe, exactly as classified since 55000017.
- The GX lease path (`acquirePath`) now shares the Tier C fallback: lease candidates come from one rule in `GXEntitlementsReader` — the usable App Groups, or the first signed group when none resolves a container — so a re-signed build whose groups do not resolve no longer fails every GX lease before it starts.
- `worse_query` is serialized behind a global mutex, aligned with Erosion-CN: concurrent acquisitions can no longer interleave the Library/Caches symlink swap the exploit performs around each query.

## [5.5.0 Build 55000018] - Candidate

- Fixed third-party container access being refused after it had already been proven. Launch Artwork, App Sounds and PosterBoard customization resolved another app's container through the device-access lease and an identity check, then rejected it with a lexical path check that only allows this app's own home and group containers — a shape no third-party data container can ever have, so every third-party app was turned away. The file work now runs while holding the access lease, the same shape as app enumeration, so opening a third-party app reads, applies and restores as designed. The version sentinel and the lease group fallback are unchanged.

## [5.5.0 Build 55000017] - Candidate

- Launch artwork is a real feature again: pick an app to read its current launch image, save it, apply a replacement and restore the original, through the same device-access channel as the other tools. The local-preview-only page and its "system launch screen unavailable" banner are removed; existing launch-image backups keep working.
- Device-access lease group discovery now falls back the way Erosion does: when no signed App Group resolves a container, the lease is attempted with the first signed App Group instead of failing before it starts.
- The version sentinel no longer blocks on a build number it cannot parse: an unparsable build is fail-open and the on-device lease attempt decides. The blocked threshold (24C5049d) is unchanged, and the device build is now recorded in the access diagnostics log.
- The Packet Tunnel extension's source entitlements now carry the same application groups as the signed build (group.com.fafa.lilashift.aurora and systemgroup.com.apple.mobilegestaltcache), so a source-built package matches the hand-signed one.

## [5.5.0 Build 55000016] - Candidate

- Restored the upstream live-lease device access (the Build 55000012 route): the device-access engine is linked into the app again, and the product-isolation exclusion plus the always-failing placeholder are removed, so reading, writing and restoring the system MobileGestalt cache go through the live access channel.
- Launch artwork explains the iOS access limit and supports a persistent local preview, Photos export and reset. Existing backups stay in their original location.
- The app icon, in-app mark and launch screen use matching light and dark Aurora artwork.
- MobileGestalt system access uses only the authorization actually granted to the running app. AI and eSIM retain their existing preset behavior and now have a joint plist round-trip test.

## [5.5.0 Build 55000015] - Candidate

- Live MobileGestalt reading, writing and restoring now take the upstream GestaltX device-access route verified in Build 55000012: the worse_query engine is linked into the app again, the product stub that shadowed it is removed, and the file store acquires the upstream lease (each usable App Group tried in turn, the -4 setup retried after creating Library/Caches). The direct-container inspection remains as a diagnostic and no longer gates the live route on its own.

## [5.5.0 Build 55000014] - Candidate

- MobileGestalt Control reports the effective iOS authorization, the availability of the system cache and plist import, and the last successful live read or failure. Local changes stay in the plist workspace.
- The GitHub candidate retains the Share and Packet Tunnel extensions in a single unsigned iPhoneOS IPA.

## [5.5.0 Build 55000013] - Candidate

- Aurora uses its own beta feed. The update screen filters history by the selected channel and routes installation packages through the signed channel manifest.
- App-local configuration imports remove an unverified first copy only when its bytes match the failed transaction. Backup and rollback fixtures cover byte-exact restoration.
- The candidate checks the installed system authorization before accessing MobileGestalt. The plist details display its source, snapshot time, cache fields and SHA-256. System writes recheck the on-disk backup first and record interrupted transactions for inspection.
- The maintainer confirmed live MobileGestalt reads on an iPhone Air with iOS 27.0.1 for Build 55000012. Device writes, read-back, recovery, same-signer upgrades and final signing still require separate acceptance.

## [5.5.0] - 2026-12-05

Version `5.5.0`, build `55000008` — an Aurora candidate. The bundle identity (`com.fafa.lilashift.aurora`) is retained. A same-signer upgrade from 5.4.0 requires device acceptance.


- Device reading is now a three-tier honest model: public device facts (model, system version and build, native Apple Intelligence support, live probe answers) come from system APIs and always display; a MobileGestalt document is opened by importing the plist in Files or via share — a file whose ownership cannot be verified imports as a read-only preview with restore locked, and a file proven to belong to another device is still rejected; where live reading of the system cache is unavailable on an installation, the app states the true reason and offers the import route instead of one blanket failure alert.
- Build 55000008: fixed the device-access strings (the live-read unavailable reason, Read Device Status, Import MobileGestalt File, the import verification prompts and Update Available) rendering in English on non-English devices. The translations existed in the string catalog but the keys were missing from the localization generator's source table, so packaged builds regenerated the catalog without them; the keys are now in the generator sources and all language mirrors, and ship in all 10 locales.
- Build 55000007: the Open Source & Legal page no longer carries the Technical Sources detail list (license texts, the GPL v3 text and statutory attributions are unchanged); the legal, privacy, compatibility and license pages now sit on the same Aurora page background as the rest of the app instead of the system list background.
- Acceptance fixes (build 55000006): the in-app brand logo now uses the same artwork as the desktop app icon; every document page's header offers the MobileGestalt file import next to Read, with the true reason shown when live reading is unavailable (the reason text is localized); the home Smart Status card now reports real states — software update from the OTA checker, backup status from the actual backup index, pairing status from the stored DVT pairing — instead of permanent "Not Checked" placeholders.
- The China AI page shows the public device profile, separates live capability, document capability, native support and configuration state, and offers an in-app file importer.
- Network centre, encrypted library backups (v1 import, v2 export with integrity manifest) and all 5.5.0 quality work from the release-candidate line are included unchanged.
- Scope note: like the delivered 5.4.0 packages, this build ships the Share extension and no Packet Tunnel extension; system-level Packet Tunnel mode requires the signed acceptance pipeline.

## [5.5.0] - 2026-12-03

Version `5.5.0`, build `55000001`. Aurora Pro is the only interface and distribution target. The existing LilaShift bundle identity is retained. A test release requires successful CI and IPA verification; the OTA stable channel stays on 5.3.0 until device acceptance.

### Added — Integration and routing

- One canonical entry registry: 62 audited entries resolve to 58 canonical routes plus 4 compatibility aliases, used by Aurora, shortcuts and share links — no duplicate pages for the same feature.
- One Aurora window owns the document and diagnostics. Verified plist and wallpaper handoff, MG review and backups, and category-specific tools are accessible from Aurora; classic navigation and its mode switch are retired.
- Aurora external intake: shortcuts and share links select the Network tab and open the protected Network Hub on the existing navigation stack — no second stack, no unprotected page, no duplicate push.

### Added — Network

- Node lists use a cancellable background projection (filter, sort, grouping) keyed by query and library revision; stale results can no longer overwrite newer ones.
- Shared egress request pool with bounded scheduling: subscription refreshes run at most 3 in parallel, node probes at most 8 concurrently, and network changes invalidate in-flight results by generation.

### Changed — Performance groundwork

- Dashboard data paths unified: home diagnostics snapshots are computed once and reused instead of being recomputed per page.
- Wallpaper previews are composed off the main thread with a bounded decode cache; custom wallpaper packs render 512 px display thumbnails while originals and export paths are unchanged.
- Search uses one shared index with debounced queries; disk capacity on the home page is read asynchronously.
- A performance gate suite (XCTest measures, deterministic fixtures for an 80-image library and a 1000+ node library, and a baseline comparison tool) is in the repository. No frame-rate, launch-time or memory figure is claimed for this release: those numbers ship only after Instruments measurement on a real device.

### Fixed

- Device information on the Aurora home page showed the raw hardware identifier (for example iPhone18,4) under the Architecture label. It now shows the marketing model name, the compiled CPU architecture, and the hardware identifier on its own row; unknown identifiers are shown verbatim, never guessed.
- The language entry opens the real iOS app settings. Aurora uses the existing theme if set; otherwise an explicit earlier appearance setting is carried forward. The existing home wallpaper can still be shown in Aurora, and the pairing row presents the recorded DVT state rather than assuming a connection.

### Known limitations

- The ad-hoc / OTA-distributed IPA does **not** include the PacketTunnel extension; packet forwarding requires a formally signed build.
- Real-device acceptance outstanding: DVT location persistence over 1/5/10/30/60 minutes, pairing flows, Network Hub forwarding, and Instruments performance measurements. Until those pass, 5.5.0 remains a pre-release.

## [5.4.0] - 2026-12-02

Version `5.4.0`, build `54000001`. Release Candidate: the full CI gate (1242+ tests, SwiftLint, licenses, IPA verification) passes for this build, but real-device acceptance is still outstanding, so this version ships as a pre-release until device verification completes. The OTA stable channel stays on 5.3.0; 5.4.0 is distributed through the beta channel.

### Added — Aurora interface

- The Aurora interface is integrated: five tabs (Home, Tools, Network, Studio, My), seven themes, global search, favorites and recent use, all driven by a single feature registry (62 entries) whose statuses and routes were audited entry by entry for this release.
- Tapping a feature opens it directly — no intermediate detail page, no second tap. The classic interface remains available through the shared Aurora toggle (classic About → Interface, or the My tab switch), with no restart and nothing deleted.

### Added — Network Hub

- Network Hub integrated: subscription import and node management, smart routing, DNS templates and diagnostics, protected by the existing biometric lock. Network Hub and Node Subscriptions are registered as available in Aurora with direct routes.

### Changed — OTA hardening

- Root-manifest signature verification is now mandatory: the client verifies `manifest.sig` (Ed25519 over the raw manifest bytes) and fails closed when the signature is missing or invalid.
- Signing-key rotation and revocation: verified root manifests can announce a successor key; revoked key IDs are rejected. The admin workflow gains a `revoke-key` action.
- Endpoint health checks for the six OTA endpoints (root manifest, root signature, channel manifest, resource index, announcements, revocation list), exposed in the update center.
- Software Update is pinned at the top of the My tab's Data & Updates section in Aurora.

### Known limitations

- The ad-hoc / OTA-distributed IPA does **not** include the PacketTunnel extension; packet forwarding requires a formally signed build and is pending real-device acceptance.
- Three advanced entries (launch artwork, file browser, dashboard advanced items) still open in the classic interface from Aurora.
- Real-device acceptance outstanding: OTA in-app update flow, Network Hub packet forwarding, Aurora pages beyond the first device check, and Instruments performance measurements.

## [5.3.0] - 2026-12-02

Version `5.3.0`, build `53000001`, published through the OTA release pipeline; see the GitHub Release `v5.3.0` for the IPA and its SHA256 checksums. OTA end-to-end flows still require real-device acceptance and are not marked device-verified.

### Added — OTA Update Center

- Software Update in Settings: automatic and manual update checks, current/latest version and build display, Stable/Beta/Nightly channels, semantic version comparison, iOS compatibility checks, bilingual changelogs, release date and package size.
- Downloads with progress, speed and remaining time, pause/resume/cancel, resumable transfers with automatic retry, Wi-Fi-preferred downloads, free-space checks, and SHA-256 integrity verification.
- Release-manifest Ed25519 signature verification with replay and downgrade protection, release history browsing, per-version ignore, revoked-version warnings, share-sheet handoff to signing tools, download cache management, and configuration backup before updating.
- Remote Resource Center: versioned remote data (network rules, DNS templates, ad-rule structure, device database, MG key database, compatibility matrix, wallpapers index, tutorials, FAQ, preset themes, diagnostics rules, recommendations) with SHA-256 checks, atomic replacement, rollback to the previous version, restore-to-defaults, and offline cache.
- Message Center: announcements (release, maintenance, feature, security, compatibility, emergency, general) with read/dismiss state; high-severity security announcements stay visible.
- Feature flags with minimum iOS / minimum client version / rollout percentage controls, distributed remotely as data only — no remote code execution.
- Admin Center: a static management page under `docs/admin/`; all management actions run through protected GitHub Actions workflows (`workflow_dispatch`) with GitHub identity, and audit trails come from Actions run records and commit history. No tokens or private keys are stored in the app, the page, or the repository.
- OTA documentation: `docs/OTA.md`, `docs/OTA-ADMIN.md`, `docs/OTA-RESOURCES.md`, `docs/OTA-RELEASE.md`, `docs/OTA-INSTALL.md`, `docs/OTA-FAQ.md`.

### Included — 5.1.3 performance fixes (from PR #28)

- The 5.1.3 hotfix code from PR #28 is merged into this release line instead of shipping separately: PerformanceMonitor sample caps, the blank IPA-audit-page fix (the List-rooted page embedded in a ScrollView host), and removal of interactive glass from static content cards to reduce scrolling jank. PR #28 itself remains open for the user to close; its code changes are carried here.

### Notes

- Non-jailbroken iOS cannot silently replace the app: OTA downloads and verifies the IPA, installation is completed by the user through a legitimate signing tool (see `docs/OTA-INSTALL.md`).
- OTA end-to-end flow still requires real-device acceptance; it is not marked device-verified.
## [5.1.3] - Unreleased

Candidate build `51000004`. Smoothness hotfix driven by 5.1.2 real-device feedback. This entry does not imply real-device validation: 5.1.3 ships as a Pre-release until scrolling smoothness and DVT pairing are re-verified on a device.

- GlassCard: static content cards now use regular (non-interactive) Liquid Glass. Interactive glass continuously recomputes refraction and highlights and was the top suspect for the scroll frame drops reported on 5.1.2; real controls keep their interactive styling.
- GlassBackground: the three full-screen light spots no longer use live blur (radii 80-90). Radial gradients produce the same soft falloff as a static raster, so the background is no longer re-composited while scrolling.
- Fixed: the IPA security audit page rendered blank on a real device in 5.1.2. The page's root is a List (its own scroll container) and it was embedded inside ScrollView hosts, which collapsed it to zero height. Both hosts are fixed: the Home diagnostics detail page hosts it directly, and the dashboard diagnostics page now links to it full-page.
- PerformanceMonitor: samples per label are capped at 512 (oldest dropped) instead of growing without bound; a regression test covers the cap.
- The DVT pairing implementation is unchanged and under regression protection.

## [5.2.0] - Unreleased

Introduced the Network Hub basic compatibility beta with local subscription and node management, server TCP measurements, public endpoint checks, DNS-over-HTTPS diagnostics, and encrypted backups.

## [5.1.2] - Unreleased

Candidate build `51000003`. This entry does not imply an IPA, a Release, or real-device validation.

- Removes the retired Reloc MFi route from the UI; DVT remains the location route.
- Retains the seven feature groups, unified feature cards, Liquid Glass styling and BrandMark updates.
- Includes the previously omitted feature-card, category, UI and tool-routing tests in the Xcode test target.
- Uploads snapshot candidates and XCTest evidence for review without automatically writing back to the branch.

DVT pairing, map movement and all appearance modes still require real-device verification. See [the verification record](docs/RELEASE_5_1_2.md).

## [5.1.1] - Unreleased (prepared 2026-11-30)

Patch update from the 5.1.0 source lineage. In-app version `5.1.1`, build `51000001`; expected IPA file `LilaShift_5.1.1.ipa`. The exact source, CI and artifact evidence is tracked in [the 5.1.1 record](docs/RELEASE_5_1_1.md). This entry does not assert that a release has been published or a real device has been tested. This is a **Stable** (not pre-release) release once published.

### Fixed — DVT pairing (real-device failure, 2026-11-30)

- At's real-device pairing attempt on 5.1.0 (iPhone Air, iOS 27.0.1) failed at the handshake: Settings showed "Pair with LilaShift", he entered the 6-digit lock-screen passcode, then the page spun forever with no success and no error. Root cause: iOS suspends the app when the user leaves for Settings, and the whole pairing accept runtime (Rust tokio + Swift countdown / timeout) freezes with the process — the device connects, sends the handshake, and gets no reply. 5.1.0 held no background keep-alive on the pairing path.
- Background keep-alive: `BGContinuedProcessingTask` (same shape as the published AltLoad app on the same stack) submitted at `startPairing()` and released when the accept ends, plus a `beginBackgroundTask` bridge (~30 s, transition only).
- Split accept: Rust only binds + generates the identity (`pairable_host_prepare`); Swift publishes with NetService and owns a POSIX listener (no more invisible mdns-sd broadcast, no more unobservable port/connection). The split API already exists at the pinned idevice commit `c8fff6d7` — no pin move; only the code setter is a local Rust patch (`FFI/patches/idevice-fix14-preset-code.patch`).
- Preset 6-digit code: generated, set on the handle, shown, delivered and copied to the clipboard before the user leaves the app, so the user holds the code before going to Settings; notification authorization is requested at `startPairing()`.
- Diagnostics D1–D5: bind port / inbound connection / PIN callback / accept return reason / background-task state, events only, never code values or keys, with in-app view + export.
- Residual protection: generation numbers, late results discarded, a retry while the old accept is in flight is refused with `.pairingRetryBlocked` and named in the UI; the broadcast is now stopped when the attempt ends (it previously stayed up).
- Pairing UI renders four states distinctly: waiting / connected-handshaking / handshake-unresponsive / timeout naming the stage. 16 new localization keys (2766 → 2768 keys).
- The pairing fix itself is **not yet device-verified**: At tries the new build once; if it still fails, the in-app diagnostic export shows which of D1/D2/D3 is missing.

### Fixed — compile errors found by CI

- `DVTPairableHost` stored closure properties wrongly carried `@escaping` (illegal outside parameter position); removed.
- `DVTPairingAdvertiser` `return nil` inside `withLock` had no contextual type; the callbacks now carry explicit types.
- `DVTPairingHostRunner` could not find the `pairable_host_*` split symbols: the CI xcframework cache key (`v3`) predated fix14's header change, so CI restored a stale pre-fix14 xcframework. The cache key is now `v4` in all three workflows, and the build script refuses a cached xcframework whose header lacks the split declarations.
- `BGContinuedProcessingTaskRequest` needs `title`/`subtitle` on the iOS 26 SDK; both now come from `dvt.*` localization keys.
- `DVTPairingListener` bare `close(fd)` was shadowed by the class's own `close()`; now `Darwin.close(fd)`.
- A test function with a bare `try await` outside do/catch is now declared `async throws`.

### Changed

- Version 5.1.0 → 5.1.1, build 51000000 → 51000001.
- Home snapshot references re-recorded (4 files): the only pixel difference is the dashboard header version digit, "LilaShift 5.1.0" → "LilaShift 5.1.1".

### Verification and limits

- CI for this version must pass build, Swift tests, SwiftLint and license checks at the same source revision. Previous 5.1.0 passes are not a pass for 5.1.1.
- The pairing fix and DVT location simulation on iOS 27.0.1 are **unverified**: there is no real-device evidence that `LocationSimulation` takes effect on 27.0.1, and GeoPort Desktop has a public iOS 27 report of "shows success, map does not move" (issue #195). The acceptance test is the map's blue dot actually moving, not a successful DVT return.

### Known issues

- DVT on iOS 27.0.1 unverified (see above); FFI gaps G-1 (re-pairing always mints a fresh identity) and G-2 (RSD handshake UUID has no FFI binding yet). U-A discovery half is now confirmed by At's real-device test (2026-11-30): "Pair with LilaShift" appeared in Settings, so the mdns-sd broadcast works in the sandbox; the accept path is what fix14 reworks and is not yet device-verified. U-B (the real iOS 27.0.1 location-reset window) still unproven.
- One-way mutual exclusion only: the Reloc page cannot block itself while DVT is simulating.
- BrandMark (white-background new logo) shows as a white square in dark mode until a screenshot decision is made.

## [5.1.0] - Unreleased (prepared 2026-11-30)

Minor update from the 5.0.0 source lineage. In-app version `5.1.0`, build `51000000`; expected IPA file `LilaShift_5.1.0.ipa`. The exact source, CI and artifact evidence is tracked in [the 5.1.0 record](docs/RELEASE_5_1_0.md). This entry does not assert that a release has been published or a real device has been tested. This is a **Stable** (not pre-release) release once published.

### Added — DVT virtual location, a second virtual-location route (alongside Reloc)

- DVT virtual location (idevice FFI v0.1.68, MIT, pinned to `jkcoxson/idevice@c8fff6d7`): a second virtual-location route that coexists with Reloc. It needs on-device pairing (iOS 27+ native pairing, 6-digit code) and the external LocalDevVPN app (`localdevvpn://enable?scheme=gestaltx`); it needs **no MFi credential**. Reloc still needs the user's own MFi-v3 credential. The two routes must not run at the same time: the DVT page blocks starting while Reloc is running; the reverse direction cannot be enforced from the DVT side (see Known issues).
- VPN jump + launch prompt: an explicit entry button opens LocalDevVPN, and returning to LilaShift re-probes the tunnel (utun `10.7.x.x` interface + TCP `10.7.0.1:49152`, up to 6 s). A callback arriving does not mean connected. No silent background auto-connect; the launch switch only controls whether a prompt is shown.
- Matching mechanisms M1–M16: pairing verification, tunnel, RSD handshake, DVT channel and keep-alive are shown per mechanism with success / failed / timed-out / needs-re-pairing states and distinct recovery text (VPN-not-connected is never reported as pairing-invalid).
- Session-level confirmation: after `set`, the app reads its own location once and only reports confirmed when the reading is within 100 m **and** `isSimulatedBySoftware` is true. This does not prove the map's blue dot moved.
- Localization: 124 new `dvt.*` keys across all 10 supported locales (2626 → 2750 keys). The six non-Chinese locales other than English fall back to the English value pending real translation; Traditional Chinese is translated.

### Added — Dark mode fixes and new logo

- Dark-mode token layer: `gestaltAccent`, `lavenderDeep` and `lavenderBlue` are now trait-adaptive (light values frozen); status colours are brightened in dark mode; the dark hero tint is its own card colour (`#402E66`, one step brighter than the dark page). Body-text tokens now meet WCAG AA 4.5:1 in both variants, covered by the new `DVTDarkContrastTests` (light status colours were never AA and stay frozen — see the test's pinned-value case, not a re-grade).
- Reloc page dark-mode fixes (R9/R10): `RLTheme` colours are trait-adaptive; the dead `AppAppearanceMode` second appearance system is removed (one historical comment line remains in `CredentialStore.swift`).
- New logo: AppIcon and AppMark both switch to the compact dual-L mark (1024×1024, SHA-256 `90942a27…b200`); the old purple-flower logo is retired. The white-background mark on dark mode is pending a screenshot decision (see Known issues).

### Changed

- Version 5.0.0 → 5.1.0, build 50000003 → 51000000. Navigation wiring: catalog 45 → 46 page items, 91 → 92 total; destinations 10 → 11; home sections 10 → 11.
- Fixed a compile error found in verification: `GlassSecondaryButtonStyle` used the undefined `Color.heroTint`; it now uses `GlassTokens.heroTint`.
- Three out-of-scope count assertions updated to the new totals (W11LiquidGlassTests, W12PairingGuideTests, CamloStudioTests: 45/91 → 46/92).

### Verification and limits

- CI for this version must pass build, Swift tests, SwiftLint and license checks at the same source revision. Previous 5.0.0 passes are not a pass for 5.1.0.
- Real-device installation, eSIM, Apple Intelligence, restore behavior and DVT location simulation have not been measured for this version. No risk-free upgrade or measured performance improvement is claimed.
- DVT on iOS 27.0.1 is **unverified**: there is no real-device evidence that `LocationSimulation` takes effect on 27.0.1, and GeoPort Desktop has a public iOS 27 report of "shows success, map does not move" (issue #195). The acceptance test is the map's blue dot actually moving, not a successful DVT return.

### Known issues

- DVT on iOS 27.0.1 unverified (see above); FFI gaps G-1 (re-pairing always mints a fresh identity) and G-2 (RSD handshake UUID has no FFI binding yet); unproven items U-A (Rust mdns-sd multicast inside the iOS sandbox) and U-B (the real iOS 27.0.1 location-reset window; keep-alive uses the most conservative public precedent, 5 s).
- One-way mutual exclusion only: the Reloc page cannot block itself while DVT is simulating.
- BrandMark (white-background new logo) shows as a white square in dark mode until a screenshot decision is made.

## [5.0.0] - Unreleased (prepared 2026-11-28)

Major update from the 4.2.1 source lineage. In-app version `5.0.0`, build `50000003`; expected IPA file `LilaShift_5.0.0.ipa`. The exact source, CI and artifact evidence is tracked in [the 5.0.0 record](docs/RELEASE_5_0_0.md). This entry does not assert that a release has been published or a real device has been tested.

### Added — Wave 1 diagnostics and audit (23 features)

- Device diagnostics (W1, DeviceKit-inspired, MIT): live screen metrics (points/pixels/scale), biometrics state, Low Power Mode, brightness and free disk space, plus an iPhone model table (iPhone 6 through iPhone 18 Pro Max, including iPhone Air `iPhone18,4`) with published screen facts. No DeviceKit dependency; readings use public iOS APIs.
- Structured log (W2): levelled operation log with search, filtering and JSON/text export. It records only this app's own operation events; it contains no network request records.
- IPA security audit (W3, WQGuard-inspired, MIT): Mach-O parsing (fat binaries, load commands, `svc #0x80` scan), code-signature SuperBlob / Slot 5 XML / Slot 7 DER analysis, IPA package scanning with Zip-Slip and decompression-bomb guards, a threat catalog with a four-level verdict, a CVE radar (all 13 scores re-verified against NVD — upstream scores were not used), and JSON/Markdown/text report export.
- MobileGestalt key table (W4): 943 Apple Wiki keys with readable names and descriptions, verified key-by-key against worstgestalt (GPL-3.0, not AGPL), plus 122 reviewed Simplified Chinese names. The table is regenerated by LilaShift's own generator; no upstream file was copied.
- Network probe (W5, ip-tools-inspired, MIT): ping and traceroute over an unprivileged ICMP socket, with min/avg/max/stddev/jitter/loss statistics, plus egress ASN/BGP lookup via RIPEstat. Private addresses are refused before any request; offline state is shown honestly.
- File browser (W6, Erosion-CN v1.0.8 / WQFiles-inspired, GPL-3.0): multi-select with batch share and pack-as-ZIP, recursive folder import with a keep-both-or-overwrite choice, read-only cross-app browsing with per-app cache statistics, and a splash-ad path table (all paths marked pending verification). No batch delete, no ad-cache locking, no cross-app cleanup.
- Navigation wiring: the five new pages join the feature catalog (13 → 18 page items, 59 → 64 total) and the home diagnostics sections (11 → 15). The MG key table enhances the existing field editor instead of adding a page.
- Localization: 281 missing Wave 1 strings added across all 10 supported locales (1934 keys total); the localization suite is green again. Twelve fragment keys that carried a leading/trailing space inside `L(...)` were fixed in code (spaces moved into the concatenation); rendered English output is unchanged.
- Licenses: Wave 1 third-party notices merged into `THIRD_PARTY_NOTICES.md` (§12) with three new bundled MIT texts (DeviceKit, WQGuard, ip-tools); the in-app notices stay byte-identical.

### Added — Merge with 4.2.0 and the official-API build (build 50000002)

- One IPA now holds the full 4.2.0 feature set (verified: all 425 files of the 4.2.0 release are present in this tree, so no 4.2.0 feature was missing or needed to be added back) plus the official-API features from the merged-offline build and the Wave 1 diagnostics. The isolated official-API tree was a stripped CI tree with 465 files removed; none of those deletions were carried into this merge — the merge is additive only.
- Official-API tools (new "Official API Tools" page, 7 new catalog pages, 18 → 25 pages, 64 → 71 total items): screen-brightness write with read-back verification and automatic restore, an offline Apple Intelligence report reader, a resource monitor (own-process memory curve, pressure events, traffic totals), a network egress check via RIPEstat, a parallax wallpaper studio exporting static PNGs, a local plist workspace (edit in-app copies only, per-key diff, read-back verification, restore to original or last backup), a session operation log, and a three-mode app appearance switch (light / dark / follow system; default light, unchanged from 4.2.0).
- Wiring fix: the four Wave 1 cards (device diagnostics, structured log, IPA audit, network probe) are now also hosted on the Advanced & Diagnostics page, so the catalog pages that pointed there are no longer dead ends.
- Not merged: the parallel `LilaShift.xcodeproj` project, the standalone `LilaShiftApp.swift` entry point, the `UnavailableLegacyView` "unsupported" list (its claims are false in the full tree — every feature it lists works here), the incomplete `PrivacyInfo.xcprivacy`, the CI-only `check-merged-offline.yml` workflow, and the `Package.swift` second build system. None of these is a feature loss; the reasons are recorded in the merge record.


### Added — Wave 2 (21 features plus the Liquid Glass UI pass, build 50000003)

- AppleLens iOS subset (W7, AppleLens-inspired, MIT): transparent report/log decoder that decodes on-device and uploads nothing, a structured fault translator, and iOS egress / QUIC / TLS probes. Independent implementation; no upstream code copied.
- Live monitoring charts (W8): own-process memory curve, memory-pressure trend, cumulative traffic totals and uptime, each labelled with its measurement definition.
- Camlo creation subset (W9, Camlo 1.3.4, GPL-3.0): morph workshop, naked-eye 3D parallax, AI cutout break-frame, particle glow, video/Live dynamic lock screens, day/night pairs, 120 Hz try-on preview (preview only, no frame-rate claim), installed lock-screen management, and X-Ray view/export. Export-only: nothing writes PosterBoard or the Lock Screen.
- AirCard (W10, AirCard-iOS 1.3.2, MIT): wallet card-face personalization, lock-screen passcode keyboard themes, and pairing-file import/export with a device self-pairing guide. Preview and export only: no write path exists yet, so no button is a dead end.
- Liquid Glass UI (W11): dark / light / follow-system app appearance (default light, as in 4.2.0), unified buttons, alerts and settings pages, motion / haptics / transitions, new-feature icons, category search, and Simplified Chinese.
- Upstream pairing (W12, GestaltX v1.1.1, GPL-3.0): device-pairing and notification-sound capture guides mirroring the upstream flows. Guidance only: neither guide pairs a device or captures sounds in this app.
- Navigation wiring: 19 new pages join the feature catalog (25 → 44 page items, 71 → 90 total).
- Localization: 269 new Wave 2 strings across all 10 supported locales (1986 → 2255 keys).
- Licenses: Wave 2 third-party notices merged into `THIRD_PARTY_NOTICES.md` (Camlo GPL-3.0, AirCard MIT, AppleLens MIT); the in-app notices stay byte-identical. The AirCard notice is listed in the in-app About page, and the license check gates exactly 18 entries.

### Changed

- Version 4.2.1 → 5.0.0, build 42000002 → 50000002. The README now carries a version badge checked by the license CI.
- The 4.2.1 maintenance changes (ZIPFoundation 0.9.21, localization completion, governance/CI) remain part of the baseline.

### Verification and limits

- CI for this version must pass build, Swift tests, SwiftLint and license checks at the same source revision. Previous 4.2.1 passes are not a pass for 5.0.0.
- Real-device installation, eSIM, Apple Intelligence, restore behavior and performance have not been measured for this version. No risk-free upgrade or measured performance improvement is claimed.
- Wave 1 items still needing a real device: the `iPhone18,4` model mapping and Display Zoom verdict, biometrics states, unprivileged ICMP inside the iOS 27.x sandbox, the 14 splash-ad paths, and DER Slot 7 regression on a genuinely signed IPA. Wave 2 (AppleLens diagnostics subset, live monitoring charts, Camlo creation subset, AirCard wallet themes, Liquid Glass UI, upstream pairing/notification-sound capture) is in this version at build 50000003. The Wave 2 items still needing a real device are the same as their per-feature records: QUIC/TLS probe behaviour on a live network, Camlo export fidelity on a real Lock Screen, and the pairing guides against a real upstream app.

## [4.2.1] - Unreleased (prepared 2026-11-27)

Maintenance update from the 4.2.0 source lineage. In-app version `4.2.1`, build `42000002`; expected IPA file `LilaShift_4.2.1.ipa`. The exact source, CI and artifact evidence is tracked in [the 4.2.1 record](docs/RELEASE_4_2_1.md). This entry does not assert that a release has been published or a real device has been tested.

### Fixed

- Update ZIPFoundation 0.9.20 → [0.9.21](https://github.com/weichsel/ZIPFoundation/releases/tag/0.9.21), pinned to `e7048f0569f0ba37df26f8357f560b9d25e9a284`. Upstream fixes include malformed-archive failures and chained-symlink containment; application-level path, size, CRC and symlink checks remain in place.
- Complete missing localization entries for the 4.x wallpaper, restore, monitoring and archive interfaces across all supported languages; preserve warning meanings and format placeholders. Localization checks remain required before delivery.
- The About-page source link now validates an HTTPS URL and displays plain text if invalid, instead of force-unwrapping the URL. Remove an unused `GestaltManager` state subscription (PR #25).
- Correct the documented restore scope and controls: global restore from the Backups page does not cover lock screen text, notification text or ringtones. The current System Settings UI has no standalone Restore/Revert button; an underlying restore method does not imply a user-accessible control.
- Draft release creation explicitly targets the commit actually checked out for the build, preventing a tag from accidentally targeting the old default-branch source. Build provenance also records the checked-out SHA when manual inputs select a different ref.

### Changed

- Integrate the governance and 4.x documentation/CI changes from PRs #20–#24, retaining 4.x application code while bringing the old `main` history forward. Retire its 30 historical one-shot patch workflows; older shared maintenance workflows still require individual review.
- Ordinary build, test, lint and license checks use minimum read-only repository permissions. Automatic creation or replacement of release assets is removed; the manual release workflow creates a draft and rejects existing release/tag versions.
- Keep free standard `xcode-27` and `ubuntu-latest` runners. Move SwiftLint to `xcode-27` and pin its checksum-verified 0.65.1 executable without disabling lint rules.
- Package an IPA SHA-256 file and build manifest with source, version, toolchain and package pins. IPA artifacts are retained for 14 days; snapshot artifacts for seven days.
- Align current-source, download and build documentation across English, Simplified Chinese and Japanese. Preserve historical release evidence and record the latest upstream review separately from code actually imported.

### Verification and limits

- CI for this integrated version must pass build, Swift tests, SwiftLint and license checks at the same source revision. Previous 4.2.0 or PR-only passes are not a pass for 4.2.1.
- Real-device installation, eSIM, Apple Intelligence, restore behavior and performance have not been measured for this version. No risk-free upgrade or measured performance improvement is claimed.
- Erosion-CN v1.0.7 ad-blocking paths and pairing/audio-capture work are not added in this maintenance update. Existing write/restore guards and historical feature decisions remain in place.

## [4.2.0] - 2026-11-19

Navigation recategorization (Stage 14). Built from the 4.1.0 release (branch `feature/lilashift-4.0-quality-upgrade`, commit `4dbc674`) plus the Stage 14 recategorization batch. In-app version `4.2.0`, build `42000001`; IPA file `LilaShift_4.2.0.ipa` (bundle `com.huami.gestultx`, minimum iOS `26.0`).

### Changed (vs 4.1.0)
- The four home cards (One-Tap Unlock, AI Only, Siri AI Mode, eSIM & Region) now each open their own dedicated page instead of all opening the same long unlock page.
- The Tools tab no longer inlines the unlock-family cards; it keeps the category grid, the diagnostics summary and the actions.
- Classification is unified on the Tools page's seven groups; the FeatureCatalog destination mapping and the ToolGroup mapping now agree (one mapping table, covered by tests).
- The home title now reads the real bundle version instead of the hardcoded "LilaShift 3.0".

### Notes
- No preset or catalog items were added or removed (46 presets / 59 catalog items). The two new pages (Siri AI Mode, eSIM & Region) are reached from the home's common-features tiles and the catalog, not from a home section — the home keeps its eight sections.
- Snapshot baselines for the home, unlock and tools pages were deleted for re-recording on CI; three new destination snapshots are recorded on first run.

## [4.1.0] - 2026-11-18

Formal release. Built from branch `feature/lilashift-4.0-quality-upgrade` at the 4.0.0 baseline commit `6c8c4aba` plus the Stage 13 feature batch. In-app version `4.1.0`, build `41000001`; IPA file `LilaShift_4.1.0.ipa` (bundle `com.huami.gestultx`, minimum iOS `26.0`).

### Added (vs 4.0.0)
- App Audio Library: replace notification sounds with custom audio, ported 1:1 from upstream GestaltX v1.1.1 (GPL-3.0, with attribution). Covers apps that already expose notification sounds in their containers. The capture guide (for apps whose sounds live in the bundle) needs Pairing & Device Connection, which is deferred to a later stage — see the Stage 13 implementation record.
- Lock screen text (catalog integration): the System Settings page itself was already in 4.0.0 (ported 1:1 from upstream GestaltX v1.0.6); Stage 13 adds the catalog pointer entry (discoverable from search and the catalog browser) and the version-sentinel gate (blocked builds show stay/downgrade guidance instead of a misleading error). Global restore from the Backups page does not cover lock screen text, notification text or ringtones. The current System Settings UI has no standalone Restore/Revert button; the store and model have restore methods, but these are not connected to a user-accessible restore control.
- Further upstream v1.1.1 ports from the full comparison (see the Stage 13 implementation record for the covered / ported / skipped table).
- Japanese README (README_JA.md), translated from the English README and adapted to 4.1.0 — including the App Audio Library, the lock screen text entry, and the iOS 27.3 beta 2 notice. First-pass translation; native-speaker review pending.

### Notes
- New features work on iOS 27.0–27.3 beta 1. Apple blocked the underlying mechanism in iOS 27.3 beta 2, so do not upgrade past 27.3 beta 1 if you use these features.

## [4.0.0] - 2026-11-18

Formal release. Built from branch `feature/lilashift-4.0-quality-upgrade` at commit `7c6df01` (code baseline; a docs-only version-consistency fix follows on the same branch). In-app version `4.0.0`, build `40000001`; IPA file `LilaShift_4.0.0.ipa` (bundle `com.huami.gestultx`, minimum iOS `26.0`).

### Added (vs 3.0.0)
- MG real-time monitoring and key database (77 seeded keys, version sentinel, compatibility model).
- Advanced backup and differential restore (BackupEngine/RestoreEngine).
- Intelligent diagnostics centre (DiagnosticsEngine with fix suggestions, plus a performance section).
- App archive and cache analysis (sandbox-compliant ZIP archive; no third-party app backup).
- Wallpaper and personalisation centre (WallpaperLibrary; no public API can set the system wallpaper or another app's launch image — applying means exporting to Photos plus guidance).
- Performance optimisation (dialer import/scaling, MG key search debounce, diagnostics caching, PreviewImageCache, PerformanceMonitor; no fabricated metrics — the baseline lists measurement methods only).

### Verified
- Run Swift Tests #429: 744 executed, 3 skipped, 0 failed. Build IPA #431 green. SwiftLint #178 green. All on commit `7c6df01`.

## [3.0.0-rc.1] - Pre-release (not stable)

Built from branch `feature/lilashift-3.0-dashboard` at commit `37c4a36`
(`37c4a368c73ec80654c8b395387abea9a24915f6`; includes the fix4 commit
`7020964`). In-app version `3.0.0`, build
`30000002`; IPA file `LilaShift_3.0.0.ipa` (bundle `com.huami.gestultx`,
minimum iOS `26.0`). The `rc.1` name lives at the release/tag level; the
Xcode project still reports marketing version `3.0.0`.

### Added (vs 2.0 / 1.0.7)
- LilaShift 3.0 dashboard: lightweight home with real device-read and
  staged-change status; 53-item feature catalog in 11 categories (40 preset
  items + 13 page items, versioned JSON + SHA-256 sidecar ordering); unified
  8-state compatibility model (`nativeSupported`, `modifiable`, `enabled`,
  `staged`, `needsRestart`, `unverified`, `unsupported`, `readFailed`); a
  history/restore view with second confirmations; diagnostic caching
  (`HomeDiagnosticsCache`, 11 diagnostic cards moved to secondary pages,
  `LazyVStack`, iOS 26+ shadow removal).
- Documentation set for this pre-release: rewritten `README.md` /
  `README_ZH-CN.md` as 3.0.0-rc.1 product homepages, step-by-step Chinese
  install / user / compatibility / backup-restore / troubleshooting /
  feature / FAQ guides under `docs/`, plus `COMMUNITY.md`, `SECURITY.md`
  and `CONTRIBUTING.md`. See `docs/INSTALL_ZH-CN.md` for install methods
  and their verification status.
- Open-source audit (2026-11-14): per-project record in
  `docs/OPEN_SOURCE_REFERENCES.md` (16 projects) and per-feature origin map
  in `docs/FEATURE_ORIGIN_MATRIX.md`; About page rebuilt as an open-source
  contributor center; copyright headers normalized in 20 files;
  `scripts/check-licenses.py` plus the Check Licenses workflow.

### Fixed
- AboutView section headers: the three `Section(L(...))` + `footer:` forms
  that had no matching SwiftUI overload now use explicit `header:` /
  `footer:` views (commit `7020964`).
- HomeDiagnosticsCache / concurrency test fixes (commit `7020964`): test
  fixtures now use the real `GestaltKeys.*` keys instead of the literal
  `"regionCode"` / `"productType"` strings; `LilaRecommendation` equality
  ignores `id` / `createdAt` and `DeviceFingerprint` equality ignores
  `recordedAt`, matching the digest rules; new regression tests in
  `tests/DiagnosticsEquatableTests.swift`.
- `HomeDiagnosticsCache.swift` now imports Combine, so
  `ObservableObject` / `@Published` resolve in CI (earlier fix on `0a429e9`).

### Removed
- NeoSpring/Ketamine WebKit respring implementation removed
  (`GestaltX/NeoSpringView.swift` deleted, 2026-11-14): NeoSpring states no
  license anywhere, so the technique ships no more. Replaced by a manual
  device-restart prompt that never claims to restart SpringBoard itself.

### Known gaps at this HEAD (2026-11-15, commit `37c4a36`)
- **No real-device verification for this build.** Install, eSIM activation,
  Apple Intelligence activation and restore have not been tested on a real
  iPhone for 3.0.0-rc.1. Install-method steps in `docs/INSTALL_ZH-CN.md`
  are marked 待验证 where they could not be verified from the repo.
- **CI status at this exact HEAD is not yet confirmed in this changelog.**
  The fix4 commit (`7020964`) landed after the last recorded test runs;
  check the workflow badges in `README.md` for the latest runs before
  publishing. Earlier recorded runs: Tests #129 passed on pre-integration
  HEAD `096330e`; Tests #137 / IPA #138 failed on integrated HEAD `86e32b4`
  (missing `import Combine`, since fixed).
- 8 snapshot baselines await re-recording after CI renders the new images
  (shadow removal and new sort/hide UI); the 10 new Phase H snapshot
  references are recorded on the first CI run and must be committed in a
  follow-up.
- `Package.resolved` pins only ZIPFoundation while the project also requires
  SnapshotTesting 1.19.7 — resolve with
  `xcodebuild -resolvePackageDependencies` in an Xcode environment.
- No screenshots from the real 3.0.0-rc.1 build exist yet; none are claimed.
- The `v3.0.0-rc.1` tag and GitHub Release do not exist yet at the time of
  writing; they are created when this pre-release is published.

## [Unreleased]

## [3.0.0] - Development preview (not released)

> Superseded by [3.0.0-rc.1] above for the current HEAD. The entries below
> are kept as the history of the 3.0 development preview.

### Added
- Lightweight 3.0 home showing real device read and staged-change status.
- Task-specific navigation for unlock, diagnostics, restore and presets; legacy tools remain accessible.
- Native reorderable dashboard shortcuts with persisted and sanitized order.
- XCTest coverage for dashboard ordering and automatic preview branch CI.
- 3.0 integration (phases C–I): an 8-section home, a 53-item feature catalog in 11 categories with one ordering rule (versioned JSON + SHA-256 sidecar), a unified 8-state compatibility model, a history/restore view with second confirmations, diagnostic caching (`HomeDiagnosticsCache`, 11 diagnostic cards moved to secondary pages, `LazyVStack`, iOS 26+ shadow removal), and 356 Swift test functions in total.
- Build number 30000001 → 30000002; version stays 3.0.0.

### Added (audit, 2026-11-14)
- Open-source audit: per-project record in `docs/OPEN_SOURCE_REFERENCES.md` (16 projects) and per-feature origin map in `docs/FEATURE_ORIGIN_MATRIX.md`.
- About page rebuilt as an open-source contributor center: every used or referenced project as its own entry with author, relationship, key technology, license and source link; third-party licenses from the real bundled texts; full source links; disclaimer.
- Copyright headers normalized in 20 files that use or adapt third-party code (SPDX + original source + modification notes); GestaltEdit license corrected from PolyForm Noncommercial 1.0.0 to GPL-3.0-or-later; ZIPFoundation MIT text updated to 2017-2026 (byte-identical to upstream).
- License compliance script `scripts/check-licenses.py` (runs on every IPA build via the check-licenses workflow) and license-consistency tests in `tests/ThirdPartyNoticesTests.py`.

### Removed (respring license, 2026-11-14)
- Removed the NeoSpring/Ketamine WebKit respring implementation (`GestaltX/NeoSpringView.swift` deleted; user decision option c). The technique had no verifiable authorization: NeoSpring (rooootdev/neospring) states no license anywhere. No respring code ships in this build. The Respring action is replaced by a manual device-restart prompt that never claims to restart SpringBoard itself. See `docs/OPEN_SOURCE_REFERENCES.md` §3–§4.

### To verify
- GitHub Actions compilation on the integrated 3.0 branch: Tests #129 passed on the pre-integration HEAD (096330e); the integrated HEAD (86e32b4) failed Tests #137 and IPA #138 on a missing `import Combine` in `HomeDiagnosticsCache.swift` (fix in flight). On-device performance is not yet verified.
- 8 snapshot baselines await re-recording after CI renders the new images (shadow removal and new sort/hide UI); the 10 new Phase H snapshot references are recorded on the first CI run and must be committed in a follow-up.
- NeoSpring respring: decided and handled 2026-11-14 (user chose option c, remove/replace); the implementation is deleted and the About page marks Ketamine and NeoSpring as suspended. Re-integration requires a clearly sourced, license-compatible implementation plus independent audit and testing; see `docs/OPEN_SOURCE_REFERENCES.md` §4.
- `Package.resolved` pins only ZIPFoundation while the project also requires SnapshotTesting 1.19.7 — resolve with `xcodebuild -resolvePackageDependencies` in an Xcode environment.



### Added

- Add SnapshotTesting UI regression tests for the key SwiftUI cards (preset catalog, smart fault diagnosis, personalization center, system health score — unread and populated states, fixed 390×844 layout, light traits) plus text snapshots of the deterministic data feeding the diagnostics card (battery unknown/known, connection not-read/read, cache entries from a fixed directory). The DiagnosticsExpansionCard itself has no image snapshot on purpose: its cache section renders live container sizes that vary with test execution order. Snapshot references are recorded on the first CI run (`record: .missing`) into `tests/__Snapshots__/ViewSnapshotTests/` and must be committed in a follow-up; see `docs/SNAPSHOT_TESTING.md`.
- Add SwiftLint with a minimal rule set (`.swiftlint.yml`, only rules the current codebase already passes) and a SwiftLint CI workflow that runs on every PR to `main`.
- Add the release system: `GestaltX/ReleaseNotes.swift` (version parsing/validation and Markdown rendering), `scripts/prepare-release.py` (validates and optionally bumps the version in the Xcode project, renders release notes from a PR list, verifies the IPA and records its SHA-256), and a `workflow_dispatch`-only Prepare Draft Release workflow that builds the IPA and creates a DRAFT GitHub Release (never published automatically, fails loudly if the tag already exists).

## [1.0.7] - 2026-11-13 - LilaShift 2.0

Build `11130112`. Full-source LilaShift 2.0 project (this repository), based on upstream GestaltX v1.0.7 plus PR #126.

### Added

- Add China Unlock, a one-tap setup for compatible China-mainland iPhones with eSIM hardware: it stages the eSIM cache flags, the U.S. region code (`LL`, sales region untouched) and six Apple Intelligence presets (Apple Intelligence, Audio Intelligence, Personal Translator, Photos Clean Up, Handwriting Synthesis, always-listening Hey Siri) as nine staged changes for review before applying. If the eSIM cache layout cannot be verified, staging stops for the whole group and shows the reason; region code and AI remain settable through their individual presets. One-tap restore reverts all nine items to their recorded originals.
- Redesign the Tools home, preset group pages and change review in Liquid Glass: a shared glass component system (`GlassBackground`, `GlassCard`, `GlassButton` styles, `GlassFeatureRow`, `GlassCategoryTile`, `GlassStatusBadge`, `GlassBottomBar`) built on the native iOS 26 `glassEffect` / `GlassEffectContainer` APIs with a Material fallback, Reduce Transparency / Reduce Motion / Dynamic Type support, and light/dark mode; a China Unlock status card with live eSIM, region-code and Apple Intelligence status, grouped preset categories, per-preset status with a pending-changes count, and a change-confirmation page that summarizes the China Unlock items with before/after values and technical details. The bottom tab bar stays the native iOS 26 glass tab bar.
- Restyle the Liquid Glass theme in light lavender (#F6F3FF page background, #EAE1FF glass, #8652DC primary purple): a light-purple glass unlock card and category tiles, purple-gradient primary buttons and a light-purple glass tab bar; dark mode keeps a readable deep-plum glass theme. Add a live author badge, read-progress cards driven by the real read state (indeterminate — the upstream read path reports no numeric progress, so no percentage is invented) and an apply-progress card (backup → write → verify → done) driven by the real write flow observed through the session log.
- Add an Open Source & Acknowledgements section to About: the original project GestaltX by huamidev, the enhanced version maintained by @steam8871, the GNU GPL v3.0 license and the original project URL, with in-app license text and source links; original contributor acknowledgements are unchanged.
- Harden the write path, learned from Erosion-CN (no code copied): in-place writes with `F_FULLFSYNC` and full read-back verification plus in-place rollback, runtime dynamic resolution of the eSIM cache layout, a diff preview before applying, a dual-vault backup with a factory vault that survives uninstall/reinstall, a region-mode choice (region code only, or full US `LL` + `LL/A`), and a 4-factor Apple Intelligence checkup with slot-level conflict guards.
- Rebrand the app as LilaShift (Chinese name 紫序) and use a cat photo as the app icon.

### Changed

- Keep the iOS 27.3 container-discovery fix and diagnostic logging from 1.0.7, including the Share Log entry.

### Fixed

- Fix container discovery on iOS 27.3 so wallpaper and App Launch Images can locate their containers again.

## [1.0.6] - 2026-11-12

Build `11122300`.

### Added

- Add custom lock screen text in System Settings, applied without restarting the device.
- Add Wallpaper Settings for importing, applying and removing wallpaper packs, including `.tendies` and `.zip` import through the share extension.
- Add App Launch Images with custom photos, full-resolution saving to Photos, automatic backups and restore.
- Add Japanese localization based on [@kagithu](https://github.com/kagithu)'s contribution, with missing strings completed ([#124](https://github.com/huamidev/GestaltX/issues/124)).
- Add the iPhone Air Dynamic Island layout ([#105](https://github.com/huamidev/GestaltX/pull/105)).

### Changed

- Add a symbol to Discard Changes. Apply Changes and Discard Changes now turn gray when there are no pending changes.

### Fixed

- Preserve device-specific On-Device Siri capability values instead of overwriting them with a generic value, which could revert the Apple Intelligence Siri interface ([#102](https://github.com/huamidev/GestaltX/pull/102), [#98](https://github.com/huamidev/GestaltX/issues/98)).
- Improve shared-import cancellation and temporary-file cleanup.

**Full Changelog**: https://github.com/huamidev/GestaltX/compare/v1.0.5...v1.0.6

## [1.0.5] - 2026-11-11

Build `11111140`.

### Added

- Spanish localization, bringing the app to nine supported locales ([#97](https://github.com/huamidev/GestaltX/pull/97)).
- iPhone Air model presets ([#92](https://github.com/huamidev/GestaltX/pull/92)) and a Japanese README ([#83](https://github.com/huamidev/GestaltX/pull/83)).

### Changed

- About now lists the supported OS as iOS / iPadOS 27.x. Installation remains
  available on 26.x, where on-device MobileGestalt access is marked unsupported.
- Updated Korean translations ([#84](https://github.com/huamidev/GestaltX/pull/84)) and corrected mixed-language text in
  Traditional Chinese and other locales ([#61](https://github.com/huamidev/GestaltX/pull/61)).
- Renamed the Chinese Photos Clean Up preset to “照片消除”.
- Corrected the Internal Build label and added confirmation before enabling
  this system-wide flag ([#60](https://github.com/huamidev/GestaltX/pull/60)).

### Fixed

- Device access preserves existing App Group cache contents ([#55](https://github.com/huamidev/GestaltX/pull/55)).
- Reverting Dynamic Island restores its layout together with its capability
  flag, without discarding unrelated staged artwork changes ([#58](https://github.com/huamidev/GestaltX/pull/58)).
- Original-value recovery now checks the cache generation and layout, keeps
  unavailable originals distinct from missing fields, and avoids repeatedly
  reading old backup history ([#65](https://github.com/huamidev/GestaltX/pull/65), [#66](https://github.com/huamidev/GestaltX/pull/66)).
- Restoring an unchanged backup skips unnecessary device writes ([#69](https://github.com/huamidev/GestaltX/pull/69)).
  Failed backup deletions remain retryable ([#70](https://github.com/huamidev/GestaltX/pull/70)), and local backup
  replacement clears inherited device-ownership status ([#64](https://github.com/huamidev/GestaltX/pull/64)).
- Exports of verified device backups carry device-bound proof ([#59](https://github.com/huamidev/GestaltX/pull/59)).
  Temporary export files are removed after sharing or cancellation ([#62](https://github.com/huamidev/GestaltX/pull/62)).
- Direct file imports are captured before confirmation is deferred ([#63](https://github.com/huamidev/GestaltX/pull/63)),
  and coordinated reads run off the main thread ([#75](https://github.com/huamidev/GestaltX/pull/75)). Temporary provider
  failures ([#74](https://github.com/huamidev/GestaltX/pull/74)) or one inaccessible App Group ([#71](https://github.com/huamidev/GestaltX/pull/71)) no longer block
  other queued imports.
- Shared import handling checks container boundaries, rejects symlink paths,
  bounds filename metadata, and cleans abandoned files without interrupting
  active writers ([#72](https://github.com/huamidev/GestaltX/pull/72), [#73](https://github.com/huamidev/GestaltX/pull/73), [#76](https://github.com/huamidev/GestaltX/pull/76)).
- Device identity changes are rejected before system writes ([#67](https://github.com/huamidev/GestaltX/pull/67)).
  Duplicate cache descriptors are validated ([#56](https://github.com/huamidev/GestaltX/pull/56)), and unchanged NaN
  values compare consistently ([#68](https://github.com/huamidev/GestaltX/pull/68)).

### Download and signing

- Some users report incomplete downloads with Safari on iOS 27. If an IPA is
  reported as damaged or cannot be extracted, download it again; it may take
  several attempts. Try another browser if the issue persists. This has not
  been confirmed as a Safari or iOS defect.
- Re-sign with a certificate and profile containing at least one usable App
  Group. Keep the share extension and configure a common App Group for both
  the app and extension.

**Full Changelog**: https://github.com/huamidev/GestaltX/compare/v1.0.4...v1.0.5

## [1.0.4] - 2026-11-10

Build `11101436`.

### Added

- WAPI preset under **Device → Presets**: disable the WAPI regulatory flag or
  restore the recorded original value. The cached Boolean is resolved from the
  device's own MobileGestalt image instead of a hard-coded slot (#30).
- Per-device originals for the WAPI flag. The value survives edits, app
  restarts, journal migration, and is restored together with the other cached
  options (#30).
- New display presets: high-luminance Always-On Display, AOD flipbook and its
  entry count, HDR photo display, wallpaper parallax control, and experimental
  PWM and DisplayPort capability flags.
- New device presets: Collision SOS, Audio Mix, and Spatial FaceTime audio.
- New intelligence presets: on-device Siri, Audio Intelligence, Personal
  Translator, Photos Clean Up, Handwriting Synthesis, and always-listening Hey
  Siri. These remain capability flags; hardware and region still decide what
  actually runs.
- Korean localization, bringing the app to eight supported languages (#24).
- CI now builds an ad-hoc signed IPA automatically and uploads it as an
  artifact; tag and release runs also attach it to the matching release.

### Changed

- Additional Options and the WAPI row are shown directly in
  **Device → Presets**. The hidden ten-tap unlock on the About version string
  was removed.
- Restore and open actions are disabled while the current document has staged
  edits. Save or discard them first instead of silently losing the changes
  (#37).
- Version bumped to 1.0.4 (`CURRENT_PROJECT_VERSION` 11101436). README version
  badges and the build date were updated.
- All new user-facing strings are localized in the eight supported languages
  (English, Simplified Chinese, Traditional Chinese for Taiwan and Hong Kong,
  Vietnamese, Russian, Persian, and Korean) (#30, #38).

### Fixed

- Device access now falls back across every signed App Group instead of
  trusting the first one. This fixes the `MobileGestalt access was denied`
  error on builds signed with a certificate that carries multiple App Groups
  (#47).
- Field editing preserves exact 64-bit integers, including unsigned values
  above `Int64.max`. Read-back comparison no longer aliases `UInt64.max` with
  `-1` (#31).
- Opening a field and applying it unchanged no longer re-parses its display
  text, preserving sub-millisecond `Date` precision and nested values in
  arrays and dictionaries (#34).
- Malformed `ArtworkTraits` values are no longer replaced or lost when a model
  name or Dynamic Island layout preset is applied. The UI explains that the
  field must be fixed in MG Control first (#38).
- Device backup restores reject a different `CacheUUID`, `CacheVersion`, or
  `CacheData` length before any write, instead of restoring an incompatible
  cache layout (#32).
- Saved backups are verified against their recorded size and SHA-256 digest
  before reuse. Legacy backups without a digest remain readable (#33).
- Shared plist imports reject FIFOs, sockets, directories, and symlinks instead
  of blocking on them, while still accepting regular files (#35).
- File Provider imports coordinate their reads, so placeholders are
  materialized and concurrent changes cannot corrupt the read (#39).
- Cancelling the share extension now resumes a stalled provider continuation
  and cancels the underlying `Progress`, instead of hanging the extension
  (#36).
- Rejecting or confirming one shared plist no longer leaves later queued
  imports waiting for another foreground event. Invalid entries are skipped
  and the queue continues in order (#40).
- Backup restore now validates the saved layout before creating a recovery
  backup or journal entry, so a rejected restore has no side effects (#32).

### Security

- Backup integrity uses a persisted SHA-256 digest. A same-size replacement
  with another valid plist is detected (#33).
- Inbox scans and imports open files with `O_NOFOLLOW` and require a regular
  file descriptor, preventing named-pipe and symlink tricks (#35).

**Full Changelog**: https://github.com/huamidev/GestaltX/compare/v1.0.3...v1.0.4

[1.0.6]: https://github.com/huamidev/GestaltX/releases/tag/v1.0.6
[1.0.5]: https://github.com/huamidev/GestaltX/releases/tag/v1.0.5
[1.0.4]: https://github.com/huamidev/GestaltX/releases/tag/v1.0.4
