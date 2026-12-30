# 02 全功能清单（唯一编号）＋首次工程编译暴露问题

- 项目：紫序 LilaShift（fafa888uk/LilaShift-3.0）
- 审计基线：42103178（detached）＋ Codex 补丁 13 文件（未提交）＋手表页下线提交
  38be3efd/2256c392（已含于基线历史）
- 版本 / 构建号：6.4.4 / 60000041（冻结，不升版）
- 本轮性质：只写文档，未改任何源码与测试文件。

## 1. 口径

- 状态：可用 / 部分可用 / 占位未实现 / 已下线。判定以本副本源码为准；
  占位与假开关必须有代码证据（空实现、恒空数据、未接线），不凭印象。
- 问题等级：P0（误覆盖/资料丢失级）/ P1（主流程阻断或结果错误）/
  P2（功能缺口或体验问题）/ P3（观察项）/ 无。等级口径与 Codex 报告第 2 节一致。
- 验证方式：静态审查 / 编译 / 模拟器 / 真机 / 未验证，五者严格分开。
  本机无 Xcode，本轮未做任何本地编译；凡写「云端 XCTest」者均指
  Codemagic 验证构建的 ci-evidence 实测记录（见第 5 节），
  Python 回归与语法扫描不折算为 Xcode 编译或 XCTest。
- 「已修复（Codex 补丁）」指修复代码存在于本副本未提交改动中；
  其新增 Swift XCTest 仅经语法扫描，未经云端运行（第二轮复审结论，
  见 04_CODEX_13FILES_REREVIEW.md）。

## 2. 模块树扫描结果

任务书所列目录在本仓库全部存在，无缺失。另有任务书未列的
NetworkHubTunnelCore（原生 Packet Flow 核心）一并入册。

| 模块 | 文件数 | Swift 文件 | 说明 |
|---|---|---|---|
| GestaltX | 615 | 495 | 主应用（含 Signing/、OTA/、Facet/、NetworkHub/、WatchGestalt/、DVTPort/、Splork/ 等子目录） |
| SigningEngine | 14 | 9 | 独立 Swift 包（引擎核心 + ZSignBridge） |
| NetworkHubCore | 46 | 45 | 独立 Swift 包（订阅解析/隧道配置/规则） |
| NetworkHubPacketTunnel | 3 | 1 | PacketTunnelProvider |
| NetworkHubTunnelCore | 42 | 0 | 原生核心（C/ObjC），任务书未列，补入 |
| ShareExtension | 5 | 2 | 分享扩展 |
| LilaShiftWidgets | 5 | 2 | 小组件扩展 |
| Shared | 4 | 4 | App Group 收件箱/文件路由 |
| tests | 549 | 204 | Swift XCTest 204 文件 + Python 仓库回归 148 个 .py 文件 |
| UITests | 1 | 1 | AuroraNavigationUITests.swift |
| scripts | 30 | 0 | 发布/校验/生成脚本 |
| .github | 37 | 1 | 20 个 workflow + 打包脚本 |

全仓 Swift 源码 TODO/FIXME 扫描为零（本轮实测）——占位问题不以
TODO 形式存在，须以数据与接线证据判定（见 F-190）。

## 3. 功能清单

目录条目总数与测试钉死值一致：FeatureCatalog.allItems = 151
（tests/FeatureCatalogTests.swift:80、Stage8AcceptanceTests.swift:52），
由 106 个页面条目与 45 个预设条目构成，编号 F-001…F-151；
注册表独有条目与子系统组件续编 F-152…F-205。
### 3.1 页面条目（FeatureCatalog pageItems，106 条）

