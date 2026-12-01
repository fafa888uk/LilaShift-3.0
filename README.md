<p align="center"><img src="GestaltX/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="LilaShift" width="96"></p>

# LilaShift · 紫序

[English](README.md) · [简体中文](README_ZH-CN.md) · [日本語](README_JA.md)

**An open-source iPhone and iPad toolkit for device exploration, customization, diagnostics, IPA review and configuration backups.**

| Channel | Version | Download |
| --- | --- | --- |
| Latest preview | **5.1.2** · `51000003` | [Download IPA](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.1.2/LilaShift_5.1.2.ipa) · [Release notes](https://github.com/fafa888uk/LilaShift-3.0/releases/tag/v5.1.2) |
| Latest non-prerelease on GitHub | **5.1.0** | [Release notes](https://github.com/fafa888uk/LilaShift-3.0/releases/tag/v5.1.0) · not fully device-validated |

**7 groups · 45 pages · 91 catalog entries.** All four release CI workflows passed; 1,183 tests passed, zero failures or skips. On 2026-12-01, the user confirmed real-device installation, eSIM activation, Apple Intelligence availability, restoration of tested configuration and DVT pairing. Scrolling stutter was previously reported; broader device compatibility, actual map movement and reconnection remain unverified.

[Full feature and usage guide (Chinese)](docs/GUIDE_5_1_2_ZH-CN.md) · [Telegram updates](https://t.me/LilaShiftUpdates)

[Compatibility](docs/COMPATIBILITY_ZH-CN.md) · [User guide](docs/USER_GUIDE_ZH-CN.md) · [Backup and restore](docs/BACKUP_RESTORE_ZH-CN.md) · [Report an issue](https://github.com/fafa888uk/LilaShift-3.0/issues/new/choose) · [GPLv3](LICENSE)

Based on GestaltX. The repository name `LilaShift-3.0` is retained and is not the app version.

[![Version](https://img.shields.io/badge/version-5.1.2-purple)](https://github.com/fafa888uk/LilaShift-3.0/releases) [![Build](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/build.yml) [![Swift Tests](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/run-swift-tests.yml/badge.svg?branch=main)](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/run-swift-tests.yml) [![Licenses](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/check-licenses.yml/badge.svg?branch=main)](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/check-licenses.yml) [![SwiftLint](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/swiftlint.yml/badge.svg?branch=main)](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/swiftlint.yml)

---

## Table of contents

- [What is verified, and what is not](#what-is-verified-and-what-is-not)
- [What this repository is](#what-this-repository-is)
- [What's new in 5.1.2](#whats-new-in-512)
- [What's new in 5.1.1](#whats-new-in-511)
- [What's new in 5.1.0](#whats-new-in-510)
- [What's new in 5.0.0](#whats-new-in-500)
- [Historical 3.0.0-rc.1 changes](#whats-new-in-300-rc1)
- [Features](#features)
- [Compatibility](#compatibility)
- [Download](#download)
- [Install](#install)
- [Requirements and caveats](#requirements-and-caveats)
- [Screenshots](#screenshots)
- [FAQ](#frequently-asked-questions)
- [Import a plist](#import-a-plist)
- [Build it yourself](#build-it-yourself)
- [Language support](#language-support)
- [Open source and license](#open-source-and-license)
- [Credits](#credits)
- [Disclaimer](#disclaimer)

---

## What is verified, and what is not

| Area | Verification status |
|---|---|
| Source builds in CI (`Build LilaShift IPA`) | ✅ **Passed** — [Build #600](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/46650165658) |
| Swift unit tests (`Run Swift Tests`) | ✅ **Passed** — [Tests #616](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/46650165683) · 1,183 / 0 / 0 |
| License / attribution check (`Check Licenses`) | ✅ **Passed** — [Licenses #397](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/46650165654) |
| Code style (`SwiftLint`) | ✅ **Passed** — [SwiftLint #335](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/46650165408) · 4 non-blocking warnings |
| Real-device app use | ✅ **Passed (user-reported)** — tested device/configuration only. |
| DVT pairing | User-reported success; actual map movement and reconnection pending. |
| Scrolling | User-reported stutter; performance optimization pending. |
| eSIM activation after unlocking | ✅ **Passed (user-reported)** — tested device/configuration only. |
| Apple Intelligence actually appearing / working | ✅ **Passed (user-reported)** — tested device/configuration only. |
| Restore returning a device to its exact prior state | ✅ **Passed (user-reported)** — tested device/configuration only. |

Changing a MobileGestalt flag is **not** the same as the feature working: a flag can read as "on" while the hardware, OS version, or Apple services still say no. Nothing in this README claims every device can unlock everything.

## What this repository is

This is the **full-source project** for LilaShift 5.x (紫序), the China Unlock enhanced version of GestaltX. The complete modified source lives in this repository — there is no separate patch step; CI builds the IPA straight from this source.

- Based on upstream [huamidev/GestaltX](https://github.com/huami1314/GestaltX) `v1.0.7` (commit `dfd4a7e`, build `11130112`), plus the upstream wallpaper-delete fix in PR #126 (commit `c60519c`).
- The previous patch-based build repository ([fafa888uk/LilaShift](https://github.com/fafa888uk/LilaShift)) is kept as-is and not actively developed.
- LilaShift enhancements maintained by **`@steam8871`**. Upstream GestaltX work remains the work of huamidev.

## What's new in 5.1.2

- Seven groups, unified cards and adaptive Liquid Glass layouts.
- DVT developer location testing; Reloc/MFi route retired. Pairing success is user-reported, not proof of location changes.
- IPA static inspection, network and QUIC/TLS probes, local diagnostics, backups and creative wallpaper utilities.
- Wallet card artwork and passcode themes are preview/export only. Wallpaper workshops export static images. Resource monitoring is app-process scoped where indicated.
- Known issue: scrolling stutter on hardware; preview status retained.

## What's new in 5.1.1

- **DVT pairing fix** — fixes the real-device pairing handshake failure: leaving for Settings suspended the app and froze the handshake. A background keep-alive now holds the pairing listener, the accept is split so the port and connection are observable, and the 6-digit code is generated, shown and copied to the clipboard before you leave the app. Pairing states are shown distinctly: waiting / connected-handshaking / handshake-unresponsive / timeout naming the stage.
- **Compile and CI fixes** — stored-closure `@escaping`, Advertiser `return nil`, stale xcframework cache (key v3 → v4), BG task title/subtitle, `close` ambiguity, test function `throws`.
- **Snapshot re-record** — 4 home snapshots re-recorded; the only pixel change is the dashboard version digit, 5.1.0 → 5.1.1.
- **Localization** — 2 new `dvt.*` keys (2766 → 2768 keys).

DVT on iOS 27.0.1 is **unverified**: there is no real-device evidence yet that the simulated location takes effect, and the acceptance test is the map's blue dot actually moving. Full details are in [CHANGELOG.md](CHANGELOG.md).

## What's new in 5.1.0

- **DVT virtual location** — the virtual-location route (idevice FFI v0.1.68, MIT). It needs on-device pairing and the external LocalDevVPN app, and needs **no MFi credential**. The former Reloc MFi route was retired in 5.1.2 stage 2; DVT is now the only virtual-location route.
- **VPN jump + launch prompt** — an explicit button opens LocalDevVPN; returning to LilaShift re-probes the tunnel before the location button is enabled. No silent background auto-connect.
- **Dark-mode fixes** — the accent, deep-purple and periwinkle tokens are now trait-adaptive (light values frozen); status colours are brightened in dark mode; body-text tokens meet WCAG AA 4.5:1 in both variants, covered by a new contrast test suite.
- **New logo** — AppIcon and AppMark both switch to the compact dual-L mark; the old purple-flower logo is retired.
- **Localization** — 124 new `dvt.*` keys across all 10 supported locales (2626 → 2750 keys).
- **Navigation** — catalog 45 → 46 page items, 91 → 92 total; destinations 10 → 11; home sections 10 → 11.

DVT on iOS 27.0.1 is **unverified**: there is no real-device evidence yet that the simulated location takes effect, and the acceptance test is the map's blue dot actually moving. Full details are in [CHANGELOG.md](CHANGELOG.md).

## What's new in 5.0.0

- **Device diagnostics** — live screen metrics, biometrics state, Low Power Mode, brightness and free disk space, plus an iPhone model table (iPhone 6 through iPhone 18 Pro Max, including iPhone Air). Readings use public iOS APIs; the model data is transcribed from DeviceKit 5.10.0 (MIT) with no added dependency.
- **Structured log** — a levelled operation log with search, filtering and JSON/text export. It records only this app's own operation events; it contains no network request records.
- **IPA security audit** — Mach-O parsing, code-signature SuperBlob / Slot 5 XML / Slot 7 DER analysis, IPA package scanning, a threat catalog with a four-level verdict, a CVE radar (all 13 scores re-verified against NVD), and JSON/Markdown/text report export. Design inspired by WQGuard v1.3.6 (MIT).
- **MobileGestalt key table** — 943 Apple Wiki keys with readable names and descriptions, verified key-by-key against worstgestalt (GPL-3.0), plus 122 reviewed Simplified Chinese names. The table is regenerated by LilaShift's own generator.
- **Network probe** — ping and traceroute over an unprivileged ICMP socket with loss/jitter statistics, plus egress ASN/BGP lookup via RIPEstat. Private addresses are refused before any request. Design inspired by ip-tools (MIT).
- **File browser** — multi-select with batch share and pack-as-ZIP, recursive folder import, read-only cross-app browsing with per-app cache statistics, and a splash-ad path table (all paths marked pending verification). Mechanisms inspired by Erosion-CN v1.0.8 and WQFiles (GPL-3.0). No batch delete, no ad-cache locking, no cross-app cleanup.
- **Navigation** — the five new pages join the feature catalog (13 → 18 page items, 59 → 64 total) and the home diagnostics sections (11 → 15).
- **Localization** — 281 missing Wave 1 strings added across all 10 supported locales; the localization suite is green again.
- **Licenses** — Wave 1 third-party notices merged with three new bundled MIT texts (DeviceKit, WQGuard, ip-tools). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

The 4.2.1 maintenance changes (ZIPFoundation 0.9.21, localization completion, governance/CI) and the 4.2.0 navigation changes remain part of the baseline. Full details are in [CHANGELOG.md](CHANGELOG.md).

## What's new in 3.0.0-rc.1

- **LilaShift 3.0 dashboard** — a lightweight home screen with real device read and staged-change status, a 58-item feature catalog across 11 categories (45 preset items + 13 page items), a unified 8-state compatibility model, a history/restore view with confirmation steps, and diagnostic caching that moves file reads and SHA-256 hashing off the render path. See [CHANGELOG.md](CHANGELOG.md).
- **One-tap China Unlock (10 items; 3 on native Apple Intelligence models)** — eSIM switches (`green-tea` off, `not-green-tea` on), region code set to US (`LL`, sales region untouched), and seven Apple Intelligence capabilities, all staged in one tap and reviewed before applying.
  - The eSIM cache layout is verified before staging; if it cannot be verified, the whole eSIM group stops and shows the reason. Region and AI flags can still be set individually.
  - On models with native Apple Intelligence (e.g. iPhone Air), the seven AI items are skipped — the device already has them — so one-tap stages only the 2 eSIM switches + region code.
  - Every apply is automatically backed up and read-back verified. One-tap restore reverts all staged items from the recorded originals.
- **Standalone Siri AI Mode preset** — a single-item toggle that stages only SiriMode = 2, with its own card next to the China AI and eSIM + region presets. Unlike the China AI preset, it is available on native Apple Intelligence models too (an explicit opt-in); it is experimental and usually unnecessary there, since Siri AI already works natively. Unknown models are refused (fail-closed).
- **Light-lavender Liquid Glass redesign** — page background `#F6F3FF`, primary purple `#8652DC`; no large dark backgrounds.
- **Purpose description under every feature** — all presets show a one-line Simplified Chinese purpose description; device requirements and effect details live in the detail view.
- **Author badge and live progress cards** — maintainer `@steam8871` credited in the header and About page; reading/applying show real progress (backup / write / verify / done) driven by the actual operation, never simulated.
- **Open-source compliance** — the About page is a contributor center listing every used or referenced project with author, relationship, technology, license, and source link. Full GPL v3.0 text is bundled in the app. See [docs/OPEN_SOURCE_REFERENCES.md](docs/OPEN_SOURCE_REFERENCES.md) and [docs/FEATURE_ORIGIN_MATRIX.md](docs/FEATURE_ORIGIN_MATRIX.md).
- **Hardened MobileGestalt writes** (design informed by Erosion-CN, no code copied) — in-place writes (never pre-truncate, `F_FULLFSYNC`, full read-back, in-place rollback on failure), runtime dynamic resolution of the eSIM cache layout, a diff preview before applying, a dual-vault backup (including a factory vault that survives uninstall/reinstall), a region-mode choice (region code only, or full US `LL` + `LL/A`), and a 4-factor Apple Intelligence checkup with conflict guards.
- **Respring removed for licensing reasons** — the NeoSpring/Ketamine respring implementation was removed on 2026-11-14 (NeoSpring states no license anywhere). This build has no respring code; the app shows a manual device-restart prompt instead. See `docs/OPEN_SOURCE_REFERENCES.md` §3–§4.
- **LilaShift identity** — the app is named **LilaShift** (中文：紫序), with a cat photo as the app icon.

## Features

| Category | Presets and tools |
|---|---|
| China Unlock | One-tap staging of 10 items (3 on native Apple Intelligence models, where the 7 AI items are skipped): eSIM switches, region code US (`LL`), and seven Apple Intelligence capabilities — reviewed before applying, with eSIM cache-layout verification, automatic backup, read-back verification, and one-tap restore |
| Display | Dynamic Island capability and layout, Always-On Display, AOD Vibrancy, high-luminance AOD, AOD flipbook, HDR photo display, wallpaper parallax, Liquid Glass low-power rendering, experimental PWM and DisplayPort flags |
| Device | Model name, boot/shutdown chime, charge limit, tap to wake, Camera Control settings, Action Button settings, Collision SOS, Audio Mix, Spatial FaceTime audio |
| iPad | Apple Pencil settings, Stage Manager capability, iPad app compatibility |
| Intelligence | Independent region-code options, Apple Intelligence capability flag, on-device Siri, Audio Intelligence, Personal Translator, Photos Clean Up, Handwriting Synthesis, always-listening Hey Siri, Siri AI Mode (standalone single-item toggle, also on native Apple Intelligence models), sales-region options for activation attempts on China-mainland devices |
| Advanced | Apple internal feature flags, system-wide InternalBuild flag with explicit confirmation, internal settings bundle, Security Research Device flag |
| Field editor | Read, search, add, edit, and remove `CacheExtra` fields; local plist import/export; String, Integer, Real, Boolean, Data, Date, Array, and Dictionary values |
| Changes | Automatic reading and manual re-read, staged before/after review, verified writes, per-preset restore |
| Backups | Automatic initial backup before device editing, backup before every write, original-value records; open, export, restore, and delete |
| Logs & restart | Exploit-stage logs and a manual device-restart prompt |

Usually, changing the region code alone is enough to try enabling Apple Intelligence; there is no need to change Sales Region. Selecting **United States** for Region Code sets `RegionCode` to `LL` and keeps the existing sales-region suffix. You can also choose China (Mainland), Hong Kong, Taiwan, Japan, or the United Kingdom. Sales Region and Region Code can be applied together: the sales suffix follows Sales Region, while the code follows Region Code.

> If you previously changed Sales Region, restore your device's original sales region and apply it first.

Disabling a preset or using its Revert button restores the recorded original values and types; keys that were originally absent are removed. If an older change has no original record, use **Remove Added Fields** only when you know those fields were added.

Presets modify capability flags; actual effects depend on the device and OS. China-mainland devices can use the Apple Intelligence and region options to attempt activation; availability also depends on the model, OS version, and Apple services.

Full feature list (Chinese): [docs/FEATURES_ZH-CN.md](docs/FEATURES_ZH-CN.md).

## Compatibility

Supports **iOS / iPadOS 27.x** for on-device MobileGestalt access. **iOS / iPadOS 26.x is not supported** for on-device MobileGestalt access (the app still installs — minimum iOS `26.0` — and local plist editing still works). Powered by [worse_query](https://github.com/forcequitOS/worse_query). SystemGroup access requires iOS 27; available features depend on the device and OS.

Signing requires a certificate and provisioning profile with at least one usable App Group. Sign the app and its embedded share extension with at least one **common App Group** (`group.com.huami.gestultx`), and keep the extension when re-signing. Both processes detect their actual signed App Groups at runtime. Distributed IPAs carry ad-hoc signatures with these entitlements embedded so SideStore and AltStore can detect them when re-signing; they are **not** signed with a developer certificate.

The easiest install needs no signing at all: [LiveContainer](https://github.com/khanhduytran0/LiveContainer) runs the original IPA without re-signing, so the App Group requirement is met without a paid developer account.

Full compatibility table: [docs/COMPATIBILITY_ZH-CN.md](docs/COMPATIBILITY_ZH-CN.md).

## Download

[Download LilaShift_5.1.2.ipa](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.1.2/LilaShift_5.1.2.ipa) · [Release details](https://github.com/fafa888uk/LilaShift-3.0/releases/tag/v5.1.2) · [Checksum](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.1.2/LilaShift_5.1.2.ipa.sha256)

Build `51000003` · arm64 · minimum iOS 26.0 · 10,365,119 bytes.

SHA-256: `d73a0e53b60db79c3a50d1b347df9df86dbaaded4b6d45bd39b367ccaf285c1f`

The ad-hoc signed IPA is not an App Store installation; use suitable signing/provisioning or a compatible container. [All releases](https://github.com/fafa888uk/LilaShift-3.0/releases).

## Install

Full step-by-step tutorial (Chinese): [docs/INSTALL_ZH-CN.md](docs/INSTALL_ZH-CN.md). Short version:

1. Install the IPA with [LiveContainer](https://github.com/khanhduytran0/LiveContainer) (no re-signing needed), or re-sign it with AltStore / SideStore / Sideloadly / a developer certificate — see the tutorial for the differences.
2. Open LilaShift and tap **Read Device** first.
3. Open **China Unlock**, review the staged items (10 on most models; 3 on native Apple Intelligence models), then apply.
4. **Restart the device** after applying — power fully off and back on; a SpringBoard refresh is not enough for eSIM. Then check eSIM and Apple Intelligence in system Settings.
5. To undo everything, use the one-tap restore — it reverts all staged items from the backup.

> Do **not** buy certificates from third-party signing services, and never give anyone your Apple ID password. If a method asks for either, stop.

## Requirements and caveats

- **eSIM hardware is required.** The unlock only flips capability flags; it does not add eSIM hardware to a device that has none.
- **Apple Intelligence depends on hardware and Apple's servers.** Turning the flags on does not guarantee the features appear or work.
- **Carrier and location rules still apply to a stock phone.** Without the unlock, a foreign eSIM cannot be installed while inside mainland China (Apple rule). After the unlock, a user in mainland China can add a foreign eSIM directly — no need to leave the country. Installing one abroad generally needs Location Services on. A Chinese carrier eSIM must be activated at a carrier store in China.
- **System updates may revert the changes.** Re-apply after updating iOS if needed.
- **Do not update iOS blindly.** GestaltX relies on an unpatched iOS sandbox-escape vulnerability (`worse_query`); Apple may close it in a future update. Confirm compatibility before updating if you rely on this tool.
- **Back up before applying.** The app backs up automatically, but a separate device backup is still good practice.
- **"Restore recorded original value" is not "true factory state."** Restore returns the values the app itself recorded before changing them. If a value was already changed before the app's first backup, the backup contains the already-changed value. See [docs/BACKUP_RESTORE_ZH-CN.md](docs/BACKUP_RESTORE_ZH-CN.md).

## Screenshots

No real-device screenshots for 5.1.1 are recorded here. Simulator snapshot references are test fixtures, not evidence that installation or device features work on this release.

## Frequently asked questions

### eSIM still doesn't work after unlocking, or "Add eSIM" disappeared

- **iPhone 18 Pro / Pro Max with two physical SIMs in the tray.** These models share one baseband channel between the dual physical slots and the eSIM. If both physical slots are occupied, the baseband can hide "Add eSIM." Fix: remove the SIM tray (empty), apply the unlock, cold restart, add the eSIMs, then reinsert the physical SIM(s).
- **A SpringBoard refresh is not enough for eSIM.** The baseband daemons (`CommCenter`, `ctkd`) do not reload the cache on a SpringBoard refresh. After applying, power the device fully off and back on.
- **Both switches must be on.** The region change and the eSIM change must both be applied; changing only the region code leaves the eSIM hardware lock in place.
- **Never change the model identifier (`ProductType`).** Forcing a China board (e.g. `iPhone19,7`) to a US model breaks baseband checks and hides the eSIM menu entirely.
- **Adding a foreign eSIM inside mainland China is blocked by Apple on a stock phone.** After the unlock, it can be added directly in mainland China — no need to leave the country. (Airplane mode + Wi-Fi through an overseas proxy is only a workaround for the pre-unlock case.)
- **Hardware limits.** Only models with a physical eUICC chip (iPhone Air, iPhone 18 series, etc.) can add eSIMs. Older dual-nano-SIM-only models have no eUICC chip, so the switch only unlocks FaceTime audio and AI region access.

### The preset page and MG Control don't agree

MG Control shows the live `CacheExtra` values; the preset page shows the last read. Tap **Re-read** on the home page first. If they still disagree, the values were written directly (bypassing the preset) — apply the one-tap unlock once to normalize them.

### AI shows 1/7 (or fewer than 7)

Only that many of the 7 AI capability flags are currently on. Open the Apple Intelligence page to see which ones. A change made by an older version persists in the cache until reverted; if it was made before this app's first backup, the backup already contains it.

### I want to restore the original state, but there is no backup

Restore can only return values the app recorded. Check the Backups page for any earlier backup first. If there is none:

- Keys that were **added** (did not exist before) → use **Remove Added Fields**, only for keys you are sure were added.
- Keys that were **modified** → set them back in MG Control. `RegionCode` and the AI flags are `CacheExtra` keys and searchable there. `green-tea` / `not-green-tea` are `CacheData` slots (#383 / #506) and are **not** searchable — set them via the eSIM preset instead (`green-tea` → `true`, `not-green-tea` → `false`).
- Restart the device after restoring.

### The AI menu doesn't appear, or Siri says "something went wrong"

Check that the region code is `LL`, the 7 AI flags are on, and the device has finished downloading the AI models (Wi-Fi + charging, idle for a while). Proxy rules matter: Siri domains (`guzzoni.apple.com`, `*.siri.apple.com`, `dejavu.apple.com`, `sequoia.apple.com`) must go **DIRECT** with a real IP, not through a proxy; AI / Private Cloud Compute domains go through a clean US node. Do not set the system region to United States if you want to keep China Mandarin call screening — set it to Taiwan instead.

If you use a proxy: Siri's core domains must go DIRECT with a real IP, never through a proxy or Fake-IP — `guzzoni.apple.com`, `*.siri.apple.com`, `dejavu.apple.com`, `sequoia.apple.com`, `*.smoot.apple.com` (in Surge, also add `guzzoni.apple.com`, `*.guzzoni.apple.com` and `*.siri.apple.com` to skip-proxy and always-real-ip). AI admission and Private Cloud Compute domains go through a clean US node that supports UDP/QUIC — `gspe1-ssl.ls.apple.com`, `*.issuer.apple.com`, `ropes.apple.com`, `mask-api.icloud.com`, `mask.icloud.com`, `mask-h2.icloud.com`, `*.app.apple.com`, `apple-relay.*`. Do not enable MitM decryption for `gspe1-ssl.ls.apple.com` or `*.smoot.apple.com`. If a generative feature fails with a network error (e.g. Code=32033 or Code=1009), check these rules first. Ready-made rule sets: AppleFlow (github.com/Kianuni/AppleFlow). Source: Erosion-CN FAQ Q3/Q6.

iOS 27.3 limitation: on China-hardware devices (CH/A), iOS 27.3 added an eligibility check that reads the hardware directly (log: `Eligibility returned no CN region policy on a CH region code device`). Even with the region code at LL and all AI flags on, Siri AI and some generative features can be blocked on 27.3; changing MobileGestalt cannot bypass it (Erosion-CN FAQ Q6, situation C). The workaround is to stay on or downgrade to iOS 27.2.x.

### Photos Clean Up works, but high-quality cleanup / extend / reimagine fails

On native-AI iPhones, the factory baseline needs `Personal Translator` slot #266 = `true` and `Audio Intelligence` slot #178 = `false`. Forcing the experimental Audio Intelligence slot can break ModelCatalog asset checks and make high-quality cleanup fail. Turn it off / restore the baseline and try again.

### Reinstalling the app, or the certificate expires

Backups are kept inside the app container — uninstalling the app deletes them. Export your backup before reinstalling or letting the certificate expire.

More questions: [docs/FAQ_ZH-CN.md](docs/FAQ_ZH-CN.md) and [docs/TROUBLESHOOTING_ZH-CN.md](docs/TROUBLESHOOTING_ZH-CN.md).

## Import a plist

In Files or another app, select a MobileGestalt plist, tap **Share**, and choose **LilaShift**. The share extension reads the supplied file and hands it to the app through the shared App Group — return to LilaShift if it does not open automatically. The app checks a device-bound proof from a GestaltX export, or at least two unique identifiers obtained from this device, then asks you to confirm the import. Files that cannot be verified are rejected. Previously imported files are never used as the reference for device identity.

Some original plists contain no unique device identifiers — export a copy from LilaShift on this device first; its verification key stays in the device-only Keychain and is never included in the file.

Shared files are checked at launch and on return to the foreground. Pending edits are preserved until you save or discard them. Confirmed imports open as local documents. **MG Control** supports adding, editing, renaming, and deleting typed keys and values. Use **Restore Imported Plist** to restore a verified file to this device; restoration requires a matching system cache layout and an additional confirmation, backs up the current file, and verifies the write. Restart the device afterward.

## Build it yourself

- **Build LilaShift IPA** (`.github/workflows/build.yml`) builds the selected source on the configured branch, pull-request, tag, release and manual triggers. It uses the standard `xcode-27` runner and uploads the IPA, SHA-256 file and build manifest in `LilaShift-<version>-<run_id>-<run_attempt>`. Ordinary builds have read-only repository permissions and do not create or overwrite release assets.
- **Run Swift Tests** (`.github/workflows/run-swift-tests.yml`) runs the XCTest suite on an iOS simulator using `xcode-27`. Snapshot artifacts are retained for seven days.
- **SwiftLint** (`.github/workflows/swiftlint.yml`) uses `xcode-27` and verifies the checksum of the pinned 0.65.1 tool. Existing lint rules remain enabled.
- **Check Licenses** (`.github/workflows/check-licenses.yml`) runs `scripts/check-licenses.py` on the standard `ubuntu-latest` runner.
- **Prepare Draft Release** (`.github/workflows/prepare-release.yml`, manual dispatch only) builds the selected branch and creates a **draft** release targeted at the actual checked-out source commit. It rejects an existing version tag or release and does not publish automatically.

The configured runners are [standard GitHub-hosted runners, free for public repositories](https://docs.github.com/en/actions/how-tos/write-workflows/choose-where-workflows-run/choose-the-runner-for-a-job). No paid runner fallback is configured. Build manifests identify the compiled source and toolchain; they do not certify real-device behavior.

## Language support

GestaltX follows your iOS language settings, with English as the default and fallback. Persian includes right-to-left layout support.

| Language | Locale |
|---|---|
| English | `en` |
| 简体中文 — Simplified Chinese | `zh-Hans` |
| 繁體中文（台灣）— Traditional Chinese (Taiwan) | `zh-Hant-TW` |
| 繁體中文（香港）— Traditional Chinese (Hong Kong) | `zh-Hant-HK` |
| Tiếng Việt — Vietnamese | `vi` |
| Русский — Russian | `ru` |
| فارسی — Persian | `fa` |
| 한국어 — Korean | `ko` |
| Español — Spanish | `es` |
| 日本語 — Japanese | `ja` |

## Open source and license

This project is distributed under the **GNU General Public License v3.0** — see [LICENSE](LICENSE) (byte-identical to upstream v1.0.7).

- Upstream project: [huamidev/GestaltX](https://github.com/huami1314/GestaltX) (original `v1.0.7`, commit `dfd4a7e`, plus PR #126, commit `c60519c`)
- Enhanced version maintainer: `@steam8871`
- Modifications in this build: the China Unlock preset (10 items; 3 on native Apple Intelligence models) and its safety checks, the light-lavender Liquid Glass redesign, one-line purpose descriptions, the author badge and progress cards, the in-app source-repository link, the open-source compliance section, the Erosion-CN-inspired hardening (write path, dynamic layout resolution, diff preview, dual-vault backup, region mode, AI checkup), the LilaShift rebrand, and the cat app icon.
- LilaShift 3.0 additions: the lightweight dashboard, the 58-item feature catalog, the unified compatibility model, the history/restore view, diagnostic caching, and the open-source contributor center (About page) with the per-project source record in `docs/OPEN_SOURCE_REFERENCES.md`. Also: Face ID recovery (restore only the four hardware-identity fields from a verified same-device backup, upstream GestaltX #128/#146, extended to iPhone 16/17/Air), clear-and-rebuild MobileGestalt cache (Erosion-CN mechanism, reimplemented; backup taken first), and a one-click AI baseline fix in the one-tap flow (Personal Translator slot #266 = 1, Audio Intelligence slot #178 = 0, absent AI keys filled).
- The complete corresponding source is in this repository (full source, no patch step).

## Credits

- **huamidev** — GestaltX
- [forcequitOS / Taj C — worse_query](https://github.com/forcequitOS/worse_query)
- [neonmodder123](https://github.com/neonmodder123)
- [skadz108](https://github.com/skadz108)
- [rooootdev — NeoSpring](https://github.com/rooootdev/neospring) (no license stated; respring use suspended and removed 2026-11-14 — see `docs/OPEN_SOURCE_REFERENCES.md`)
- [Nouvborne — Ketamine](https://github.com/Nouvborne/Ketamine)
- [huamidev — LCSign](https://sign.lc)
- [Kianuni — Erosion-CN](https://github.com/Kianuni/Erosion-CN)
- [lunginspector / jailbreak.party — Erosion](https://github.com/jailbreakdotparty/Erosion)
- [sasobhabha — Gester](https://github.com/sasobhabha/Gester)
- [Thomas Zoechling — ZIPFoundation](https://github.com/weichsel/ZIPFoundation)
- [GitHub Inc. — Primer Octicons](https://github.com/primer/octicons)
- [PoomSmart — MGKeys](https://github.com/PoomSmart/MGKeys)
- [leminlimez — Nugget](https://github.com/leminlimez/Nugget) (AGPL-3.0, reference only — no code ported)
- [rooootdev — mond](https://github.com/rooootdev/mond) (AGPL-3.0, reference only — no code ported)
- [frs0n — GestaltEdit](https://github.com/frs0n/GestaltEdit)
- [Point-Free — SnapshotTesting](https://github.com/pointfreeco/swift-snapshot-testing) (test tool, not shipped in the app)
- [Realm — SwiftLint](https://github.com/realm/SwiftLint) (build tool, not shipped in the app)

Full per-project record (license, evidence, relationship, files, IPA inclusion): [docs/OPEN_SOURCE_REFERENCES.md](docs/OPEN_SOURCE_REFERENCES.md). Per-feature origin map: [docs/FEATURE_ORIGIN_MATRIX.md](docs/FEATURE_ORIGIN_MATRIX.md).

## Disclaimer

This is an unofficial modified build, not affiliated with Apple or endorsed by the upstream author. For security research and educational purposes only. Use only on devices you own or are authorized to manage.

Back up your data before making changes. Modifying MobileGestalt may cause system instability or require a device restore. Capability flags do not guarantee features. You are responsible for the changes you apply and the resulting risks.

## License

[GNU GPL v3](LICENSE) · Copyright © 2026 huamidev. China Unlock enhancements maintained by `@steam8871`.
