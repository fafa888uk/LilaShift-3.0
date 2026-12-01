<p align="center"><img src="GestaltX/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="LilaShift" width="96"></p>

# LilaShift · 紫序

[English](README.md) · [简体中文](README_ZH-CN.md) · [日本語](README_JA.md)

**LilaShift is an open-source, all-in-one toolkit for iPhone and iPad, bringing together device capability exploration, system personalization, developer tools, network diagnostics, IPA security auditing, creative wallpapers, and configuration backup & restore. Free and open source, with a modern Liquid Glass interface and local, privacy-first diagnostics.**

| Channel | Version | Download |
| --- | --- | --- |
| Latest release | **5.1.2** · `51000003` | [Download IPA](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.1.2/LilaShift_5.1.2.ipa) · [Release notes](https://github.com/fafa888uk/LilaShift-3.0/releases/tag/v5.1.2) |
| Network Hub development | **5.2.0 beta** · `52000001` | [Prerelease builds](https://github.com/fafa888uk/LilaShift-3.0/releases) |

**7 groups · 45 tool pages · 46 feature presets · 91 catalog entries in total.** All four release CI workflows passed; 1,183 tests passed, zero failures or skips. On 2026-12-01, the user confirmed real-device installation, eSIM activation, Apple Intelligence availability, restoration of tested configuration and DVT pairing. Scrolling stutter was previously reported; broader device compatibility, actual map movement and reconnection remain unverified.

[Full feature and usage guide (Chinese)](docs/GUIDE_5_1_2_ZH-CN.md) · [Telegram updates](https://t.me/LilaShiftUpdates)

[Compatibility](docs/COMPATIBILITY_ZH-CN.md) · [User guide](docs/USER_GUIDE_ZH-CN.md) · [Backup and restore](docs/BACKUP_RESTORE_ZH-CN.md) · [Report an issue](https://github.com/fafa888uk/LilaShift-3.0/issues/new/choose) · [GPLv3](LICENSE)

Based on GestaltX. The repository name `LilaShift-3.0` is retained and is not the app version.

[![Version](https://img.shields.io/badge/version-5.2.0-purple)](https://github.com/fafa888uk/LilaShift-3.0/releases) [![Build](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/build.yml) [![Swift Tests](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/run-swift-tests.yml/badge.svg?branch=main)](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/run-swift-tests.yml) [![Licenses](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/check-licenses.yml/badge.svg?branch=main)](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/check-licenses.yml) [![SwiftLint](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/swiftlint.yml/badge.svg?branch=main)](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/swiftlint.yml) [![Stars](https://img.shields.io/github/stars/fafa888uk/LilaShift-3.0)](https://github.com/fafa888uk/LilaShift-3.0/stargazers) [![Downloads](https://img.shields.io/github/downloads/fafa888uk/LilaShift-3.0/total)](https://github.com/fafa888uk/LilaShift-3.0/releases) [![License](https://img.shields.io/github/license/fafa888uk/LilaShift-3.0)](LICENSE)

## Network Hub beta

Use the **Network** tab to import subscriptions, manage nodes, measure server TCP latency, check public services and egress IP, and create encrypted backups. The beta runs in basic compatibility mode. See the [Network Hub guide and compatibility](docs/NETWORK_HUB.md).

The development branch also contains the Packet Flow candidate. It builds a separate iOS extension for qualified developer signing. Review the supported input formats, routing, privacy disclosures and device acceptance criteria in the [Packet Flow guide](docs/NETWORK_HUB_PACKET_FLOW.md).

The full-mode development candidate uses Apple’s public Packet Flow API. See the [Packet Flow guide](docs/NETWORK_HUB_PACKET_FLOW.md) for implementation status, test boundaries, and signing requirements.

---

## Explore LilaShift

| Group | Catalog items | Highlights |
| --- | ---: | --- |
| Smart enhancements | 14 | Apple Intelligence, eSIM capability, device fingerprint |
| Location & device | 3 | DVT developer testing, pairing guidance, device identification |
| System management | 22 | Capability inspection, presets, modification history |
| Personalization | 27 | Wallpaper creation, cutout, appearance, theme previews |
| Diagnostics & monitoring | 19 | Network probes, QUIC/TLS, local reports, app resource metrics |
| Data & security | 6 | IPA static audit, backups, file and plist workspace |
| About & help | 7 separate help entries | Compatibility, licensing, support links; in-app tutorial and FAQ are not implemented |

## Screenshots

<p align="center"><img src="GestaltX/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="LilaShift app icon" width="96"></p>

There are currently **no publicly releasable, privacy-reviewed runtime screenshots** in this repository: no unreviewed real-device captures are published, and no mock-ups are presented as real app screens. The full audit of image assets that actually exist in the repository (paths, origin, privacy review, homepage suitability) is in the [screenshot asset audit (Chinese)](docs/SCREENSHOTS_ZH-CN.md). Any screenshots added later will state their source (real device / simulator / test snapshot) and pass a privacy check (no serial numbers, UDID, IMEI, Apple ID, pairing files or network keys).

## Core features and dedicated guides

- **Smart enhancements** — Apple Intelligence, Siri AI, eSIM capability and the device capability fingerprint. A capability flag is not the same as a working feature; see the [91-entry manual (Chinese)](docs/FEATURES_ZH-CN.md).
- **DVT developer tools** — device pairing, connection status and the map test surface. Pairing is user-confirmed on a real device; actual map movement and reconnection have no separate verification record — [DVT guide (Chinese)](docs/DVT_ZH-CN.md).
- **IPA security audit** — static analysis of IPA structure, signing, entitlements and dynamic libraries; audited apps are never installed or executed — [IPA audit guide (Chinese)](docs/IPA_AUDIT_ZH-CN.md).
- **Network diagnostics** — public IP, ping, traceroute, QUIC/TLS checks and report export — [network guide (Chinese)](docs/NETWORK_ZH-CN.md).
- **Creative wallpaper studio** — parallax, cutout, particles and day/night wallpapers, mainly exporting static PNGs plus in-app animated previews; Wallet card and passcode-keypad designs are preview/export only — [wallpaper guide (Chinese)](docs/WALLPAPER_ZH-CN.md).
- **Diagnostics & monitoring** — device overview, health score and live resource charts (this app's own process only, not whole-system monitoring) — [diagnostics guide (Chinese)](docs/DIAGNOSTICS_ZH-CN.md).
- **Backup & restore** — dual-vault backups, SHA-256 verification, modification timeline and precise restore; a configuration backup is not a substitute for an iCloud or computer full-device backup — [backup and restore](docs/BACKUP_RESTORE_ZH-CN.md).

## Installation and quick start

1. [Download the IPA](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.1.2/LilaShift_5.1.2.ipa) and check its [SHA-256](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.1.2/LilaShift_5.1.2.ipa.sha256).
2. Minimum installation target iOS/iPadOS 26.0, arm64. The IPA is ad-hoc signed, not App Store distributed; use valid provisioning and signing or a compatible container. On-device MobileGestalt access depends on the specific iOS 27.x build.
3. Open the app, inspect compatibility and device status. Back up your device before configuration changes. Use read-only tools independently; do not apply unsupported settings.
4. Read the [91-entry manual (Chinese)](docs/FEATURES_ZH-CN.md), [installation guide](docs/INSTALL_ZH-CN.md), [FAQ](docs/FAQ_ZH-CN.md), and [troubleshooting](docs/TROUBLESHOOTING_ZH-CN.md).

## Real-device testing and compatibility

Minimum iOS/iPadOS 26.0, arm64. On 2026-12-01 the user confirmed, on the tested device and configuration only (not an all-model compatibility certification): real-device installation, eSIM activation, Apple Intelligence actually working, DVT pairing, and restoration of the tested configuration. See [Compatibility](docs/COMPATIBILITY_ZH-CN.md) and the verification table below.

## FAQ (summary)

- **A flag is on but the feature does not appear?** A capability flag is not a working feature; hardware, OS version and Apple service eligibility also decide — see the [FAQ](docs/FAQ_ZH-CN.md).
- **Installation fails or the certificate expired?** Verify the SHA-256 and your signing/provisioning first — see the [installation guide](docs/INSTALL_ZH-CN.md) and [troubleshooting](docs/TROUBLESHOOTING_ZH-CN.md).
- **How do I restore the original configuration?** Use the in-app backup restore and each feature's own restore entry — see [Backup and restore](docs/BACKUP_RESTORE_ZH-CN.md).
- **Where do updates appear?** [GitHub Releases](https://github.com/fafa888uk/LilaShift-3.0/releases/latest) and the [official Telegram channel](https://t.me/LilaShiftUpdates).

## Release 5.1.2

GitHub Latest · Build 51000003 · 10,365,119 bytes · [Release](https://github.com/fafa888uk/LilaShift-3.0/releases/tag/v5.1.2). Four CI jobs passed for the original release source; user-confirmed hardware results are limited to tested devices. Scrolling stutter remains a known issue. **Known issue: the IPA security audit page renders blank on a real device in 5.1.2** (root cause located — it is the only List-rooted diagnostics page embedded in a ScrollView host; a later hotfix will address it). It is not fixed until a later version verifies it. DVT map movement and reconnect have not been separately confirmed. Wallet and passcode designs are preview/export only; creative wallpapers export static images; resource charts monitor this app, not the entire system.

SHA-256: `d73a0e53b60db79c3a50d1b347df9df86dbaaded4b6d45bd39b367ccaf285c1f`

[Complete validation record](docs/RELEASE_5_1_2.md) · [Changelog](CHANGELOG.md) · [Telegram](https://t.me/LilaShiftUpdates)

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
| IPA security audit page (5.1.2, real device) | ❌ **Known issue** — renders blank on a real device; root cause located, hotfix pending. Not claimed as fixed. |
| eSIM activation after unlocking | ✅ **Passed (user-reported)** — tested device/configuration only. |
| Apple Intelligence actually appearing / working | ✅ **Passed (user-reported)** — tested device/configuration only. |
| Restore returning a device to its exact prior state | ✅ **Passed (user-reported)** — tested device/configuration only. |

Changing a MobileGestalt flag is **not** the same as the feature working: a flag can read as "on" while the hardware, OS version, or Apple services still say no. Nothing in this README claims every device can unlock everything.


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

## Reporting issues

Report bugs, documentation errors or compatibility problems via [GitHub Issues](https://github.com/fafa888uk/LilaShift-3.0/issues/new/choose), including the version (5.1.2 / build 51000003), device model and OS version. Never post serial numbers, UDIDs, Apple IDs or pairing files in a public issue. Release updates: [official Telegram channel](https://t.me/LilaShiftUpdates).

## Disclaimer

This is an unofficial modified build, not affiliated with Apple or endorsed by the upstream author. For security research and educational purposes only. Use only on devices you own or are authorized to manage.

Back up your data before making changes. Modifying MobileGestalt may cause system instability or require a device restore. Capability flags do not guarantee features. You are responsible for the changes you apply and the resulting risks.

## License

[GNU GPL v3](LICENSE) · Copyright © 2026 huamidev. China Unlock enhancements maintained by `@steam8871`.