| 编号 | 条目 ID | 名称（目录原文） | 分类 | 状态 | 问题等级 | 已修复情况 | 验证方式 |
|---|---|---|---|---|---|---|---|
| F-001 | page.lilaIntelligence | Lila Intelligence | 设备诊断 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-002 | page.safePatch | SafePatch Simulator | 设备诊断 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-003 | page.healthScore | System Health Score | 设备诊断 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-004 | page.dependencyAnalyzer | Dependency Analyzer | 设备诊断 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-005 | page.deviceFingerprint | Device Capability Fingerprint | 设备诊断 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-006 | page.acceptance | Post-Modification Acceptance | 设备诊断 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-007 | page.faultDiagnosis | Smart Fault Diagnosis | 设备诊断 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-008 | page.diagnosticsExpansion | Diagnostics Expansion | 设备诊断 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-009 | page.accessProbe | Access Probe | 设备诊断 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-010 | page.deviceDiagnostics | Device Diagnostics | 设备诊断 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-011 | page.structuredLog | Structured Log | 设备诊断 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-012 | page.ipaAudit | IPA Review | 设备诊断 | 可用 | P1（已修复） | 导入审计误杀根因（符号表上限/zerofill 边界）已随 ac6a591f 修复并入本基线 | 静态审查＋云端 XCTest（IPAAuditTests，审计线 #145 起实测） |
| F-013 | page.networkProbe | Network Diagnostics | 设备诊断 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-014 | page.reportLens | Report Reader | 设备诊断 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-015 | page.faultTranslator | Diagnostic Summary | 设备诊断 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-016 | page.egressProbe | Network Endpoint Checks | 设备诊断 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-017 | page.restoreIntelligence | Restore Intelligence | 备份与还原 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-018 | page.backups | Backups | 备份与还原 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-019 | page.modifiedValues | Modified Values | 修改记录 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-020 | page.personalization | System Personalization | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-021 | page.launchArtwork | App Launch Images | 启动图/壁纸 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-022 | page.fileBrowser | File Browser | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-023 | page.keyCatalog | Preference Key Catalog | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-024 | page.keyCatalogSettingsPhone | Settings & Phone Hidden Options | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-025 | page.adLock | Splash Ad Cache Lock | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-026 | page.esimWizard | eSIM Setup Wizard (China 18 Pro Max) | eSIM/地区 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-027 | page.carrier5G | Standalone 5G | 系统设置 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-028 | page.brightnessWrite | 屏幕亮度写入 | 屏幕与锁屏 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-029 | page.intelligenceReport | Apple Intelligence Report | 设备诊断 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-030 | page.resourceMonitor | Resource Monitor | 设备诊断 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-031 | page.liveCharts | Resource Charts | 设备诊断 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-032 | page.networkCheck | Public IP Check | 设备诊断 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-033 | page.wallpaperStudio | Wallpaper Studio | 启动图/壁纸 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-034 | page.camloMorph | 上滑变身工坊 | 启动图/壁纸 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-035 | page.camloParallax | 裸眼3D视差 | 启动图/壁纸 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-036 | page.camloCutout | AI 抠图破框 | 启动图/壁纸 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-037 | page.camloParticles | 粒子流光 | 启动图/壁纸 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-038 | page.camloVideo | 视频海报帧导出 | 启动图/壁纸 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-039 | page.camloDayNight | 昼夜双生 | 启动图/壁纸 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-040 | page.camloPreview | 试穿预览 | 启动图/壁纸 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-041 | page.camloInstalled | 已导入壁纸管理 | 启动图/壁纸 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-042 | page.camloXray | X-Ray 透视/导出 | 启动图/壁纸 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-043 | page.plistWorkspace | 本地plist工作区 | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-044 | page.sessionLog | 会话日志 | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-045 | page.appearance | Appearance & Preferences | 屏幕与锁屏 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-046 | page.facetStatusBar | Status Bar | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-047 | page.facetIconTheme | Custom App Icons | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-048 | page.facetBadges | App Badges | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-049 | page.facetWalletCard | Wallet Card Face | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-050 | page.facetRespring | Refresh SpringBoard | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-051 | page.appGlass | WeChat Liquid Glass | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-052 | page.liquidGlassCustom | Liquid Glass Customization | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-053 | page.wechatLab | WeChat Lab | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-054 | page.batteryPower | Battery Power Diagnostics | 设备诊断 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-055 | page.wallpaperCatalog | Wallpaper Catalog & Installed List | 启动图/壁纸 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-056 | page.funRingtone | System Ringtone Import | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-057 | page.funContainers | App Container Manager | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-058 | page.funCacheClean | True Cache Cleaner | 设备诊断 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-059 | page.funCameraPro | Camera Adjust | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-060 | page.funMetalHUD | Metal Performance HUD | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-061 | page.funClockFreeze | Freeze Clock Second Hand | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-062 | page.funDataMigration | App Data Migration | 备份与还原 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-063 | page.funDuplicates | Duplicate File Finder | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-064 | page.funWiFiShare | Wi-Fi File Sharing | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-065 | page.funCallTone | Call Recording Tone | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-066 | page.funSpringBoard | SpringBoard Tweaks | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-067 | page.funHomeLayout | Home Screen Layout Backup | 备份与还原 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-068 | page.systemOverwrite | System Overwrite & Cleanup | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-069 | page.funFontInstaller | Font Installer | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-070 | page.duoAdaptation | Duo Full-Screen Adaptation | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-071 | page.facetBackups | Personalization Backups | 备份与还原 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-072 | page.oneClickRestore | One-Tap Restore | 备份与还原 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-073 | page.globalRefresh | Global High Refresh | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-074 | page.customResolution | Custom Resolution | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-075 | page.stageManager | Stage Manager | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-076 | page.systemTweaks | Thermal & Updates | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-077 | page.signingHealth | Signing Health Check | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-078 | page.autoRestore | Auto Restore After Unlock | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-079 | page.shortcutsActions | Shortcuts Actions | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-080 | page.siriLLM | Siri LLM | 高级工具 | 部分可用 | P2 | 面板与配置链完整；实际问答未打通为既往真机反馈（非本轮源码证据），待复验 | 静态审查；真机未验证 |
| F-081 | page.healthCenter | Health Center | 设备诊断 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-082 | page.systemAdjust | System Adjust | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-083 | page.pluginInject | Plugin Injection | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-084 | page.appSourceStore | App Source Store | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-085 | page.carPlayWallpaper | CarPlay Wallpaper | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-086 | page.dvtLocation | dvt.catalog.title | 高级工具 | 可用 | P3 | 目录标题字段为本地化键名字面量「dvt.catalog.title」，渲染层解析路径未在本轮确认 | 静态审查 |
| F-087 | page.passcodeTheme | Passcode Theme | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-088 | page.dialerTheme | Dialer Skin | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-089 | page.homePreset | Home Screen Presets | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-090 | page.iconThemeRepo | Online Icon Themes | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-091 | page.sideloadUpdates | Sideload Updates | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-092 | page.probeMode | Probe Mode | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-093 | page.posterBoard | PosterBoard Wallpapers | 启动图/壁纸 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-094 | page.installedWallpapers | Installed Wallpapers | 启动图/壁纸 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-095 | page.controlCenterLayout | Control Center Layout | 启动图/壁纸 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-096 | page.profilesTool | Profile Switches & Lock Screen Footnote | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-097 | page.otaBlock | OTA Update Block | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-098 | page.screenTime | Disable Screen Time | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-099 | page.airDrop | AirDrop Everyone Always On | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-100 | page.watchPairing | Watch Cross-Version Pairing | 高级工具 | 可用 | 无 | 与已下线的手表系统设置页为两个功能，本条目写手机侧配对键，未受影响 | 静态审查＋云端 XCTest 接线测试 |
| F-101 | page.uiKitKeys | UIKit Private Keys | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-102 | page.systemApps | System Apps | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-103 | page.xInAppGlass | X In-App Glass | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-104 | page.homeOrganizer | Home Screen Organizer | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-105 | page.appSounds | App Sound Files | 个性化 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |
| F-106 | page.siriAISpoof | Siri AI Device Identity | 高级工具 | 可用 | 无 | — | 静态审查＋云端 XCTest 接线测试（审计线 #149 全过） |

