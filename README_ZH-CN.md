# 紫序入门 · 选包、安装与恢复

[项目首页](README.md) · [文档目录](docs/README.md) · [真机演示](https://fafa888.uk/experience/) · [English](README_EN.md) · [日本語](README_JA.md)

## 该下载哪一个包？

用个人 Apple 账户签名时选 **Free**。检查设备、制作壁纸、查看 IPA 信息都不需要内置 VPN。需要内置 VPN 隧道时，先确认签名支持 `packet-tunnel`，再选 **Full**。

同一版本可能有多个构建。以 [5.8.0](https://github.com/fafa888uk/LilaShift-3.0/releases/tag/v5.8.0) 为例，`LilaShift_Full_5.8.0_58000060_unsigned.ipa` 中的 `Full` 是包型，`58000060` 是构建号。该构建仅有 Full 包，发布时尚未完成真机验证。需要 Free 的用户请按发布说明选择对应的构建，别只看版本号。

## 安装前的三件事

1. **查系统。** 在「设置 → 通用 → 关于本机」确认系统版本。5.8 系列最低要求为 iOS / iPadOS 26.0。系统配置类功能主要适用于 27.0–27.2.1；27.3 正式版不支持 MobileGestalt 核心配置的新写入。[查兼容性](https://fafa888.uk/compatibility/)
2. **核对原包。** 从 [官网](https://fafa888.uk/downloads/) 或 [GitHub Releases](https://github.com/fafa888uk/LilaShift-3.0/releases/latest) 下载，签名前按完整文件名比对发布附件标注的 SHA-256。重签后的文件摘要会改变。原包摘要不一致时先停止安装。
3. **按包型签名。** 核对发布页注明的包型与签名要求。按 [安装指南](https://fafa888.uk/help/) 选择电脑或手机上的签名方式，检查主应用、分享扩展及所需权限是否匹配。

## 初次使用

从首页的设备卡片看系统和可用空间。在「工具」里搜索功能，也可以直接从下面几个例子开始。

- **做一张壁纸**：在 [壁纸工坊](https://fafa888.uk/features/53/) 组合背景和前景，导出 PNG，再到系统里设为壁纸。
- **检查 IPA**：在 [IPA 检查](https://fafa888.uk/features/85/) 中选择文件，查看名称、版本、扩展与签名。静态检查不运行应用，也不等于完整的安全评估。
- **排查网络**：先看 [网络环境](https://fafa888.uk/features/75/)，再用 [端点检查](https://fafa888.uk/features/78/) 对比各阶段的连接结果。

## 改动前先留一份备份

在电脑或 iCloud 上做好整机备份，再到「我的 → 配置备份」核对设备、时间和校验结果。需要调整图标或桌面时，另存 [个性化配置](https://fafa888.uk/features/121/) 和 [桌面布局](https://fafa888.uk/features/98/)。

想撤回某一项时，先看「已修改的值」，按 [恢复记录](https://fafa888.uk/features/87/) 选择范围。导入备份和实际恢复是两步。备份与设备不符、校验失败或预览结果不符合预期时，请先停下。

## 常见问题

**能安装，为什么有些项目还是不可用？**<br>安装、系统配置写入和服务开通是三个条件。以 eSIM 为例，还需要硬件支持和运营商开通。系统升级后，旧配置也可能被重置。

**看到官网和仓库版本不一样，该看哪个？**<br>下载看 [最新发布](https://github.com/fafa888uk/LilaShift-3.0/releases/latest)，核对包型和构建号。仓库名沿用 `LilaShift-3.0`，默认分支的工程版本只代表该分支。教程和录屏标注的是拍摄或编写时使用的构建。

**遇到问题要发什么？**<br>请提供设备型号、系统版本、紫序版本与构建号、包型和复现步骤。遮住序列号、UDID、账号和订阅地址；不要上传证书、配对文件或完整日志。[反馈与隐私说明](COMMUNITY.md)

[功能中心](https://fafa888.uk/guide/) · [版本记录](https://github.com/fafa888uk/LilaShift-3.0/releases) · [项目来源与许可](THIRD_PARTY_NOTICES.md) · [GPL v3](LICENSE)
