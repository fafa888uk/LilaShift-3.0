# 紫序 Aurora 5.5.0 候选与验收记录

历史候选版本 · [5.5.0 工程记录](engineering/5.5.0/README.md) · [文档目录](README.md)

目标是从 5.4「紫序 Aurora」原位更新。候选为 **5.5.0 / 55000004**，接续 [PR #44](https://github.com/fafa888uk/LilaShift-3.0/pull/44) 的源码 `123ced4134419ad2755035e214f15bc30b7987d7`，并通过 [PR #45](https://github.com/fafa888uk/LilaShift-3.0/pull/45) 独立送审。#44 基于 #43 的 `8335907`，#43 基于集成分支 `7233699`，主分支为 `8762b8d`。接手核查时这些分支尚未合并。旁支 1b26e91 的身份改动逐项对照，Muse 两个独有提交为交接文档。55000004 高于公开发布的 RC1 55000001、在途 55000002 及已停用的内部构建 55000003，私有分发记录仍待核对。既有发布记录和附件保持不变。

| 公开基线 | 5.4 Aurora 独立版 | 5.5 RC1 |
| --- | --- | --- |
| 构建来源 | `cf4a929b5a4e222cf485c131a8da52027f5d6f86` | `52ac523b852d85a860aca80a67e5d234c423ba53` |
| 版本 / Build | 5.4.0 / 54000001 | 5.5.0 / 55000001 |
| 主应用 | `com.fafa.lilashift.aurora` | `com.huami.gestultx` |
| 嵌入扩展 | Aurora ShareExtension | 原版 ShareExtension |
| SHA-256 | `802ace37333d94273c45cc7a488a7d1f2c91f36bb56e031ea8ea6787fff2060c` | `6248d11a97280c4303230a4cd9e2b2408bcf6a3c80d43b1aff4ce77630fa5fea` |

[5.4 发布记录](https://github.com/fafa888uk/LilaShift-3.0/releases/tag/v5.4.0) · [RC1 发布和构建清单](https://github.com/fafa888uk/LilaShift-3.0/releases/tag/5.5.0-rc.1)

## 5.4 Aurora → 5.5 Aurora

| 功能 | 候选实现及验收边界 |
| --- | --- |
| 主界面与品牌 | Aurora 五 Tab 为唯一入口。桌面、首页、我的、关于和 OTA 统一使用「紫序 Aurora」与现有品牌标记。保留原图标资源、主题和语言设置，版本与 Build 从包读取。上游署名和许可证在独立开源页。 |
| 设备概览与指纹 | 首页分别显示营销型号、硬件标识符和二进制 CPU 架构。诊断与可信已保存指纹保留。实时受保护数据取决于可用权限。 |
| MG 控制、暂存与应用 | 可在 App 工作区处理导入配置并暂存。5.4 依赖受保护访问的直接系统读取、应用、重启及部分跨 App 功能，在候选的沙盒交付目标中不可用。 `GXRestrictedAccess.m` 只开放自身普通容器和签名实际可访问的 App Group。 `verify-product-target.py` 检查构建目标以及二进制隔离。 |
| 原配置备份与设备还原 | 按来源和现有认证规则先校验预览。支持恢复工作区副本，保留原字节、写后读回及失败回滚。将配置实际写回设备受系统权限限制，真实旧件恢复、设备写回分别记录。 |
| 网络资料备份 | 保留 5.4 的 v1 导入、AES-GCM 及磁盘库 `Application Support/NetworkHub/library.v1`。新导出为 v2。原钥匙串服务找不到密钥时保留原密文并提示。格式校验、预览、范围限制、安全副本、写后解密和回滚沿用既有整改。用户导出的恢复密钥与容器用的钥匙串密钥用途不同。 |
| 网络导航与探测 | 五 Tab 中使用一个网络导航栈，并保留网络模型。后台开启保护时取消探针、收回子路径，前台再认证。子页返回网络根。测试依然覆盖 50 轮切换及探针运行中换页。导航、HTTPS 结果、系统 VPN/分流各自取证。 |
| 网络订阅与隧道 | 保留节点、订阅和自定义分流数据。完整授权归档嵌入 Packet Tunnel，待重签方案只嵌入分享扩展，支持 App 内网络工具，系统级代理不可用。5.4 公开 Aurora IPA 同样只嵌入分享扩展。 |
| DVT 配对及定位 | 恢复旧 Aurora 配对钥匙串服务与本地 VPN 回调 scheme。原配对、开发者定位、退出和重连需在同一设备实测。约一分钟复位单独记录前后台、锁屏、连接中断与会话恢复。 |
| 共享、图库、收藏与最近使用 | 恢复 Aurora 分享扩展标识、壁纸 UTI、共享容器定位和 `lilashiftaurora` scheme。Documents、用户设置键、图库、收藏、最近使用和现有备份标识沿用原存储约定。 |
| OTA | 5.4 Aurora 的 `/ota-aurora/channels/stable.json` 返回 404。5.5 Aurora 使用独立的 `/ota/aurora/channels/<channel>.json`，只接受带签名身份的 schema 2，验证 IPA 大小、SHA-256、主 Bundle ID、版本和 Build，再次校验同一份文件后交给安装器。原版 `/ota/channels/stable.json` 仍服务 5.3.0。 |

## 应用身份与原位安装

工程主应用 `com.fafa.lilashift.aurora`，分享扩展 `com.fafa.lilashift.aurora.ShareExtension`，Packet Tunnel 目标 `com.fafa.lilashift.aurora.PacketTunnel`，主应用和分享扩展的 App Group 为 `group.com.fafa.lilashift.aurora`。Packet Tunnel 沿用旧源码的独立 entitlement。钥匙串默认访问组交由签名身份决定。网络资料 service 继续取实际 bundle ID，加 `.network-hub`。配对和设备凭证 service 恢复到 5.4 Aurora 的字面值。账号名、文件名和加密上下文保持一致。

1. 在旧 App 中导出可恢复的资料和旧备份，保存签名工具为该安装使用的实际签名记录。
2. 用同一授权方式准备新实签包，再对主应用和旧包已嵌入的扩展核查 Bundle ID、application-identifier、App ID Prefix、Team ID、App Groups、默认及显式 Keychain Access Groups、配置文件和签名有效性。证书轮换可以沿用旧应用身份。对已实签的分享版执行 `python3 scripts/verify-network-hub-signing.py --share-only --upgrade-from <旧App> <新App>`，完整版本去掉 `--share-only`。使用源码身份归档核查时可加 `--aurora`。
3. 在保留旧 5.4 的设备中执行更新，确认只有旧 Aurora 实例升级。若设备上还有 RC1，保留它的私有数据和安装状态。失败时保留系统安装错误。
4. 检查设置、收藏、最近使用、图库、备份清单、节点、订阅、分流、配对、认证状态，实际打开并解密一份升级前的网络资料。真实网络备份和真实配置备份分别使用只读预览及确认后的恢复路径。

## 回归与限制

- [PR #44 的 Xcode 27.2 证据](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/47190245898)记录 1299 项 XCTest、两类合成备份、五页 50 轮 250 次点击和明暗截图。该提交的 Intel 兼容任务达到时限；旧记录指向「我的」页面查询。当前候选收窄了该页的 UI 查询并重试 iOS 26。已取回原始 xcresult。切换后 XCTest 等待应用空闲 60 秒并超时，随后远程查询多次达到 30 秒上限。
- 签名凭证和旧实签基线未取得。公开 Aurora IPA 主应用和分享扩展均为 ad-hoc，内嵌签名都声明 Aurora App Group，未带 Team ID、application-identifier、钥匙串组或配置文件。它仅用来核对原始包结构。签名归档继续要求通过对应签名和配置文件核查。待重签包若通过构建，仅作该身份的候选交付。真机覆盖、两类真实旧文件、系统配置还原、系统代理和 DVT 定位持久性各有独立验收要求。
- [候选分支的构建与测试](https://github.com/fafa888uk/LilaShift-3.0/actions?query=branch%3Acodex%2F5.5.0-aurora-55000003)，按源码 SHA 对照。每份 IPA 记录 CI、版本、Build、身份、签名种类、扩展、大小及 SHA-256。用户重签后的文件另行核对散列。

## OTA 发版边界

首次升级使用同一身份的候选 IPA 手动覆盖安装。原版发布工作流拒绝将 Aurora 产物放进原版通道。通过真机升级门禁后，由现有签名渠道生成 `ota/aurora/channels/<channel>.json`，使用 schema 2，包含签名字段 `bundleIdentifier: com.fafa.lilashift.aurora`，并将实际发布文件、版本、Build、大小和 SHA-256 写入同一清单。规范化规则沿用 Ed25519 现有协议，schema 2 的身份字段参与排序签名。沿用可信根、密钥轮换及撤销列表。候选阶段保持 Aurora Stable 未上线，5.4 客户端仍不得从原版通道获得跨身份更新。

## 首页视觉基准

构建 55000004 的四个首页基准从 Xcode 27.2 实际 SwiftUI 运行截取，分别覆盖普通、未读取、窄屏和无障碍大字号。逐张核对了新品牌标记、版本、设备型号、硬件标识及 CPU 架构。旧图保留于 Git 历史，图片断言精度和比较算法保持原有设定。更新这些测试资源后，候选仍使用 55000004，并对最终提交重新构建和测试。[旧参考与实际截图 · 构建记录](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/47280157863)（原附件编号 `15816946324`）

## 已发布候选的验收证据

[候选发布 5.5.0-aurora-rc.3](https://github.com/fafa888uk/LilaShift-3.0/releases/tag/5.5.0-aurora-rc.3) 有一份待重签 IPA。它从 `8d9a583a0eea72134e9bb9a3c06a37eb94184353` 构建，Build 为 `55000004`。文件 `LilaShift_Aurora_5.5.0_55000004_resign.ipa` 大小 13,993,321 字节，SHA-256 为 `e1effea2ee840b3d2cb75c7cc708c0a57a012d68f35035c2f4e2c5e675fb0360`。从公开发布地址重新下载后，核对了相同散列、版本、主应用、分享扩展、URL scheme 和实际签名声明。[设备构建](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/47283973358) · [发布附件回传](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/47284962069)

| 验证 | 同一应用源码的结果 |
| --- | --- |
| Xcode 27.2 | 1,301 项 XCTest、4 项浅色 UI 用例、1 项深色截图用例通过。五 Tab 实际点击 250 次。已核对五页的十张实际导出截图。截图运行的是带隧道扩展的模拟器目标，交付包只包含分享扩展。[XCTest 与截图 · 构建记录](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/47283973397)（原附件编号 `15819983215`） |
| iOS 26.5 ARM | 79 项 XCTest、4 项 UI 测试通过，含五 Tab 250 次点击、前后台、五页截图及探针中切页返回。复跑工作流显式检出并验证了上述完整应用 SHA。[ARM 日志与 xcresult](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/47284270251) |
| iOS 26.5 Intel | 首轮 79 项 XCTest 通过，UI 可访问性查询和终止进程出现超时。不同运行卡在不同 Tab。改用新的模拟器实例后，同一 SHA 通过 79 项 XCTest 和 4 项 UI 测试。五 Tab 50 轮耗时 2,333.731 秒。[Intel 复跑与 xcresult · 构建记录](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/47290872747)（原附件编号 `15823707627`） [首轮 Intel 日志](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/47283973397/job/144878366989) |
| 合成备份及 OTA | Xcode 27.2 的工作区 plist 12/12、加密网络平台 9/9。包括旧格式、重复导入、截断、取消、读回和回滚，以及 OTA 清单身份签名和文件身份／版本／Build／散列校验。仓库 61 项测试、网络核心 56 项测试通过。[自动化日志](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/47283973397/job/144878367364) |

覆盖升级、留存旧钥匙串与原数据、真实网络备份和真实配置备份仍需设备验证。页面切换中的 HTTPS 探针启动与回返已有模拟器证据，端点的实际可达性、系统级代理与 DVT 约一分钟复位分别待真机核对。未取得原设备 5.4 Aurora 的运行截图，视觉证据是本候选的实际运行与 Git 中原有参考的对照。原版 Stable 继续服务原身份 5.3.0，Aurora Stable 尚未上线。