### 3.2 预设条目（PresetCatalog，45 条）

| 编号 | 条目 ID | 名称 | 类别 | 状态 | 问题等级 | 已修复情况 | 验证方式 |
|---|---|---|---|---|---|---|---|
| F-107 | dynamicIsland | Dynamic Island | display | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-108 | aod | Always-On Display | display | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-109 | aodVibrancy | AOD Vibrancy | display | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-110 | aodHighLuminance | High-Luminance Always-On Display | display | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-111 | aodFlipbook | Always-On Display Flipbook | display | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-112 | aodFlipbookCount | AOD Flipbook Count | display | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-113 | parallax | Disable Wallpaper Parallax | display | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-114 | hdrPhotoDisplay | HDR Photo Display | display | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-115 | pwm | Pulse Width Modulation | display | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-116 | displayPort | DisplayPort Output | display | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-117 | liquidGlass | Liquid Glass Low-Power Rendering | display | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-118 | bootChime | Boot & Shutdown Chime | device | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-119 | chargeLimit | Charge Limit | device | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-120 | tapToWake | Tap to Wake | device | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-121 | cameraControl | Camera Control | device | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-122 | actionButton | Action Button | device | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-123 | collisionSOS | Collision SOS | device | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-124 | audioMix | Audio Mix | device | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-125 | spatialFaceTimeAudio | Spatial FaceTime Audio | device | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-126 | spatialAudioRecording | Spatial Audio Recording | device | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-127 | responsiveShutter | Responsive Shutter | device | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-128 | hypertensionNotifications | Hypertension Notifications | device | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-129 | pencil | Apple Pencil | ipad | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-130 | stageManager | Stage Manager | ipad | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-131 | ipadApps | iPad App Compatibility | ipad | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-132 | ai | Apple Intelligence Capability | intelligence | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-133 | siriAIMode | Siri AI Mode | intelligence | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-134 | audioIntelligence | Audio Intelligence | intelligence | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-135 | personalTranslator | Personal Translator | intelligence | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-136 | photosCleanUp | Photos Clean Up | intelligence | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-137 | handwritingSynthesis | Handwriting Synthesis | intelligence | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-138 | alwaysListeningSiri | Always-Listening Hey Siri | intelligence | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-139 | internal | Apple Internal Features | advanced | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-140 | storage | Internal Build | advanced | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-141 | srd | Security Research Device | advanced | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-142 | internalSettings | Internal Settings Bundle | advanced | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-143 | storeDemo | Store Demo Mode | advanced | 可用 | 无 | — | 静态审查＋云端 XCTest（PresetCatalog/FeatureCatalog 测试） |
| F-144 | esim | eSIM 地区解锁（虚拟条目） | device | 可用 | 无 | — | 静态审查＋云端 XCTest |
| F-145 | regionCode | 地区码（虚拟条目） | intelligence | 可用 | 无 | — | 静态审查＋云端 XCTest |
| F-146 | wapi | WAPI 资格条目 | intelligence | 可用 | 无 | — | 静态审查＋云端 XCTest |
| F-147 | lockScreenText | 锁屏文字（指引条目） | device | 部分可用 | 无 | 设计即如此：指向配置描述文件路径，目录条目本身不提供暂存开关（PresetCatalog.swift 源码注释明示） | 静态审查 |
| F-148 | preset.oneTap | 一键解锁组合 | group | 可用 | 无 | — | 静态审查＋云端 XCTest |
| F-149 | preset.aiOnly | 仅 AI 组合 | group | 可用 | 无 | — | 静态审查＋云端 XCTest |
| F-150 | preset.siriAIMode | Siri AI 模式组合 | group | 可用 | 无 | — | 静态审查＋云端 XCTest |
| F-151 | preset.esimRegion | eSIM 地区组合 | group | 可用 | 无 | — | 静态审查＋云端 XCTest |

