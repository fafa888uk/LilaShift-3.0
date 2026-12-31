# 本地化治理：出口分类、覆盖清单与收敛记录

_第一批（任务 20261210-1542）：`AL(...)` → `L(...)` 等价收敛 + 全目录覆盖盘点。基线 integration `a213765`。本批不迁移任何键、不改任何目录与译文，键集合前后 diff 为零。_

## 出口分类（治理口径）

| 出口 | 定义位置 | 目标表 | 定位 |
| --- | --- | --- | --- |
| `L()` | `LilaShift/Localization.swift` | Localizable（主目录） | 全 App 用户文案的唯一目标出口，新增文案一律走它 |
| `AL()` | `LilaShift/LilaShiftDesignSystem.swift` | Aurora | 存量出口：其键只存在于 Aurora 表的不得直接改调用点（会丢译文），须先走键迁移批次 |
| `DVTStrings` | `LilaShift/DVTPort/Core/DVTStrings.swift` | 经 `L()` 解析的 `dvt.*` 键 | 引擎键契约，不是文案出口：引擎内零用户文案，键名由该文件固定，只盘点不收敛 |

## 治理规则

1. 新增用户文案只走 `L()`；新键先写入 `localization/` 源表，再用 `scripts/generate_localization.py` 生成目录，不得手改 `.xcstrings` 生成产物。
2. 不再新增第四套出口；模块小目录（Aurora / NetworkHub / W 系列）的新键同样先入源表流程。
3. 键在目录之间的迁移必须走源表 + 生成脚本 + 一致性测试（D-33/D-34/D-35 教训），并做迁移前后键集合 diff（零丢失、零改名、零译文改动）。
4. 模块目录语言覆盖以本文清单为登记口径；缺口只登记不补译，缺失语言继续走现有 fallback（回退源语言），不引入空白文案。

## 模块目录语言覆盖清单（基线实测）

目标语言集合（与主目录对齐）：en / es / fa / ja / ko / ru / vi / zh-Hans / zh-Hant-HK / zh-Hant-TW，共 10 种。

| 目录 | 键数 | 实际语言 | 缺口 |
| --- | --- | --- | --- |
| Localizable.xcstrings（主目录） | 2488 | 10（全量） | — |
| InfoPlist.xcstrings | 1 | 10（全量） | — |
| Aurora.xcstrings | 457 | en / zh-Hans / zh-Hant / zh-Hant-HK / zh-Hant-TW（11 键另有 es / fa / ja / ko / ru / vi） | 缺 es / fa / ja / ko / ru / vi 全量，走英文源文案 |
| NetworkHub.xcstrings | 317 | en / zh-Hans / zh-Hant / zh-Hant-HK / zh-Hant-TW | 同上 |
| W7Report.xcstrings | 13 | en / zh-Hans / zh-Hant / zh-Hant-HK / zh-Hant-TW | 同上 |
| W8Monitoring.xcstrings | 20 | en / zh-Hans / zh-Hant / zh-Hant-HK / zh-Hant-TW | 同上 |
| W9Studio.xcstrings | 15 | en / zh-Hans / zh-Hant / zh-Hant-HK / zh-Hant-TW | 同上 |
| W11Appearance.xcstrings | 5 | en / zh-Hans / zh-Hant / zh-Hant-HK / zh-Hant-TW | 同上 |

2026-12-14（5.7.0 本地化修复）：模块目录补齐 en 与 zh-Hant-HK / zh-Hant-TW（值同 zh-Hant，未改既有译文；Aurora 20 条繁体混入简体字已修正）。解析统一走 `SharedLocalization` 按表遍历候选 `.lproj`（zh-Hant → TW → HK → 通用 zh-Hant → en），不再把全部表钉在一个 bundle——钉死正是繁体设备上 Aurora/NetworkHub 文案回退英文的根因。手动语言选择存 UserDefaults（重启保持）并镜像到 App Group 供分享扩展跟随；根视图 `.id(appLanguage)` 重建整界面，注册表/目录缓存按语言键控。防回归测试见 `tests/LocalizationTests.py` 新增 5 项。

2026-12-17（5.7.0 首页重排）：Aurora 表删除 4 条无代码引用的退役键（旧入口名「eSIM 与地区」「网络检测」「节点管理」残留及 5.2.0「开发中」过期文案），附录清单同步移除；品牌标语定版「让你的 iPhone，拥有更多可能。」（繁/英同步）。主目录虚拟定位副标题定版「自由选择位置，模拟移动路线」，新增「Explore more practical features」键（10 语言齐全，走生成器）。

