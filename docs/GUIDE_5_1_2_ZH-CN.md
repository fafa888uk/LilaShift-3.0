[首页](../README_ZH-CN.md) · [下载 IPA](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.1.2/LilaShift_5.1.2.ipa) · [完整功能手册](FEATURES_ZH-CN.md) · [安装](INSTALL_ZH-CN.md) · [兼容性](COMPATIBILITY_ZH-CN.md) · [常见问题](FAQ_ZH-CN.md) · [Telegram 更新频道](https://t.me/LilaShiftUpdates)

# 紫序 LilaShift 5.1.2 · 总览与教程索引

> 开源 iOS 综合工具箱 · 5.1.2 正式版 · Build 51000003
> 7 大分类 · 45 个工具页面 · 46 项功能预设 · 共 91 项功能目录（目录数量不等于 91 项都已真机验证）。
> [下载 IPA](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.1.2/LilaShift_5.1.2.ipa) · [v5.1.2 发布页](https://github.com/fafa888uk/LilaShift-3.0/releases/tag/v5.1.2) · [Telegram 更新频道](https://t.me/LilaShiftUpdates) · [问题反馈](https://github.com/fafa888uk/LilaShift-3.0/issues)

## 1. 从这里开始

| 你想做什么 | 先看哪篇 |
| --- | --- |
| 第一次安装 IPA | [完整安装教程（13 步）](INSTALL_ZH-CN.md) |
| 安装后不知道从哪上手 | [日常使用指南](USER_GUIDE_ZH-CN.md) |
| 查某个功能能不能用、怎么用 | [完整功能手册（91 项）](FEATURES_ZH-CN.md) |
| 核对机型/系统是否支持 | [兼容性说明](COMPATIBILITY_ZH-CN.md) |
| 改配置前先学备份恢复 | [备份与恢复教程](BACKUP_RESTORE_ZH-CN.md) |
| 遇到问题找答案 | [常见问题](FAQ_ZH-CN.md) → [故障排查](TROUBLESHOOTING_ZH-CN.md) |
| 看本版验证记录与已知问题 | [5.1.2 发布与验证记录](RELEASE_5_1_2.md) |

安装包事实：LilaShift_5.1.2.ipa，10,365,119 字节，arm64，最低 iOS 26.0，SHA-256：`d73a0e53b60db79c3a50d1b347df9df86dbaaded4b6d45bd39b367ccaf285c1f`。

## 2. 专题教程索引

| 专题 | 文档 | 内容 |
| --- | --- | --- |
| DVT 开发者工具 | [DVT_ZH-CN.md](DVT_ZH-CN.md) | 用途、连接状态、开发者授权、配对步骤与状态检查、本地网络权限、配对文件安全、地图测试、异常与重连、结束恢复检查。配对成功已获用户真机确认；地图实际移动、定位恢复、重连未单独验证；Reloc/MFi 旧路线已移除 |
| 创意壁纸工坊 | [WALLPAPER_ZH-CN.md](WALLPAPER_ZH-CN.md) | 壁纸工坊、上滑变身、裸眼 3D 视差、AI 抠图破框、粒子流光、视频海报帧、昼夜双生、试穿预览、已导入管理、X-Ray 透视、Wallet 卡面、锁屏数字键盘主题，逐项导入→预览→调参→导出。静态 PNG / App 内预览 / 系统壁纸 / 系统写入严格区分；Wallet 与键盘仅预览和导出 |
| 网络诊断 | [NETWORK_ZH-CN.md](NETWORK_ZH-CN.md) | 公网 IP、出口检查、ASN/BGP、Ping、路由追踪、QUIC、TLS 证书链、Apple Intelligence 报告解码、故障翻译器、结构化日志、会话日志，逐项运行方法、结果含义、正常与异常、数据来源、限制与导出。不以 IP/ASN/TLS 保证匿名性、住宅属性或账号安全 |
| IPA 安全审计 | [IPA_AUDIT_ZH-CN.md](IPA_AUDIT_ZH-CN.md) | 导入、文件结构、Mach-O、签名与权限、动态库、安全拆包、风险特征、CVE 雷达范围、报告导出。静态分析，不安装不执行，不保证发现全部恶意行为。含 5.1.2 稽核页空白已知问题说明 |
| 设备诊断与监控 | [DIAGNOSTICS_ZH-CN.md](DIAGNOSTICS_ZH-CN.md) | 设备概况、健康评分、故障诊断、Lila Intelligence、能力指纹、SafePatch、依赖分析、修改后验收、屏幕/电池/磁盘/生物识别、实时曲线、内存压力、流量、运行时间。资源类指标仅为紫序自身进程口径 |
| 备份与恢复 | [BACKUP_RESTORE_ZH-CN.md](BACKUP_RESTORE_ZH-CN.md) | 自动/手动备份、双金库、SHA-256 校验、已修改值、修改时间线、精准恢复、Plist 工作区、文件浏览器、配对文件检查、独立恢复入口。配置备份 ≠ 整机备份，恢复原值 ≠ 恢复出厂 |

## 3. 七大分类速览

| 分类 | 目录项数 | 主要用途 | 深入阅读 |
| --- | ---: | --- | --- |
| A 智能增强 | 14 | Apple 智能、Siri、eSIM 能力、组合预设、设备能力指纹 | [功能手册](FEATURES_ZH-CN.md) A 分类 |
| B 定位与设备 | 3 | DVT、配对指引、设备识别 | [DVT 教程](DVT_ZH-CN.md) |
| C 系统管理 | 22 | 系统能力设置、配置记录、自定义预设 | [功能手册](FEATURES_ZH-CN.md) C 分类 |
| D 个性化 | 27 | 壁纸工坊、锁屏、启动图、主题预览、外观 | [壁纸工坊教程](WALLPAPER_ZH-CN.md) |
| E 诊断与监控 | 19 | 设备健康、网络、报告、日志、资源监控 | [诊断教程](DIAGNOSTICS_ZH-CN.md) · [网络教程](NETWORK_ZH-CN.md) |
| F 数据与安全 | 6 | IPA 审计、备份、文件与 Plist、配对文件 | [审计教程](IPA_AUDIT_ZH-CN.md) · [备份教程](BACKUP_RESTORE_ZH-CN.md) |
| G 关于与帮助 | 0（另有 7 个辅助入口） | 兼容性、许可证、更新频道；应用内教程与 FAQ 尚未实现，请使用本仓库文档 | [常见问题](FAQ_ZH-CN.md) |

使用总原则（所有分类通用）：

- 能力标记 ≠ 功能可用：硬件、系统、运营商与 Apple 服务资格缺一不可；
- 配置类操作：先备份 → 看兼容性与差异 → 小步应用 → 重启后验收；
- 只读与创作类工具可独立使用，不依赖设备级读取；
- 读取失败或不支持时停止，不要强行应用。

## 4. 真实验证状态（摘要，2026-12-01）

- 发布提交四项 CI 全部通过，1,183 项测试通过、0 失败、0 跳过（明细见 [发布记录](RELEASE_5_1_2.md)）。
- 用户确认：真机安装成功、eSIM 激活成功、Apple Intelligence 实际可用、所测试配置恢复成功、DVT 真机配对成功。以上均为**用户实测，限当次测试设备与配置**，不代表全机型兼容性认证。
- 已知问题：**IPA 安全稽核页空白**（已定位原因，后续热修处理，5.1.2 未修复）；**滑动卡顿**（已知问题，未修复，根因未经性能工具确认）。
- 未单独验证：DVT 地图实际移动、定位恢复、重新连接；跨机型/跨运营商/各签名方式矩阵；三外观模式全面真机核对。

## 5. 安全与隐私底线

- 只在本人或获授权设备上使用；不要把证书、配对文件、私钥、Apple ID 密码交给任何人；
- 反馈问题只提供脱敏信息，不上传序列号、UDID、IMEI、配对文件或原始报告；
- 任何单项检测（IP、ASN、TLS、IPA 审计）都不构成对第三方的安全保证；
- 涉及设备配置前做整机备份；紫序的配置备份不能替代整机备份。

## 6. 源码依据与反馈

- 功能目录：`LilaShift/FeatureCatalog.swift`；预设目录：`LilaShift/PresetCatalog.swift`；七大分类：`LilaShift/FeatureCategoryGroup.swift`；能力定义：`LilaShift/Capabilities.swift`（均以仓库实际文件为准）。
- 反馈：[GitHub Issues](https://github.com/fafa888uk/LilaShift-3.0/issues)，请写明版本、Build、设备型号、系统版本、复现步骤与脱敏日志。
- 更新公告：[Telegram 官方更新频道](https://t.me/LilaShiftUpdates)。

[首页](../README_ZH-CN.md) · [下载 IPA](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.1.2/LilaShift_5.1.2.ipa) · [完整功能手册](FEATURES_ZH-CN.md) · [安装](INSTALL_ZH-CN.md) · [兼容性](COMPATIBILITY_ZH-CN.md) · [常见问题](FAQ_ZH-CN.md) · [Telegram 更新频道](https://t.me/LilaShiftUpdates)