（预设条目止于 F-151；另注：能力条目 siriOnDevice 按设计不进目录——仅保留还原路径，PresetCatalog.build() 明示跳过，状态记为已下线（设计移除），不占编号。）

### 3.3 注册表独有条目（AuroraFeatureRegistry，F-152 起）

AuroraFeatureRegistry 由 FeatureCatalog 生成目录条目，另手工注册以下
条目（GestaltX/AuroraFeatureRegistry.swift:464 起）。注册表声明：
在飞条目一律标 .inDevelopment，不冒充可用；本基线内手工条目均为
.available 且指向真实页面。

| 编号 | 条目 ID | 名称 | 所在模块/路径 | 状态 | 问题等级 | 已修复情况 | 验证方式 |
|---|---|---|---|---|---|---|---|
| F-152 | extra.networkHub | VPN 连接 | GestaltX/AuroraFeatureRegistry.swift | 可用 | 无 | — | 静态审查＋云端 XCTest |
| F-153 | extra.nodeSubscription | 节点订阅 | 同上 | 可用 | 无 | — | 静态审查＋云端 XCTest |
| F-154 | extra.otaUpdateCenter | 软件更新 | 同上 | 可用 | 无 | — | 静态审查＋云端 XCTest |
| F-155 | home.signing | 签名与自动续签 | 同上（路由至 F-158 签名子系统） | 可用 | 无 | — | 静态审查＋云端 XCTest |
| F-156 | page.beautify | 美化中心 | 同上（目录 106 页之外） | 可用 | 无 | — | 静态审查＋云端 XCTest |
| F-157 | extra.studio | 壁纸工作室 | 同上 | 可用 | 无 | — | 静态审查＋云端 XCTest |

### 3.4 子系统组件（F-158 起）

