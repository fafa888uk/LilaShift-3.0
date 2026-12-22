<p align="center"><a href="https://fafa888.uk/"><img src="docs/images/lilashift.webp" width="80" alt="LilaShift"></a></p>

<h1 align="center">紫序 LilaShift</h1>

<p align="center"><strong>iPhone 和 iPad 上的开源工具箱</strong></p>

<p align="center">
  <a href="https://fafa888.uk/downloads/"><strong>下载 IPA</strong></a> · <a href="https://fafa888.uk/help/">安装指南</a> · <a href="https://fafa888.uk/compatibility/">兼容性</a> · <a href="https://github.com/fafa888uk/LilaShift-3.0/releases/latest">发布记录</a>
</p>

<p align="center"><a href="README_ZH-CN.md">中文入门</a> / <a href="README_EN.md">English</a> / <a href="README_JA.md">日本語</a></p>

一张照片可以做成壁纸，也可以用作 App 启动图。安装 IPA 前，先看看它带了哪些扩展、用了什么签名。连上 Wi-Fi 却打不开网页时，网络中心会列出域名解析和建立连接各花了多久。

<p align="center">
  <img src="docs/images/home.webp" width="26%" alt="首页：设备、存储与连接状态">　<img src="docs/images/network.webp" width="26%" alt="网络中心：当前网络与连接">　<img src="docs/images/backup.webp" width="26%" alt="我的：配置备份与恢复">
</p>
<p align="center"><sub>iPhone Air · 5.8.0 (58000047) · <a href="docs/SCREENSHOTS_ZH-CN.md">查看截图</a> · <a href="https://fafa888.uk/experience/">真机录屏</a></sub></p>

## 第一次安装

紫序以**未签名 IPA** 发布。在 [下载页](https://fafa888.uk/downloads/) 选择适合自己签名条件的包。Free 和 Full 的构建号可能不同。[安装与排错](README_ZH-CN.md)

- **Free**：适合用个人 Apple 账户签名。保留分享扩展，不含内置 VPN 隧道。
- **Full**：包含 VPN 隧道，签名需要支持 `packet-tunnel`。主应用和网络扩展的权限都要匹配。

**5.8 系列**支持在 iOS 或 iPadOS 26.0 及以上版本安装。核心预设主要适用于 27.0–27.2.1；27.3 正式版不支持 MobileGestalt 核心配置的新写入。仅更换证书不会改变这一限制。

下载后先用发布页的 `SHA256SUMS` 核对原包，再自行签名。各构建的真机测试进度见 [发布说明](https://github.com/fafa888uk/LilaShift-3.0/releases/latest)。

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

[![main 源码版本](https://img.shields.io/badge/version-5.5.0-7954C8?label=main)](GestaltX.xcodeproj/project.pbxproj) · [更新记录](CHANGELOG_ZH-CN.md) · [参与开发](CONTRIBUTING.md) · [安全反馈](SECURITY.md)

`LilaShift-3.0` 是仓库名。上面的徽章对应 `main` 的工程版本，和 [正式发布的 IPA](https://github.com/fafa888uk/LilaShift-3.0/releases/latest) 可能不同。复现问题时请附上实际使用的版本和构建号；自行编译时请注明提交号。

- **应用**：[SwiftUI 界面与工具](GestaltX/) · [共享模块](Shared/) · [分享扩展](ShareExtension/)
- **网络**：[Network Hub](NetworkHubCore/) · [隧道扩展](NetworkHubPacketTunnel/) · [依赖与来源](docs/NETWORK_HUB_DEPENDENCIES.md)
- **检查**：[构建](.github/workflows/build.yml) · [测试](.github/workflows/run-swift-tests.yml) · [许可检查](scripts/check-licenses.py)

<details>
<summary>来源、修改记录与完整致谢</summary>

紫序基于 [huamidev / GestaltX](https://github.com/huami1314/GestaltX) v1.0.7 (`dfd4a7e`) + PR #126 (`c60519c`)，增强版由 `@steam8871` 维护。

早期版本在上游基础上增加了地区预设、写入前检查和备份，参考了 Erosion-CN 的实现思路。后续版本加入设备概览、兼容性判断、配置历史、诊断、壁纸创作和网络中心。仓库包含修改后的源码。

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

本项目为非官方修改版本，与 Apple 无关，也未获得上游作者背书。仅用于安全研究与学习目的。请仅在你拥有或已获得授权管理的设备上使用。

修改前请备份你的数据。修改 MobileGestalt 可能导致系统不稳定，或需要恢复设备。能力标志位不保证功能一定可用。你需要对自己应用的更改及由此产生的风险负责。

## License

[GNU GPL v3](LICENSE) · Copyright © 2026 huamidev。国行解锁增强功能由 `@steam8871` 维护。