源表：`localization/` 下 8 个语言 JSON（es / fa / ja / ko / ru / vi / zh-Hant-HK / zh-Hant-TW）。

## 第一批收敛结果

基线计数：`AL(` 字面量调用点 296 处 / 234 个不同键 / 24 个文件；`L(` 字面量调用点 2879 处。

已收敛（等价核对通过，5 处调用点）：

| 键 | 调用点 | 等价依据 |
| --- | --- | --- |
| `Skip` | BrandSplashView.swift ×1 | 两表 en/zh-Hans 值完全一致（跳过），主目录为超集（多 8 种语言译文，只增覆盖不改既有渲染） |
| `All Categories` | LilaShiftHomeView.swift ×1 | 同上（全部分类） |
| `Not Available` | LilaShiftRootView.swift ×2、LilaShiftClassicPageHost.swift ×1 | 第一批时两表均无此键；2026-12-12 已按源表流程补入主目录（10 语言），修复 portable 本地化阻塞 |

保留未收敛（231 个键），分两类：

**A. 仅存在于 Aurora 表（208 个键）**：改调用点会使 zh-Hans/zh-Hant 译文丢失并回退英文，属于键迁移而非调用点替换，留待第二批走源表 + 生成脚本流程。键清单见文末附录。

**B. 两表都有但不等价（23 个键）**：Aurora 表有 zh-Hant 译文而主目录只有 zh-Hant-HK / zh-Hant-TW 拆分值，直接收敛会改变 zh-Hant 渲染；其中 4 个键（`Unavailable`、`Network`、`Quick Actions`、`Update Available`）连 zh-Hans 值都不同（如 `Network`：Aurora 为「网络」、主目录为「发卡网络」，语境不同），收敛等于改文案，禁止在本批处理。清单：

- `Available`
- `Backups`
- `Battery`
- `Cancel`
- `Checking…`
- `Dark`
- `Details`
- `Device Overview`
- `Enabled`
- `Failed`
- `Favorites`
- `GitHub Repository`
- `High Risk`
- `Light`
- `MG Control`
- `Network`（zh-Hans 值亦不同）
- `Quick Actions`（zh-Hans 值亦不同）
- `Recent`
- `System Version`
- `Telegram Updates Channel`
- `Tools`
- `Unavailable`（zh-Hans 值亦不同）
- `Update Available`（zh-Hans 值亦不同）

## 后续批次建议

1. 第二批：A 类 208 键经源表 + 生成脚本迁入主目录（含 zh-Hant 拆分 HK/TW 的取值裁决），迁移后统一改调用点并删除 Aurora 表对应键，全程键集合 diff 守恒。
2. 第三批：NetworkHub 表按同一流程评估迁移；W 系列小目录维持 fallback 登记制，暂不迁移。

## 附录：A 类键清单（仅 Aurora 表，208 个）