| 编号 | 名称 | 所在模块/路径 | 状态 | 问题等级 | 已修复情况 | 验证方式 |
|---|---|---|---|---|---|---|
| F-158 | 签名中心（流程编排与安装前预检） | GestaltX/Signing/SigningCenter.swift | 可用 | P0/P1（已修复） | Codex 补丁：manualInstallBlocker 提前拦截、配对三态、批量跳过规则；本副本未提交，Swift 侧未经云端 XCTest 运行 | 静态审查（第二轮复审）＋Python 回归 |
| F-159 | 签名页 UI（确认框与安装控件） | GestaltX/Signing/SigningView.swift | 可用 | P0（已修复） | Codex 补丁：确认框冻结来源/包名/增强/插件并提交时复检；同上未提交 | 静态审查（第二轮复审）＋Python 回归 |
| F-160 | 签名执行（待安装校验与 OTA 更新移交） | GestaltX/Signing/SigningWorker.swift | 可用 | P0（已修复） | Codex 补丁：PendingImport 保留已验证摘要、verifyUpdateMaterial、更新不走普通增强/改名；同上未提交 | 静态审查（第二轮复审）＋Python 回归 |
| F-161 | 签名资料存储 | GestaltX/Signing/SigningStorage.swift | 可用 | P0（已修复） | Codex 补丁：loadIfPresent 区分缺失与读失败、按证书字节比对保留描述文件；同上未提交 | 静态审查（第二轮复审）＋Python 回归 |
| F-162 | 应用管理（克隆/配对文件管理） | GestaltX/Signing/SigningAppManagement.swift | 可用 | P0（已修复） | Codex 补丁：克隆防覆盖、配对导入先确认替换＋限量读取＋解析校验；同上未提交 | 静态审查（第二轮复审）＋Python 回归 |
| F-163 | 签名增强选择 | GestaltX/Signing/SigningEnhanceView.swift | 可用 | P0（已修复） | Codex 补丁：批量安装跳过需改包名与重复包名条目并逐项报告；同上未提交 | 静态审查（第二轮复审）＋Python 回归 |
| F-164 | 签名归档与 IPA 导入 | GestaltX/Signing/SigningArchive.swift | 可用 | P1（已修复） | 导入链末端审计误杀根因已随 ac6a591f 修复（见 F-170），该提交已含于本基线历史 | 静态审查＋云端 XCTest |
| F-165 | 签名表单输入 | GestaltX/Signing/SigningFormInput.swift | 可用 | 无 | — | 静态审查 |
| F-166 | 签名引擎核心 | SigningEngine/Sources/SigningEngine/SigningEngine.swift | 可用 | 无 | — | 静态审查＋包内测试（未在本轮运行） |
| F-167 | Apple ID 签名 | SigningEngine/Sources/SigningEngine/AppleIDSigning.swift | 可用 | 无 | — | 静态审查；真机未验证 |
| F-168 | 开发者描述文件供给 | SigningEngine/Sources/SigningEngine/DeveloperProvisioning.swift | 可用 | 无 | — | 静态审查；真机未验证 |
| F-169 | ZSign 桥接 | SigningEngine/Sources/ZSignBridge/Bridge.mm | 可用 | 无 | — | 静态审查 |
| F-170 | IPA Mach-O 审计解析器 | GestaltX/IPAAuditMachO.swift | 可用 | P1（已修复） | 两处误杀（符号数 20 万上限误报、zerofill 段边界误报）已随 ac6a591f 修复：zerofill 豁免＋符号数不作有效性上限，含 5 个合成回归测试 | 云端 XCTest 实测（IPAAuditTests 52/52，审计线 #145 起） |
| F-171 | IPA 审计扫描器与威胁目录 | GestaltX/IPAAudit{Scanner,CSBlob,CVE,Report,ThreatCatalog}.swift | 可用 | 无 | — | 静态审查＋云端 XCTest |
| F-172 | OTA 更新中心 | GestaltX/OTA/OTAUpdateCenter.swift | 可用 | 无 | 待定标注：tests/OTAUpdateCenterTests.swift:1566 的 nonisolated(nonsending) 为基线既有标注项，第二轮复审只标注待项目工具链复核；云端构建中该测试目标实际编译并运行通过（见第 5 节） | 云端 XCTest 实测 |
| F-173 | OTA 客户端/下载/清单验签 | GestaltX/OTA/OTA{Client,Downloader,Signature,Store,Version}.swift | 可用 | 无 | — | 静态审查＋云端 XCTest |
| F-174 | Live 热更新引擎 | GestaltX/OTA/Live{Center,Repository,Document}.swift、LiveLibraryView.swift | 部分可用 | P2 | 缺口：热更新内容覆盖面（玻璃键集不在热更新内）与条目回写功能模块两点在本轮扫描中未见实现证据；发布链无实证记录。属能力缺失，非占位标记（全仓 TODO 扫描为零） | 静态审查；发布链未验证 |
| F-175 | 侧载中心与更新追踪 | GestaltX/OTA/Sideload{Center,HTTPS,TrackingView}.swift、SideloadUpdate{Core,Tracker}.swift | 可用 | 无 | — | 静态审查 |
| F-176 | MobileGestalt 访问层 | GestaltX/MobileGestaltAccess.swift、GXMobileGestaltImage.{h,m}、Splork/ | 可用 | 无 | — | 静态审查＋云端 XCTest |
| F-177 | Gestalt 文档与写入管理 | GestaltX/GestaltManager.swift、GestaltDocument.swift | 可用 | 无 | — | 静态审查＋云端 XCTest |
| F-178 | MG 键表与数据库 | GestaltX/MG{Database,DatabaseSeed,KeysTable,KeyCompatibility}.swift | 可用 | 无 | — | 静态审查＋云端 XCTest |
| F-179 | 写入日志与变更校验 | GestaltX/DeviceWriteJournal.swift、VerifiedChange.swift | 可用 | 无 | — | 静态审查 |
| F-180 | 网络中枢 UI | GestaltX/NetworkHub/（14 文件） | 可用 | 无 | — | 静态审查＋云端 XCTest |
| F-181 | 订阅与节点格式解析 | NetworkHubCore/Sources/NetworkHubCore/Subscription*.swift、HubConversionWarnings.swift | 部分可用 | P2 | 本轮源码复核：wireguard/wg 在解析名单内且 TunnelConfiguration 含 endpoint 转换与 peer 解析（:390/:413/:448），既往台账所记「核心拒绝带 Endpoints」在本基线未复现；仍缺 .conf 与 SIP008 解析器（全树 grep 为零） | 静态审查；格式矩阵未逐项复测 |
| F-182 | 隧道配置生成 | NetworkHubCore/Sources/NetworkHubCore/TunnelConfiguration.swift | 可用 | 无 | — | 静态审查＋包内测试（云端 network-hub-core-tests 随构建运行） |
| F-183 | 规则与订阅刷新 | NetworkHubCore/Sources/NetworkHubCore/{TunnelRules,RuleConfigImport,HubSubscriptionRefresh,HubDefaultRules,HubBundledCNFeed}.swift | 可用 | 无 | — | 静态审查 |
| F-184 | 隧道扩展提供者 | NetworkHubPacketTunnel/PacketTunnelProvider.swift | 可用 | 无 | — | 静态审查；真机未验证 |
| F-185 | 原生 Packet Flow 核心 | NetworkHubTunnelCore/（42 文件，C/ObjC） | 可用 | 无 | — | 静态审查；云端构建实测参与编译 |
| F-186 | 分享扩展主控制器 | ShareExtension/ShareViewController.swift | 可用 | 无 | — | 静态审查 |
| F-187 | 分享扩展内容加载 | ShareExtension/ItemProviderLoad.swift | 可用 | P3 | 观察：历次云端 xctest-summary 均含该文件的 QoS 优先级反转运行时警告（runtimeWarnings），非失败，未定性 | 云端实测（构建证据附带记录） |
| F-188 | 小组件扩展 | LilaShiftWidgets/LilaShiftWidgets.swift、WidgetSupport.swift | 部分可用 | P2 | 外部阻塞：Widgets 的 App Group 未在开发者门户完成分配（项目档案三轮实测 application-groups 仍空），组共享能力待分配后重验；代码本身完整 | 静态审查；真机未验证 |
| F-189 | 跨进程共享收件箱 | Shared/{SharedAppGroups,SharedFileRouting,SharedNetworkInbox,SharedPlistInbox}.swift | 可用 | 无 | — | 静态审查 |
| F-190 | 手表 Gestalt 模块 | GestaltX/WatchGestalt/（4 文件） | 已下线 | P2 | 入口已摘除（38be3efd/2256c392，已含于本基线）；模块为占位未实现：WatchCacheDataPatch.layouts 恒空（WatchCacheDataPatch.swift:65 `static let layouts = []`），且无手表端 target；源码保留待组件与核实偏移表齐备再恢复 | 静态审查（源码实证） |
| F-191 | Facet 应用玻璃引擎 | GestaltX/Facet/AppGlass/ | 部分可用 | P2 | 键集代码完整；抖音玻璃已定案为服务端实验分配、本地路线不可得（项目档案定案）；其余应用键集真机未逐项验收 | 静态审查；真机未验证 |
| F-192 | Facet Duo 适配引擎 | GestaltX/Facet/Duo/DuoAdaptationEngine.swift | 可用 | 无 | — | 静态审查；真机未验证 |
| F-193 | Facet 核心存储（卡面/图标/字体） | GestaltX/Facet/Core/{CardStore,IconThemeStore}.swift 等 | 可用 | 无 | 注：本基线无 Facet 字体子集引擎（grep 实测为零）——该移植在独立分支 fafa/facet-font-port-20261231，不在本副本，勿混 | 静态审查 |
| F-194 | 备份/还原引擎 | GestaltX/{BackupEngine,RestoreEngine,OneClickRestore,DualVaultBackup,FullBackupPackage}.swift | 可用 | 无 | — | 静态审查＋云端 XCTest |
| F-195 | 云备份 | GestaltX/CloudBackup.swift、CloudBackupView.swift | 可用 | 无 | 绑定码归一化/分因文案/超时修复已随 6.4.3 发布线落地；本基线含其后状态 | 静态审查；真机未验证 |
| F-196 | DVT 配对通道 | GestaltX/DVTPort/（Core/FFI/UI） | 可用 | 无 | 签名前配对预检已随 ac6a591f 落地（见 F-158） | 静态审查 |
| F-197 | 插件注入组件 | GestaltX/PluginInject/ | 可用 | 无 | — | 静态审查 |
| F-198 | Swift XCTest 套件 | tests/（204 个 .swift） | 可用 | 无 | — | 云端实测：审计线 #149 共 2273 项全过（见第 5 节） |
| F-199 | Python 仓库回归 | tests/（148 个 .py） | 可用 | 无 | 本基线本地实跑 1023 项 1 失败：失败为基线提交删除预设页快照基准图的待回填断言（Build131AssertionFixWiringTests），与功能代码无关，已在推送线由 7c2402ac/daa96656 处理 | 本地实跑（第一/二轮记录） |
| F-200 | UI 测试 | UITests/AuroraNavigationUITests.swift | 可用 | 无 | 本轮及所查云端证据中未见 UITest 执行记录，覆盖状态未证实 | 未验证 |
| F-201 | 工具脚本集 | scripts/（19 个脚本） | 可用 | P1（已修复） | 其中 verify-adhoc-ipa.py 的 Full 校验 --source 清单比对已由 Codex 补丁补齐（本副本未提交） | 静态审查＋Python 回归 |
| F-202 | GitHub 工作流集 | .github/workflows/（20 个） | 部分可用 | P3 | 含历史版本时代工作流，用途定性属第 8 轮范围，本轮未逐个核 | 未验证 |
| F-203 | 打包脚本 | .github/scripts/build-ipa.sh、package-adhoc-variant.sh | 可用 | P1（已修复） | Codex 补丁：与 F-201 的清单校验对齐（本副本未提交） | 静态审查（bash -n 语法检查，第二轮记录） |
| F-204 | 仓库内 OTA 清单 | ota/ | 可用 | 无 | 本轮冻结未动；线上清单以 main 分支为准，仓库内目录为随仓副本 | 静态审查 |
| F-205 | Free/Full 双变体配置 | GestaltX/GestaltX.entitlements、GestaltXFree.entitlements、Configuration/ | 可用 | 无 | — | 静态审查＋Python 变体测试 |

