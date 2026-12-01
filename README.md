<p align="center"><img src="GestaltX/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="LilaShift" width="96"></p>

# LilaShift · 紫序

[English](README.md) · [简体中文](README_ZH-CN.md) · [日本語](README_JA.md)

**An open-source iPhone and iPad toolkit for device exploration, customization, diagnostics, IPA review and configuration backups.**

| Channel | Version | Download |
| --- | --- | --- |
| Latest release | **5.1.2** · `51000003` | [Download IPA](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.1.2/LilaShift_5.1.2.ipa) · [Release notes](https://github.com/fafa888uk/LilaShift-3.0/releases/tag/v5.1.2) |

**7 groups · 45 pages · 91 catalog entries.** All four release CI workflows passed; 1,183 tests passed, zero failures or skips. On 2026-12-01, the user confirmed real-device installation, eSIM activation, Apple Intelligence availability, restoration of tested configuration and DVT pairing. Scrolling stutter was previously reported; broader device compatibility, actual map movement and reconnection remain unverified.

[Full feature and usage guide (Chinese)](docs/GUIDE_5_1_2_ZH-CN.md) · [Telegram updates](https://t.me/LilaShiftUpdates)

[Compatibility](docs/COMPATIBILITY_ZH-CN.md) · [User guide](docs/USER_GUIDE_ZH-CN.md) · [Backup and restore](docs/BACKUP_RESTORE_ZH-CN.md) · [Report an issue](https://github.com/fafa888uk/LilaShift-3.0/issues/new/choose) · [GPLv3](LICENSE)

Based on GestaltX. The repository name `LilaShift-3.0` is retained and is not the app version.

[![Version](https://img.shields.io/badge/version-5.1.2-purple)](https://github.com/fafa888uk/LilaShift-3.0/releases) [![Build](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/build.yml) [![Swift Tests](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/run-swift-tests.yml/badge.svg?branch=main)](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/run-swift-tests.yml) [![Licenses](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/check-licenses.yml/badge.svg?branch=main)](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/check-licenses.yml) [![SwiftLint](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/swiftlint.yml/badge.svg?branch=main)](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/swiftlint.yml)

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

## Quick start

1. [Download the IPA](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.1.2/LilaShift_5.1.2.ipa) and check its [SHA-256](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.1.2/LilaShift_5.1.2.ipa.sha256).
2. Minimum installation target iOS/iPadOS 26.0, arm64. The IPA is ad-hoc signed, not App Store distributed; use valid provisioning and signing or a compatible container. On-device MobileGestalt access depends on the specific iOS 27.x build.
3. Open the app, inspect compatibility and device status. Back up your device before configuration changes. Use read-only tools independently; do not apply unsupported settings.
4. Read the [91-entry manual (Chinese)](docs/FEATURES_ZH-CN.md), [installation guide](docs/INSTALL_ZH-CN.md), [FAQ](docs/FAQ_ZH-CN.md), and [troubleshooting](docs/TROUBLESHOOTING_ZH-CN.md).

## Release 5.1.2

GitHub Latest · Build 51000003 · 10,365,119 bytes · [Release](https://github.com/fafa888uk/LilaShift-3.0/releases/tag/v5.1.2). Four CI jobs passed for the original release source; user-confirmed hardware results are limited to tested devices. Scrolling stutter remains a known issue. DVT map movement and reconnect have not been separately confirmed. Wallet and passcode designs are preview/export only; creative wallpapers export static images; resource charts monitor this app, not the entire system.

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

## Disclaimer

This is an unofficial modified build, not affiliated with Apple or endorsed by the upstream author. For security research and educational purposes only. Use only on devices you own or are authorized to manage.

Back up your data before making changes. Modifying MobileGestalt may cause system instability or require a device restore. Capability flags do not guarantee features. You are responsible for the changes you apply and the resulting risks.

## License

[GNU GPL v3](LICENSE) · Copyright © 2026 huamidev. China Unlock enhancements maintained by `@steam8871`.