```
A different copy uses this backup identifier. Neither copy was replaced. | A file could not be read or written. | A previous write could not be verified. Keep the backup and review the device file before applying changes.
About Aurora | Add to Favorites | Added to Favorites
Address Copied | All Rights Reserved | Anonymous Statistics
Anonymous statistics are off by default. If enabled, only anonymous version counts are sent, without device identifiers or personal data. | Appearance & Mode | Architecture
Aurora Gradient | Backed up before every change | Backup Email
Backup Status | Backup digest verified. | Beta
Browse and edit MobileGestalt keys. | Build Number | Business Email
Cellular | Channel and Preferences | Check Automatically
Check for Updates | Check for updates, read changelogs and manage OTA resources. | Choose a configuration backup file
Clear Search | Community | Configuration fields
Contact the Author | Copy Address | Could not complete the local configuration copy operation.
Create, verify and restore configuration backups. | Current Version | Custom Accent
Custom Accent Color | Data & Updates | Data Source
Device Model | Device OS | Device Outside Current Rollout
Do not attach recovery keys, subscription URLs, device identifiers or backup files to public reports. | Download Complete | Download Only on Wi-Fi
Download Update | Download paused until Wi-Fi is available. | Downloaded File
Edits stay in the local plist. Export it to keep a copy. | Estimated Time Remaining | Ethernet
Every change is backed up first and can be restored in one tap. Everything happens on your device. | Featured | Follow System
Free | HTTPS and TLS trust | HTTPS exit observations, not route hops
Hardware ID | Help Center | Home
Home Screen icon and name changes are unavailable. Save a draft to keep your preview. | Ignore This Version | Ignored Version
Import subscription links and manage nodes inside the Network Hub. | Important Update Required | In Development
Incompatible | Install a newer iOS version before checking again. | Installation Requirements
Installed Version | Last Cache Read Error | Last Checked
Last Successful Cache Read | Latest Version | Launch images, sounds, icons, and appearance
Lavender | Legal & Licenses | Live MobileGestalt reads depend on the actual system build and authorized file access. Availability is verified on the device.
Live System Cache | Live System Cache Read | Live capability queries, reading a plist, and writing the system cache have separate access requirements.
Local Plist | Local configuration copy | Low Risk
Mail could not be opened on this device. | Medium Risk | Minimum OS
MobileGestalt could not be read. You can import a MobileGestalt plist from Files. | MobileGestalt reading was interrupted. | Needs Pairing
Needs Verification | Network Hub | Network Tools Catalog
Network library backups do not contain the device Keychain or restore system network settings. | Never Checked
Nightly | No Release Notes | No Results
No Successful Cache Read | No Version History | No digest or export proof is recorded. Only continue if you trust the file.
No feature matches your search. | No update has been published to this Aurora channel. | Node Subscriptions
Not Checked | Not Enabled | OLED Pure Black
Official Website | Open Feature | Open Source & Legal
Open the verified IPA in your signing tool. To install it as an upgrade, keep the previous app identity and use compatible signing permissions. | Package Size | Pairing Status
Pause | Plist File Import | Plist Read Details
Privacy Notice | Probe cancelled | Professional Mode
Profile | Public Device Information | QUIC handshake
Recent Modifications | Release Channel | Release Date
Release Notes | Release Notes Language | Release Type
Remove from Favorites | Removed from Favorites | Report an Issue
Resources | Restore Local Preview | Restore a workspace copy
Resume | Revoked | Rollout
Safety Notice | Save in local workspace | Search Features
Search Results | Settings | Share Aurora
Share Package | Share the IPA with your installer or save it to Files. | Smart Status
Snapshot Time | Software Update
Something Went Wrong | Stable | Storage
Stores the applied preview in Aurora. | Studio | Subscriptions, nodes, smart routing, DNS and diagnostics in one place.
System Cache Write Access | System settings, tuned your way | Tap to reach us through the Mail app — the subject is prefilled for you.
Tap to send an email | That accent is too low in contrast against the page background, so the brand color is used instead. | The MobileGestalt cache could not be parsed as a plist.
The download exceeds the size limit. | The downloaded file could not be verified. | The local workspace and network tools do not require access to protected system files.
The operation was cancelled. | The package identity, version, or build does not match the signed manifest. | The requested build is older than or equal to the installed build.
The resource file could not be verified. | The server returned an older update manifest. | The update is rolling out in batches. Check again when it is available to more devices.
The update manifest is invalid. | The update manifest is unsigned. | The update manifest signature could not be verified.
The update operation could not be completed. | The update server could not be reached. | The update server returned HTTP %d.
The workspace rollback could not be verified. Stop editing and check the local copy. | The workspace write failed verification. The previous copy was restored and verified. | Theme
There is not enough storage. | This Version Has Been Revoked | This backup cannot be opened as a configuration copy.
This build has a known serious issue. Update to an available version or return to the previous stable version. | This device verified the export proof. | This export proof could not be verified. Unlock the device and use the original export.
This feature is in development and is not available in this build yet. | This installation can read the system file, but iOS has not granted write access. | This installation cannot read the system MobileGestalt file. Import a plist to view its eSIM and region values.
This only writes the app workspace. It does not change system settings or the original backup. | Unlocks, personalization, and system tweaks — all in one place. | Up to Date
Update Actions | Update Channel | Update Ignored
Update Is Incompatible | Update Status | Updates Have Not Been Checked
Usage Guide | Version | Version History
Version, licenses, open-source credits and community links. | View All Modified Values | Wallpaper Studio
Wallpapers, lock-screen previews and creative exports. | Wi-Fi | Your iPhone, styled your way.
iOS does not allow Aurora to read or change another app’s launch screen.
```

## Staged partial locales (line I2, 2026-12-29)

`upstream-partial/tr.json` and `upstream-partial/ar.json` are synced
verbatim from the upstream GestaltX catalog. They cover only part of
this app's key set (tr 414 / ar 415 of 3290 keys), so they are NOT
shipped locales yet: this repository's completeness gate requires
every shipped locale to translate every key. They stay staged here
until the remaining keys are translated; do not move them into
`localization/*.json` or the picker before that.