## 4. 状态小结（详见第 6 节统计）

- 占位未实现仅 1 处实证：F-190 手表模块（恒空布局表＋无手表端 target），
  其入口已在本基线下线，不再对用户呈现为可用功能。
- 「部分可用」集中于：Live 热更新覆盖面（F-174）、订阅格式解析
  （F-181，缺 .conf/SIP008）、小组件 App Group 外部阻塞（F-188）、
  Facet 玻璃（F-191，抖音定案不可得）、Siri LLM 问答链（F-025）、
  锁屏文字指引条目（F-149，设计如此）、工作流集未定性（F-202）。
- 签名链 P0/P1 修复（F-158…F-163、F-201、F-203）全部处于
  「代码已修、本副本未提交、Swift 侧未经云端 XCTest 运行」状态，
  是本清单风险最高的一组。

## 5. 首次工程编译暴露问题（云端实测汇总）

前提声明：本机无 Xcode，本轮未做任何本地编译。以下全部来自
Codemagic 验证构建的 ci-evidence 存档（hidden_files/build145…151），
逐条标注所属分支与实测性质；Python 回归结果单列，不折算为编译结论。

### 5.1 审计线（fafa/import-audit-fix-20261230，工作流 lilashift-ios）

| 构建 | 提交 | 编译 | XCTest（模拟器，云端实测） | 暴露问题 |
|---|---|---|---|---|
| #145 | 2256c392 | 通过（测试目标完成构建并运行） | 2273 项，失败 7 | 6 处计数期望未随手表页下线同步（152→151 等）＋1 处预设页快照与旧基准不匹配；均为测试期望过期，非编译错误 |
| #146 | 42103178 | 未到达（流程先行步骤失败） | 未运行（无 xctest-summary 产出） | 卡在 Python 仓库回归：快照基准图删除与回填断言冲突（repository-tests.log：Ran 1011，FAILED failures=1），XCTest 未启动；本构建不能作为 Swift 编译证据 |
| #147 | 7c2402ac | 通过 | 2273 项，失败 2 | 注册表可见计数漏同步 1 处（122→121）＋快照基准待回填；修复后新渲染图经肉眼核对页面正常 |
| #149 | daa96656 | 通过 | 2273 项全过（passedTests 2273 / failedTests 0，result Passed） | 审计线首次全绿。构建整体仍标 failed：仅最后一步 Export signed candidate 因未配苹果签名材料失败（长期缺口，与编译/测试无关） |

