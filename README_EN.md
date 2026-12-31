<p align="center"><a href="https://fafa888.uk/"><img src="docs/images/lilashift-mark.webp" width="80" alt="LilaShift"></a></p>

<h1 align="center">LilaShift · 紫序</h1>

<p align="center"><strong>An open-source toolkit for iPhone and iPad</strong></p>

<p align="center">
  <a href="https://fafa888.uk/downloads/"><strong>IPA</strong></a> · <a href="https://fafa888.uk/help/">Install</a> · <a href="https://fafa888.uk/compatibility/">Compatibility</a> · <a href="https://github.com/fafa888uk/LilaShift-3.0/releases/latest">Releases</a>
</p>

<p align="center"><a href="README.md">简体中文</a> / English / <a href="README_JA.md">日本語</a></p>

Make a wallpaper from a photo, check an IPA before installing it, or find out where a connection stalls when Wi-Fi is up but a page won't load.

<p align="center">
  <img src="docs/images/lilashift-home.webp" width="26%" alt="Home: device, storage and connections">　<img src="docs/images/lilashift-network.webp" width="26%" alt="Network: connection status">　<img src="docs/images/lilashift-backup.webp" width="26%" alt="Profile: backups and restoration">
</p>
<p align="center"><sub>iPhone Air · 5.8.0 (58000047) / <a href="https://fafa888.uk/experience/">Watch the recording</a></sub></p>

## Choosing a build

LilaShift publishes IPA files for local signing. Check the [release notes](https://github.com/fafa888uk/LilaShift-3.0/releases/latest) for the build number, available packages and device testing status. Full and Free builds may ship separately.

- **Free** is for personal signing with an Apple Account. It includes the share extension but omits the built-in VPN tunnel.
- **Full** includes the VPN tunnel. Signing must cover both the app and the network extension, including the `packet-tunnel` entitlement.

Compare the original IPA’s SHA-256 with the digest on its release page **before** signing it. The [download page](https://fafa888.uk/downloads/) and [installation guide](https://fafa888.uk/help/) are in Chinese.

**Compatibility for 5.8:** installation requires iOS or iPadOS 26.0 or later. Core system presets primarily target 27.0–27.2.1. The public 27.3 release does not support new writes to core MobileGestalt settings. Hardware, account eligibility and carrier support still matter.

## What you can do

| Task | Guides in Chinese |
| :-- | :-- |
| Compose a wallpaper, personalize a launch image or add a Home Screen shortcut | [Wallpaper](https://fafa888.uk/features/53/) · [Launch image](https://fafa888.uk/features/51/) · [Icons](https://fafa888.uk/features/107/) |
| Inspect an IPA's metadata and extensions without running the app | [IPA inspection](https://fafa888.uk/features/85/) · [Signing details](https://fafa888.uk/features/122/) |
| Check DNS, IPv6 and the timing of each stage of a connection | [Network](https://fafa888.uk/features/75/) · [Endpoints](https://fafa888.uk/features/78/) |
| Review device details and restore selected settings | [Device](https://fafa888.uk/features/73/) · [Backup](https://fafa888.uk/features/86/) · [Restore](https://fafa888.uk/features/87/) |

Back up the device with iCloud or a computer before changing system settings. A LilaShift backup only covers selected settings.

[All guides](https://fafa888.uk/guide/) · [Community and feedback](COMMUNITY.md) · [Announcements](https://t.me/LilaShiftUpdates)

## Working with the source

`LilaShift-3.0` is the repository name, not the release number. The [Xcode project](LilaShift.xcodeproj/project.pbxproj) on `main` may differ from the published IPA. Include the exact build number in reports, or the commit if you built from source.

[LilaShift Xcode workspace](LilaShift.xcworkspace/) · [UI styles](LilaShift/LilaShiftUnifiedStyles.swift) · [SwiftUI app](LilaShift/) · [Network Hub](NetworkHubCore/) · [Build workflow](.github/workflows/build.yml) · [Tests](.github/workflows/run-swift-tests.yml) · [Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md)

<details>
<summary>Source, changes and credits</summary>

LilaShift is based on [huamidev / GestaltX](https://github.com/huami1314/GestaltX) v1.0.7 (`dfd4a7e`) + PR #126 (`c60519c`); enhancements maintained by `@steam8871`.

Early builds added regional presets, preflight checks and backups, drawing on Erosion-CN. Later releases added the dashboard, compatibility checks, change history, diagnostics, wallpaper tools and Network Hub. This repository contains the modified source.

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

[Third-party notices](THIRD_PARTY_NOTICES.md) · [Network Hub source](docs/CORRESPONDING-SOURCE.md) · [W4 notices](W4NOTICES.md)

</details>

## Disclaimer

This is an unofficial modified build, not affiliated with Apple or endorsed by the upstream author. For security research and educational purposes only. Use only on devices you own or are authorized to manage.

Back up your data before making changes. Modifying MobileGestalt may cause system instability or require a device restore. Capability flags do not guarantee features. You are responsible for the changes you apply and the resulting risks.

## License

[GNU GPL v3](LICENSE) · Copyright © 2026 huamidev. China Unlock enhancements maintained by `@steam8871`.
