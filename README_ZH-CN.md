<p align="center"><img src="GestaltX/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="LilaShift" width="96"></p>

# LilaShift · 紫序

[English](README.md) · [简体中文](README_ZH-CN.md) · [日本語](README_JA.md)

**紫序 LilaShift 是面向 iPhone 和 iPad 的开源综合工具箱，集设备能力探索、系统个性化、开发者工具、网络诊断、IPA 安全审计、创意壁纸及配置备份恢复于一体。开源免费，采用现代化 Liquid Glass 界面，诊断以本地处理为主，注重隐私保护。**

| 渠道 | 版本 | 下载 |
| --- | --- | --- |
| 最新正式版 | **5.3.0** · `53000001` | [直接下载 IPA](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.3.0/LilaShift_5.3.0.ipa) · [发布详情](https://github.com/fafa888uk/LilaShift-3.0/releases/tag/v5.3.0) |
| 网络中心开发版 | **5.2.0 测试版** · `52000001` | [测试版发布页](https://github.com/fafa888uk/LilaShift-3.0/releases) |

**7 大分类 · 45 个工具页面 · 46 项功能预设 · 共 91 项功能目录。** 发布提交四项 CI 全绿，1,183 项测试通过，0 失败、0 跳过。2026-12-01 用户确认真机安装、eSIM 激活、Apple Intelligence 实际可用、所测试配置恢复及 DVT 配对成功。此前反馈滑动卡顿，地图实际移动、重连及跨机型兼容性仍待验证。

[完整功能与使用指南](docs/GUIDE_5_1_2_ZH-CN.md) · [Telegram 官方更新频道](https://t.me/LilaShiftUpdates)

[兼容性](docs/COMPATIBILITY_ZH-CN.md) · [使用指南](docs/USER_GUIDE_ZH-CN.md) · [备份与恢复](docs/BACKUP_RESTORE_ZH-CN.md) · [问题反馈](https://github.com/fafa888uk/LilaShift-3.0/issues/new/choose) · [GPLv3](LICENSE)

**5.5.0 Aurora 候选：**源码沿用 5.4 Aurora 的安装标识 `com.fafa.lilashift.aurora`。实签包、设备授权和同签名覆盖升级待验收。Aurora 正式 iOS 验收使用 Codemagic。[Aurora 发布要求](docs/OTA-RELEASE.md#aurora-550)

项目基于 GestaltX。仓库名沿用 `LilaShift-3.0`，不代表应用版本。

[![Version](https://img.shields.io/badge/version-5.5.0-purple)](https://github.com/fafa888uk/LilaShift-3.0/releases) [![Build](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/build.yml) [![Swift Tests](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/run-swift-tests.yml/badge.svg?branch=main)](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/run-swift-tests.yml) [![Licenses](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/check-licenses.yml/badge.svg?branch=main)](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/check-licenses.yml) [![SwiftLint](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/swiftlint.yml/badge.svg?branch=main)](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/swiftlint.yml) [![Stars](https://img.shields.io/github/stars/fafa888uk/LilaShift-3.0)](https://github.com/fafa888uk/LilaShift-3.0/stargazers) [![Downloads](https://img.shields.io/github/downloads/fafa888uk/LilaShift-3.0/total)](https://github.com/fafa888uk/LilaShift-3.0/releases) [![License](https://img.shields.io/github/license/fafa888uk/LilaShift-3.0)](LICENSE)

---

## 七大功能分类

| 分类 | 项数 | 核心用途 |
| --- | ---: | --- |
| A 智能增强 | 14 | Apple 智能、Siri、eSIM 能力、设备指纹 |
| B 定位与设备 | 3 | DVT 开发者定位测试、配对指引、设备识别 |
| C 系统管理 | 22 | 系统能力、自定义预设、修改记录 |
| D 个性化 | 27 | 壁纸工坊、AI 抠图、锁屏、启动图、主题预览 |
| E 诊断与监控 | 19 | 网络探针、QUIC/TLS、日志及本应用资源监控 |
| F 数据与安全 | 6 | IPA 安全审计、备份恢复、文件与 plist |
| G 关于与帮助 | 另有 7 个入口 | 兼容性、许可证、更新频道；应用内教程与 FAQ 尚未实现 |

**[查看全部 91 项功能：每一项的用途、操作步骤、限制和注意事项](docs/FEATURES_ZH-CN.md)**

## 软件截图

<p align="center"><img src="GestaltX/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="LilaShift App 图标" width="96"></p>

目前仓库内**暂无可公开的已审核运行截图**：现行版本暂不放未经隐私检查的真机截图，也不使用伪造或设计效果图冒充真实运行画面。仓库内图片素材的完整审计（真实存在的图片路径、来源、隐私检查结论与可用性）见 [截图素材审计](docs/SCREENSHOTS_ZH-CN.md)。后续补入的截图将注明来源（真机 / 模拟器 / 测试快照）并经过隐私检查（不含序列号、UDID、IMEI、Apple ID、配对文件与网络密钥）。

## 核心功能与独立教程

- **智能增强**：Apple Intelligence、Siri AI、eSIM 能力与设备能力指纹——系统能力标记不等于功能实际可用，详见 [91 项功能手册](docs/FEATURES_ZH-CN.md)。
- **DVT 开发者工具**：设备配对、连接状态与地图测试界面，配对已获用户真机确认；地图实际移动与重新连接尚无单独验证记录——[DVT 教程](docs/DVT_ZH-CN.md)。
- **IPA 安全审计**：静态分析 IPA 结构、签名、权限与动态库，不安装、不执行被检测软件——[IPA 安全审计教程](docs/IPA_AUDIT_ZH-CN.md)。
- **网络诊断**：公网 IP、Ping、路由追踪、QUIC/TLS 检测与报告导出——[网络诊断教程](docs/NETWORK_ZH-CN.md)。
- **创意壁纸工坊**：视差、抠图、粒子、昼夜双生等工具，主要导出静态 PNG 与应用内动态预览；Wallet 卡面与密码键盘主题仅预览和导出——[壁纸工坊教程](docs/WALLPAPER_ZH-CN.md)。
- **设备诊断与监控**：设备概况、健康评分、实时资源曲线（仅统计紫序本应用进程，不是全系统监控）——[诊断与监控教程](docs/DIAGNOSTICS_ZH-CN.md)。
- **备份与恢复**：双金库备份、SHA256 校验、修改时间线与精准恢复；配置备份不能替代 iCloud 或电脑整机备份——[备份与恢复](docs/BACKUP_RESTORE_ZH-CN.md)。
- **OTA 远程更新中心**（5.3.0）：软件更新检查（Stable/Beta/Nightly 三通道、Ed25519 签名清单、断点续传下载与 SHA256 校验）、远程资源中心（规则、数据库、教程与预设免发版更新）、消息中心与功能开关——[OTA 使用说明](docs/OTA.md) · [管理员教程](docs/OTA-ADMIN.md) · [自动化发布教程](docs/OTA-RELEASE.md) · [OTA 常见问题](docs/OTA-FAQ.md)。

## 安装教程

1. [下载正式版 IPA](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.3.0/LilaShift_5.3.0.ipa)，核对 [SHA-256 文件](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.3.0/LilaShift_5.3.0.ipa.sha256)。
2. 最低 iOS/iPadOS 26.0，arm64；原包为 ad-hoc 签名，并非 App Store 应用。使用有效签名和描述文件，主应用与分享扩展应具备共同获授权的 App Group，或使用兼容容器。设备级 MobileGestalt 访问依具体 iOS 27.x 构建而定。
3. 首次打开查看设备概况和兼容性；网络、壁纸、IPA 审计等工具可独立使用。涉及配置前先整机备份，不支持或读取失败时不要强行应用。
4. [详细安装教程](docs/INSTALL_ZH-CN.md) · [使用教程 / 日常操作指南](docs/USER_GUIDE_ZH-CN.md) · [备份与恢复](docs/BACKUP_RESTORE_ZH-CN.md) · [常见问题](docs/FAQ_ZH-CN.md) · [故障排查](docs/TROUBLESHOOTING_ZH-CN.md)。

## 真机测试与兼容性

最低 iOS/iPadOS 26.0、arm64。用户已于 2026-12-01 在测试设备上确认（限测试设备及配置，不代表全机型兼容性认证）：真机安装成功、eSIM 激活成功、Apple Intelligence 实际可用、DVT 真机配对成功、所测试配置恢复成功。完整兼容范围见 [兼容性说明](docs/COMPATIBILITY_ZH-CN.md) 与下方验证状态表。

## 常见问题（摘要）

- **标志位开启了，功能却没出现？** 能力标记不等于实际可用，还取决于硬件、系统版本与 Apple 服务资格，详见 [常见问题](docs/FAQ_ZH-CN.md)。
- **安装失败或证书过期？** 先核对 SHA256、签名与描述文件有效性，见 [安装教程](docs/INSTALL_ZH-CN.md) 与 [故障排查](docs/TROUBLESHOOTING_ZH-CN.md)。
- **如何恢复原始配置？** 使用应用内备份恢复与各功能的独立恢复入口，见 [备份与恢复](docs/BACKUP_RESTORE_ZH-CN.md)。
- **后续更新从哪里获取？** [GitHub Releases](https://github.com/fafa888uk/LilaShift-3.0/releases/latest) 与 [Telegram 官方更新频道](https://t.me/LilaShiftUpdates)。

## 5.1.2 正式版

Build 51000003 · 10,365,119 字节 · [正式发布页](https://github.com/fafa888uk/LilaShift-3.0/releases/tag/v5.1.2)。Reloc/MFi 路线已退役；DVT 配对获用户真机确认。七大分类、统一卡片、窄屏与大字号布局、Liquid Glass 外观已进入本版本。钱包卡面和密码键盘仅预览/导出，创作工坊主要输出静态图片，资源曲线仅统计紫序本应用。滚动卡顿仍待优化；地图实际移动及重连尚无独立验收记录。**已知问题：IPA 安全审计页在 5.1.2 真机上打开为空白**（已定位根因：该页为 List 根视图却被嵌入 ScrollView 宿主，后续热修版本处理），在热修发布前请勿据此判断审计功能本身；该问题未经进一步版本验证，不得视为已解决。

SHA-256：`d73a0e53b60db79c3a50d1b347df9df86dbaaded4b6d45bd39b367ccaf285c1f`

[完整验证记录](docs/RELEASE_5_1_2.md) · [历史更新日志](CHANGELOG_ZH-CN.md) · [Telegram 官方更新频道](https://t.me/LilaShiftUpdates)

## 已验证内容与未验证内容

| 项目 | 验证状态 |
|---|---|
| CI 源码构建（`Build LilaShift IPA`） | ✅ **通过** — [Build #600](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/46650165658) |
| Swift 单元测试（`Run Swift Tests`） | ✅ **通过** — [Tests #616](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/46650165683) · 1,183 / 0 / 0 |
| 许可证 / 署名检查（`Check Licenses`） | ✅ **通过** — [Licenses #397](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/46650165654) |
| 代码规范（`SwiftLint`） | ✅ **通过** — [SwiftLint #335](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/46650165408) · 4 条非严重警告 |
| 真机安装及使用 | ✅ **已通过（用户真机确认）** — 仅限本次测试设备及配置。 |
| DVT 配对 | 用户反馈成功；地图移动及重连待验证。 |
| 滚动流畅度 | 用户报告卡顿，待优化。 |
| IPA 安全审计页（5.1.2 真机） | ❌ **已知问题** — 真机打开为空白，根因已定位，后续热修处理；未修复前不宣传已解决。 |
| 解锁后的 eSIM 激活 | ✅ **已通过（用户真机确认）** — 仅限本次测试设备及配置。 |
| Apple Intelligence 实际出现 / 可用 | ✅ **已通过（用户真机确认）** — 仅限本次测试设备及配置。 |
| 恢复后设备是否回到原始状态 | ✅ **已通过（用户真机确认）** — 仅限本次测试设备及配置。 |

修改 MobileGestalt 标志位**不等于**功能真正可用：标志位可能显示为"已开启"，但硬件、系统版本或 Apple 服务端仍可能拒绝。本文档不保证任何设备都能解锁全部功能。


## 自行构建

- **Build LilaShift IPA**（`.github/workflows/build.yml`）按配置的分支、PR、标签、Release 和手动触发条件构建选定源码，使用标准 `xcode-27` 环境。IPA、SHA-256 文件及构建 manifest 归入 `LilaShift-<版本号>-<run_id>-<run_attempt>` 产物。普通构建只有仓库只读权限，不创建或覆盖发布附件。
- **Run Swift Tests**（`.github/workflows/run-swift-tests.yml`）在 `xcode-27` 的 iOS 模拟器上运行 XCTest；快照产物保留 7 天。
- **SwiftLint**（`.github/workflows/swiftlint.yml`）使用 `xcode-27`，校验固定版本 0.65.1 的工具摘要；保留现有检查规则。
- **Check Licenses**（`.github/workflows/check-licenses.yml`）在标准 `ubuntu-latest` 环境运行 `scripts/check-licenses.py`。
- **Prepare Draft Release**（`.github/workflows/prepare-release.yml`，仅手动触发）构建所选分支，按实际检出的源码提交创建**草稿** Release；若版本标签或发布已存在则拒绝覆盖，不会自动公开发布。

配置采用[公开仓库免费的 GitHub 标准托管运行环境](https://docs.github.com/en/actions/how-tos/write-workflows/choose-where-workflows-run/choose-the-runner-for-a-job)，没有付费环境回退。构建 manifest 用于核对编译源码与工具链，不代表真机功能验收。

## 语言支持

GestaltX 跟随你的 iOS 语言设置，默认语言与回退语言为英语。波斯语支持从右到左的布局。

| 语言 | Locale |
|---|---|
| English | `en` |
| 简体中文 | `zh-Hans` |
| 繁體中文（台灣） | `zh-Hant-TW` |
| 繁體中文（香港） | `zh-Hant-HK` |
| Tiếng Việt — 越南语 | `vi` |
| Русский — 俄语 | `ru` |
| فارسی — 波斯语 | `fa` |
| 한국어 — 韩语 | `ko` |
| Español — 西班牙语 | `es` |
| 日本語 — 日语 | `ja` |

## 开源与协议

本项目以 **GNU General Public License v3.0** 协议发布——详见 [LICENSE](LICENSE)（与上游 v1.0.7 的协议文本完全一致）。

- 上游项目：[huamidev/GestaltX](https://github.com/huami1314/GestaltX)（`v1.0.7`，提交 `dfd4a7e`，加上 PR #126，提交 `c60519c`）
- 增强版维护者：`@steam8871`
- 本版本中的修改内容：国行解锁预设（10 项；原生 Apple Intelligence 机型 3 项）及其安全检查、浅紫色 Liquid Glass 重新设计、每项功能的一句话用途说明、作者徽章与进度卡片、App 内源码仓库链接、开源合规页面、参考 Erosion-CN 思路做的加固（写入路径、动态布局解析、差异预览、双保险库备份、区域模式、AI 体检）、紫序品牌重塑，以及猫咪应用图标。
- LilaShift 3.0 新增内容：轻量仪表盘、58 项功能目录、统一兼容性模型、历史/恢复视图、诊断缓存，以及带每个项目来源记录的开源贡献者中心（"关于"页），详细记录见 `docs/OPEN_SOURCE_REFERENCES.md`。
- 完整的对应源码均在本仓库中（全量源码，无单独补丁步骤）。

## 致谢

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

## 问题反馈

功能异常、文档错误或兼容性问题请通过 [GitHub Issues](https://github.com/fafa888uk/LilaShift-3.0/issues/new/choose) 反馈，并附版本（5.3.0 / Build 53000001）、设备型号与系统版本；请勿在公开 Issue 中贴出序列号、UDID、Apple ID、配对文件等个人信息。版本更新通知见 [Telegram 官方更新频道](https://t.me/LilaShiftUpdates)。

## 免责声明

本项目为非官方修改版本，与 Apple 无关，也未获得上游作者背书。仅用于安全研究与学习目的。请仅在你拥有或已获得授权管理的设备上使用。

修改前请备份你的数据。修改 MobileGestalt 可能导致系统不稳定，或需要恢复设备。能力标志位不保证功能一定可用。你需要对自己应用的更改及由此产生的风险负责。

## License

[GNU GPL v3](LICENSE) · Copyright © 2026 huamidev。国行解锁增强功能由 `@steam8871` 维护。