### 5.2 Facet 移植线（fafa/facet-font-port-20261231，不在本审计基线内，仅作对照）

| 构建 | 提交 | 编译 | XCTest | 暴露问题 |
|---|---|---|---|---|
| #148 | f0559031 | **失败（TEST BUILD FAILED）** | 未运行（summary result=unknown，0 项） | 12 处编译错误全部集中于新写桥接层 FacetFontEngine.swift（11 处 NSData/Data 类型、1 处码点指针未解包）；两个移植的 ObjC 引擎本体零编译错误（xcodebuild-test.log 实测，error 行 27 条含重复展开） |
| #150 | e0d8cb20 | 通过 | 2273 项，失败 2 | 与 #147 相同的 2 项（计数＋快照）——移植分支分叉早、审计线修复未跟入，非移植代码问题 |
| #151 | d975c177 | 通过 | 2273 项全过 | 拣入审计线两修复后全绿；整体 failed 同为签名导出步骤缺材料 |

### 5.3 编译相关结论

- 本基线（42103178＋Codex 补丁）尚无云端构建直接覆盖：#149 全绿对应
  的是推送线 daa96656（不含 Codex 补丁）。Codex 补丁的 Swift 改动
  只有语法扫描证据（764 文件，唯一提示为基线既有的
  nonisolated(nonsending) 标注项），**不得记为编译通过**；
  其类型检查与 XCTest 运行须待后续云端构建（第 9 轮）坐实。
