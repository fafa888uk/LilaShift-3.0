[首页](../README_ZH-CN.md) · [下载 IPA](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.1.2/LilaShift_5.1.2.ipa) · [完整功能手册](FEATURES_ZH-CN.md) · [安装](INSTALL_ZH-CN.md) · [兼容性](COMPATIBILITY_ZH-CN.md) · [常见问题](FAQ_ZH-CN.md) · [Telegram 更新频道](https://t.me/LilaShiftUpdates)

# LilaShift 5.1.2 · 发布与验证记录

> **状态：正式版（GitHub Latest）。** 本页是 5.1.2 的现行发布记录；文末「历史候选阶段记录」为发布前材料，已明确标注为历史，不代表现行状态。

- 正式发布页：[Release v5.1.2](https://github.com/fafa888uk/LilaShift-3.0/releases/tag/v5.1.2)
- IPA 下载：[LilaShift_5.1.2.ipa](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.1.2/LilaShift_5.1.2.ipa)
- 完整指南：[GUIDE_5_1_2_ZH-CN.md](GUIDE_5_1_2_ZH-CN.md) · [91 项功能手册](FEATURES_ZH-CN.md) · [安装教程](INSTALL_ZH-CN.md)
- 更新频道：[Telegram @LilaShiftUpdates](https://t.me/LilaShiftUpdates)

## 1. 版本事实

| 项目 | 值 |
| --- | --- |
| 版本 | 5.1.2 |
| Build | 51000003 |
| 发布源码提交 | `f4a9638f4cb728c62f2be3c017ffd8f3c0435af4`（以既有发布记录为准） |
| IPA 大小 | 10,365,119 字节 |
| 架构 / 最低系统 | arm64 / iOS 26.0 |
| 签名形态 | ad-hoc（非 App Store 分发，安装需自备合法签名，见安装教程） |
| SHA-256 | `d73a0e53b60db79c3a50d1b347df9df86dbaaded4b6d45bd39b367ccaf285c1f` |
| GitHub 状态 | **Latest 正式版**（不是预发布，不再以 4.2.0 或 5.1.1 临时构建附件作为现行下载推荐） |

## 2. 本版内容概览

- 七大功能分类（A 智能增强 14 / B 定位与设备 3 / C 系统管理 22 / D 个性化 27 / E 诊断与监控 19 / F 数据与安全 6 / G 关于与帮助另有 7 个辅助入口），共 91 项功能目录（46 项预设 + 45 个工具页面）。
- Liquid Glass 界面与统一卡片布局、窄屏与大字号适配（以发布说明与源码为准）。
- DVT 开发者定位测试为现行路线；**Reloc / 自备 MFi 证书路线已移除**。
- 钱包卡面与密码键盘主题仅预览/导出；创作工坊主要输出静态图片；资源监控仅统计紫序本应用进程。

## 3. 已确认的测试与验证记录

| 项目 | 结果 |
| --- | --- |
| Swift 单元测试（Run Swift Tests） | ✅ 通过 — 1,183 项通过、0 失败、0 跳过（[运行记录](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/46650165683)，编号以既有记录为准） |
| CI 源码构建（Build LilaShift IPA） | ✅ 通过（[运行记录](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/46650165658)） |
| 许可证 / 署名检查（Check Licenses） | ✅ 通过（[运行记录](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/46650165654)） |
| 代码规范（SwiftLint） | ✅ 通过 — 4 条非严重警告（[运行记录](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/46650165408)） |
| 真机安装 | ✅ 用户确认成功（2026-12-01，限测试设备） |
| eSIM 激活 | ✅ 用户确认成功（2026-12-01，限测试设备与运营商条件） |
| Apple Intelligence 实际可用 | ✅ 用户确认（2026-12-01，限测试设备与服务资格） |
| 所测试配置恢复 | ✅ 用户确认成功（2026-12-01，限所测试配置） |
| DVT 真机配对 | ✅ 用户确认成功（2026-12-01） |
| IPA 独立下载校验 | ✅ 既有记录：通过公开链接下载并核对 ZIP、Info.plist、构建清单与 .sha256 一致（版本 5.1.2 / Build 51000003 / arm64 / 最低 iOS 26.0 / ad-hoc） |

说明：真机类结果均为**用户实测报告**，限当次设备与配置，不代表独立复现或全机型兼容性认证；CI 结果对应发布提交，换提交即需重跑，不得挪用。

## 4. 已知问题（如实记录）

### 4.1 IPA 安全稽核页空白

- 现象：真机上从首页诊断区进入 IPA 安全稽核页时整页空白；其他页面显示正常（用户已确认）。
- 原因（已定位）：该页是诊断区唯一以 `List` 为根视图的页面，被宿主页面嵌在 `ScrollView` 中，导致 List 高度塌陷为零；自动化测试只单独渲染该页，未覆盖其 ScrollView 宿主场景。
- 状态：**已定位，将在后续热修版本中处理；5.1.2 未修复。** 用户指引见 [IPA 审计教程](IPA_AUDIT_ZH-CN.md)。

### 4.2 滑动卡顿

- 现象：真机上滑动列表/页面时出现卡顿、掉帧；点击与页面切换正常（用户反馈）。
- 状态：**已知问题，未修复**；怀疑方向（逐帧玻璃合成成本等）未经 Instruments 等性能工具实测确认，本文不把未测结论写成根因。
- 用户指引：记录复现页面与操作并反馈脱敏日志，见 [故障排查](TROUBLESHOOTING_ZH-CN.md)。

## 5. 尚未验证（不得宣传为已通过）

- DVT 地图实际移动、定位恢复与重新连接；
- Bonjour 发现的独立验证（与配对成功分开记录）；
- 跨机型、跨运营商、不同 Apple 服务环境下的 eSIM / Apple Intelligence 表现；
- 各签名工具（AltStore / SideStore / Sideloadly / Xcode / LiveContainer）的逐一安装实测；
- 浅色 / 深色 / 跟随系统三模式的全面真机核对；
- 真机性能数据（帧率、功耗）。

## 6. 历史候选阶段记录（历史，仅供追溯）

> 以下内容写于 5.1.2 正式发布**之前**的候选验证阶段，其中「尚未发布、真机未验证」等表述是**当时的状态**，已被第 1–3 节的现行记录取代。保留原文是为构建来源追溯，不得引用为现行状态。

### LilaShift 5.1.2 candidate verification（历史）

- Marketing version: `5.1.2`; build: `51000003`.
- Candidate source follows the Muse 5.1.2 work. A workflow run only counts when its `head_sha` matches the commit under review.
- The five DashboardV3 images must be reviewed from the recording artifact before being committed. Then rerun ordinary tests, with recording disabled.
- The final `main` revision must pass Swift Tests, Build IPA, Check Licenses and SwiftLint. Do not reuse results from different revisions.
- No public 5.1.2 IPA or Release is implied by this document. Do not replace the published download entry with an unverified link.
- Real-device installation, Bonjour discovery and DVT pairing, map movement, and light, dark and system appearances are unverified. Performance on hardware has not been measured.

### 历史真机待验证清单（历史）

在 iOS 27.0.1 真机上用有效开发者签名安装后，检查启动、Bonjour 发现、配对与重新连接、地图蓝点、三种主题、滚动、导航，以及网络异常后的恢复。模拟器通过不等同于真机通过。

> 历史记录结束。现行状态以本页第 1–5 节为准；其中第 5 节列出的项目（地图移动、重连、三模式、性能等）至今仍属未验证，与历史清单的对应项一致。

## 相关文档

- [总览与教程索引](GUIDE_5_1_2_ZH-CN.md) · [完整功能手册](FEATURES_ZH-CN.md) · [安装教程](INSTALL_ZH-CN.md) · [兼容性](COMPATIBILITY_ZH-CN.md) · [常见问题](FAQ_ZH-CN.md)

[首页](../README_ZH-CN.md) · [下载 IPA](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.1.2/LilaShift_5.1.2.ipa) · [完整功能手册](FEATURES_ZH-CN.md) · [安装](INSTALL_ZH-CN.md) · [兼容性](COMPATIBILITY_ZH-CN.md) · [常见问题](FAQ_ZH-CN.md) · [Telegram 更新频道](https://t.me/LilaShiftUpdates)
