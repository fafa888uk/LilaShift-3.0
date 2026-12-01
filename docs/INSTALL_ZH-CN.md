# 紫序 5.1.2 安装与更新教程

[首页](../README_ZH-CN.md) · [下载](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.1.2/LilaShift_5.1.2.ipa) · [完整功能手册](FEATURES_ZH-CN.md) · [安装](INSTALL_ZH-CN.md) · [兼容性](COMPATIBILITY_ZH-CN.md) · [常见问题](FAQ_ZH-CN.md) · [更新频道](https://t.me/LilaShiftUpdates)

## 1. 获取安装包

打开 [GitHub 正式发布页](https://github.com/fafa888uk/LilaShift-3.0/releases/tag/v5.1.2)，选择 LilaShift_5.1.2.ipa，不是 Source code.zip。文件 10,365,119 字节，构建 51000003，arm64，最低 iOS 26.0。下载校验文件 [SHA-256](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.1.2/LilaShift_5.1.2.ipa.sha256)。校验值：`d73a0e53b60db79c3a50d1b347df9df86dbaaded4b6d45bd39b367ccaf285c1f`。

Windows PowerShell 可用 `Get-FileHash .\LilaShift_5.1.2.ipa -Algorithm SHA256`；macOS 可用 `shasum -a 256 LilaShift_5.1.2.ipa`，核对输出。不同摘要停止安装。

## 2. 选择安装方式

发布 IPA 为 ad-hoc 签名，不等于 App Store 可直接安装。使用自己合法的签名凭据；主应用与分享扩展需要相同且获授权的 App Group。具体重签后权限取决于签名工具与描述文件。

| 方法 | 操作概览 | 注意 |
| --- | --- | --- |
| AltStore / SideStore | 使用官方安装指南设置工具，导入 IPA，按提示签名并刷新 | 个人账号有效期与 App Group 授权有限制；不保证设备级功能 |
| Sideloadly / Xcode | 在自己的电脑连接已授权设备，用有效签名安装 | 保留分享扩展，核对权限及设备信任提示 |
| LiveContainer | 参照 [上游文档](https://github.com/khanhduytran0/LiveContainer) 导入 IPA | 容器兼容性、分享扩展及 DVT 需独立验收 |

不要把 Apple ID 密码、证书或设备配对文件交给陌生人。不要安装来源不明的描述文件。

## 3. 第一次打开

1. 确认显示版本 5.1.2、构建 51000003。
2. 查看设备概况、兼容性，必要时允许本地网络等功能所需权限。
3. 先体验网络检测、壁纸、IPA 审计、本地 plist 等工具；设备配置变更前整机备份。
4. 使用[逐项手册](FEATURES_ZH-CN.md)理解所选功能，遇到未知或不支持时停止。

## 4. 升级或重装

先导出配置备份和自己的创作文件，确认签名及 App Group 配置一致；下载新包并校验。升级后核对版本、读取状态、已有配置和功能。不要把覆盖安装视为备份；如果签名不兼容可能需要重装。用户确认本次 IPA 安装成功，但并非每一种安装方式都已真机验证。

## 5. 常见安装异常

安装失败时核对系统版本、签名、描述文件、权限、设备存储和 SHA-256。证书过期则按官方工具方法刷新。仍失败请查看[故障排查](TROUBLESHOOTING_ZH-CN.md)，不要反复删除应用而丢失备份。

[查看原 3.0 历史文档](https://github.com/fafa888uk/LilaShift-3.0/blob/f4a9638f4cb728c62f2be3c017ffd8f3c0435af4/docs/INSTALL_ZH-CN.md)（仅供历史参考，不代表现行版本）。