- nonisolated(nonsending)（tests/OTAUpdateCenterTests.swift:1566）：
  在 #145–#151 的云端构建中，测试目标均实际完成构建并运行，
  故有云端实测表明其不构成当前工具链（Xcode 27.2）下的编译阻断；
  按第二轮口径仍保留「待项目工具链复核」标注，不下最终结论。
- 历次构建的运行时警告中反复出现 ItemProviderLoad.swift 的 QoS
  优先级反转提示（见 F-187），非编译问题。
- 本地 Python 回归（1023 项）与 Swift 语法扫描结果见 01/04 号文档，
  与本节编译结论严格分开，不互相折算。

## 6. 汇总统计

（以第 3 节各表实际行数统计，生成后回填核对。）

- 清单总条数：205 条（F-001…F-205）。
- 按状态：可用 197 条；部分可用 7 条（F-025、F-149、F-174、F-181、
  F-188、F-191、F-202）；占位未实现 0 条（唯一占位实证 F-190 已
  随入口下线计入已下线）；已下线 1 条（F-190）。
  （以上为文档各表实际行数回数：205 = 197 + 7 + 1。）
- P0：6 条（F-158…F-163，全部已修复未提交）。
- P1：5 条（F-012、F-164、F-170 为同一导入审计根因的三个落点；
  F-201、F-203 为同一校验脚本修复的两个落点；去重后 P1 根因
  2 组。另 F-158 行内含 P1 子项，按最高等级已计入 P0。）
- 最严重的 3 条：
  1. **签名链 P0 组（F-158…F-163）**：确认后应用被替换、克隆覆盖、
     配对导入误写、签名资料误丢四类误覆盖/资料丢失风险，Codex
     补丁已修但未提交、未经云端 XCTest 运行——修复未经真编译与
     测试运行坐实之前，这是全表风险最高的一组。
  2. **IPA 导入审计误杀（F-170，页面落点 F-012）**：曾使所有已
     发布版本导不进任何紫序自家更新包（用户只见错误码 1）；修复
     已入 6.4.4 线并云端实测，但 6.4.4 未发布，已发布版本用户
     仍受影响（发布冻结中，桥接包为既定解法，未出包）。
  3. **Live 热更新发布链未实证（F-174）**：玻璃键集不在热更新内、
     条目不回写功能模块、发布链零实证——热更新对外呈现的覆盖面
     与实际生效面不一致的风险未消除。
