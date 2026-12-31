<p align="center"><a href="https://fafa888.uk/"><img src="docs/images/lilashift-mark.webp" width="80" alt="紫序官网"></a></p>

<h1 align="center">紫序</h1>

紫序是 iPhone 和 iPad 上的开源工具箱。你可以把照片做成壁纸或 App 启动图，安装前查看 IPA 的签名和扩展，也可以在网络不通时检查 DNS 解析与连接耗时。

**当前正式版：6.4.3（Build 60000040）**

**[下载 IPA](https://fafa888.uk/downloads/)** · [最新正式版发布记录](https://github.com/fafa888uk/LilaShift-3.0/releases/latest) · [全部版本](https://github.com/fafa888uk/LilaShift-3.0/releases)

[安装指南](https://fafa888.uk/help/) · [设备与系统兼容性](https://fafa888.uk/compatibility/) · [中文入门](README_ZH-CN.md) / [English](README_EN.md) / [日本語](README_JA.md)

## 界面预览

<p align="center">
  <img src="docs/images/lilashift-home.webp" width="26%" alt="5.8 实拍：首页的设备、存储与连接状态">
  <img src="docs/images/lilashift-network.webp" width="26%" alt="5.8 实拍：网络中心的网络与连接状态">
  <img src="docs/images/lilashift-backup.webp" width="26%" alt="5.8 实拍：配置备份与恢复界面">
</p>

<p align="center"><sub>5.8 实拍 · iPhone Air · 5.8.0（Build 58000047），不是 6.0.0 的截图。<a href="docs/SCREENSHOTS_ZH-CN.md">截图说明</a> · <a href="https://fafa888.uk/experience/">观看真机录屏</a></sub></p>

## 第一次安装

从对应版本的发布页核对包型和文件名。重签前，先将原包的 SHA-256 与发布附件标注的摘要比对。

- **Full**：正式版 6.4.3（Build 60000040）提供 Full 包。包含内置 VPN 隧道，签名需支持 `packet-tunnel`，并确保主应用与网络扩展的权限匹配。
- **Free**：适合用个人 Apple 账户签名，保留分享扩展，不含内置 VPN 隧道。Free 不一定与 Full 同步发布，请以[下载页](https://fafa888.uk/downloads/)实际列出的构建为准。

<details>
<summary>历史版本：5.8 系列兼容性</summary>

支持 iOS / iPadOS 26.0–27.4 Beta，以实际测试为准。

以上为 5.8 系列的系统范围，不代表每项功能均可用。6.0.0 请查阅[当前兼容性说明](https://fafa888.uk/compatibility/)。

</details>

## 常用功能

| 想做什么 | 打开哪里 |
| :-- | :-- |
| 把一张照片做成壁纸，给常用 App 换个开场画面 | [壁纸工坊](https://fafa888.uk/features/53/) · [应用启动图](https://fafa888.uk/features/51/) · [主屏幕图标](https://fafa888.uk/features/107/) |
| 看看手里的 IPA 包含哪些扩展，检查紫序的签名何时到期 | [IPA 检查](https://fafa888.uk/features/85/) · [签名体检](https://fafa888.uk/features/122/) |
| 检查 DNS、IPv6 和连接耗时 | [网络环境](https://fafa888.uk/features/75/) · [端点检查](https://fafa888.uk/features/78/) |
| 核对机型、存储空间与系统构建号 | [设备诊断](https://fafa888.uk/features/73/) |
| 整理桌面前保留原布局，按记录恢复配置 | [布局备份](https://fafa888.uk/features/98/) · [配置备份](https://fafa888.uk/features/86/) · [恢复](https://fafa888.uk/features/87/) |

[在线手册](https://fafa888.uk/guide/) · [文档目录](docs/README.md) · [更新频道](https://t.me/LilaShiftUpdates) · [反馈问题](COMMUNITY.md)

> 修改系统配置前，请先用 iCloud 或电脑备份整机。紫序的配置备份只覆盖部分项目。功能是否可用还取决于设备硬件、系统、账户和运营商。

## 源码与贡献

[![main 源码版本](https://img.shields.io/badge/version-5.5.0-7954C8?label=main)](LilaShift.xcodeproj/project.pbxproj) · [更新记录](CHANGELOG_ZH-CN.md) · [参与开发](CONTRIBUTING.md) · [安全反馈](SECURITY.md)

`LilaShift-3.0` 是仓库名。上面的徽章对应 `main` 的工程版本，和 [正式发布的 IPA](https://github.com/fafa888uk/LilaShift-3.0/releases/latest) 可能不同。复现问题时请附上实际使用的版本和构建号；自行编译时请注明提交号。

- **应用**：[紫序 Xcode 工作区](LilaShift.xcworkspace/) · [界面样式](LilaShift/LilaShiftUnifiedStyles.swift) · [SwiftUI 界面与工具](LilaShift/) · [共享模块](Shared/) · [分享扩展](ShareExtension/)
- **网络**：[Network Hub](NetworkHubCore/) · [隧道扩展](NetworkHubPacketTunnel/) · [依赖与来源](docs/NETWORK_HUB_DEPENDENCIES.md)
- **检查**：[构建](.github/workflows/build.yml) · [测试](.github/workflows/run-swift-tests.yml) · [许可检查](scripts/check-licenses.py)

<details>
<summary>来源、修改记录与完整致谢</summary>

紫序基于 [huamidev / GestaltX](https://github.com/huami1314/GestaltX) v1.0.7 (`dfd4a7e`) + PR #126 (`c60519c`)，增强版由 `@steam8871` 维护。

早期版本在原项目基础上增加了地区预设、写入前检查和备份，参考了 Erosion-CN 的实现思路。后续版本加入设备概览、兼容性判断、配置历史、诊断、壁纸创作和网络中心。仓库包含修改后的源码。

- **huamidev** —— GestaltX
- [forcequitOS / Taj C — worse_query](https://github.com/forcequitOS/worse_query)
- [neonmodder123](https://github.com/neonmodder123)
- [skadz108](https://github.com/skadz108)
- [rooootdev — NeoSpring](https://github.com/rooootdev/neospring)（未声明许可证；respring 功能已于 2026-11-14 暂停使用并移除——详见 `docs/OPEN_SOURCE_REFERENCES.md`）
- [Nouvborne — Ketamine](https://github.com/Nouvborne/Ketamine)
- [huamidev — LCSign](https://sign.lc)
- [Kianuni — Erosion-CN](https://github.com/Kianuni/Erosion-CN)
- [lunginspector / jailbreak.party — Erosion](https://github.com/jailbreakdotparty/Erosion)
- [sasobhabha — Gester](https://github.com/sasobhabha/Gester)
- [Thomas Zoechling — ZIPFoundation](https://github.com/weichsel/ZIPFoundation)
- [GitHub Inc. — Primer Octicons](https://github.com/primer/octicons)
- [PoomSmart — MGKeys](https://github.com/PoomSmart/MGKeys)
- [leminlimez — Nugget](https://github.com/leminlimez/Nugget)（AGPL-3.0，仅作参考，未移植代码）
- [rooootdev — mond](https://github.com/rooootdev/mond)（AGPL-3.0，仅作参考，未移植代码）
- [frs0n — GestaltEdit](https://github.com/frs0n/GestaltEdit)
- [Point-Free — SnapshotTesting](https://github.com/pointfreeco/swift-snapshot-testing)（测试工具，未打包进 App）
- [Realm — SwiftLint](https://github.com/realm/SwiftLint)（构建工具，未打包进 App）

完整的逐项目记录（许可证、证据、关系、涉及文件、是否打包进 IPA）：[docs/OPEN_SOURCE_REFERENCES.md](docs/OPEN_SOURCE_REFERENCES.md)。逐功能来源对照表：[docs/FEATURE_ORIGIN_MATRIX.md](docs/FEATURE_ORIGIN_MATRIX.md)。

[Third-party notices](THIRD_PARTY_NOTICES.md) · [Network Hub source](docs/CORRESPONDING-SOURCE.md) · [W4 notices](W4NOTICES.md)

</details>

## 免责声明

本项目为非官方修改版本，与 Apple 无关，也未获得原项目作者背书。仅用于安全研究与学习目的。请仅在你拥有或已获得授权管理的设备上使用。

修改前请备份你的数据。修改 MobileGestalt 可能导致系统不稳定，或需要恢复设备。能力标志位不保证功能一定可用。你需要对自己应用的更改及由此产生的风险负责。

## License

[GNU GPL v3](LICENSE) · Copyright © 2026 huamidev。国行解锁增强功能由 `@steam8871` 维护。
