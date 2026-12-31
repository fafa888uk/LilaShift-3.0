# LilaShift Aurora · 设计系统与导航说明（5.4.0 草案线）

[LilaShift source filename index](LilaShift-source-files.md)

分支：`feature/lilashift-aurora-ui` · 基线：main `5f62a06693ca568a65d0295fd10ec22a9c577829`（5.1.2 / 51000003）
状态：草案。本阶段不升版本号、不发 Release；正式升 5.4.0 须等 PR #28（5.1.3）、网络中心（5.2.0）、OTA（5.3.0，PR #31）依次合并后再做。

## 1. 设计系统（LilaShift/LilaShiftDesignSystem.swift）

| 模块 | 实现 | 说明 |
|---|---|---|
| LilaTheme / LilaThemeMode | `LilaThemeMode` + `LilaTheme` + `\.lilaTheme` 环境值 | 跟随系统 / 浅色 / 深色 / OLED 纯黑 / 薰衣草紫 / 极光渐变 / 自定义强调色；`@AppStorage` 存储，根视图即时重应用配色与强调色，无需重启 |
| LilaColors | `LilaColors` | 品牌色板：#A78BFA、#C4B5FD、#6366F1、#EC4899、#101018、#F7F5FF、#34D399、#FBBF24、#FB7185，含十六进制解析（自定义强调色） |
| LilaTypography | `LilaTypography` | 全部使用 Dynamic Type 语义字体 |
| LilaSpacing | `LilaSpacing` | 4/8/12/16/24 间距阶梯、卡片圆角 18、最小点击区 44pt |
| LilaGlassCard | `LilaGlassCard` | iOS 26 regular 玻璃（非 interactive）、无阴影堆叠、无逐卡模糊、无嵌套；降低透明度时回退不透明表面 |
| LilaButton | `LilaAuroraPrimaryButtonStyle` / `LilaAuroraSecondaryButtonStyle` | 命名带 Aurora 前缀，避免与既有 `LilaSecondaryButtonStyle` 等冲突 |
| LilaStatusBadge | `LilaStatusBadge` + `LilaFeatureStatus` | 统一状态词：可用 / 已启用 / 未启用 / 不兼容 / 需要验证 / 需要配对 / 操作失败 / 未检测 / 开发中 |
| LilaEmptyState / LilaErrorState | 同名组件 | 基于 ContentUnavailableView |
| LilaSearchBar | `LilaSearchBar` | 统一搜索框（注册表搜索） |
| LilaToast | `LilaToast` + `LilaToastView` | 轻量结果提示，2 秒自动消失 |
| LilaHaptics | 复用既有 `LilaHaptics`（LilaShiftMotion.swift） | 不重复定义 |
| LilaAnimation | `LilaAnimation` | 基于既有 LilaMotion 时长令牌 + 卡片弹簧；组件内尊重 Reduce Motion |
| LilaFeatureCard | `LilaFeatureCard` | 注册表功能的统一卡片行 |
| LilaNavigation / LilaTabBar | 原生 `TabView` + `NavigationStack`（AuroraRootView） | 使用系统导航与标签栏，不自绘 |
| LilaProgressView / LilaSheet / LilaChart | 系统 `ProgressView` / 原生 sheet / 既有 Swift Charts 页（W8LiveChartsView） | 不另造轮子；Aurora 本阶段未新增图表页，实时图表仍由既有资源监控页承担（限频与离开停止逻辑不变） |

本地化：Aurora 新字符串全部走独立字符串表 `LilaShift/Aurora.xcstrings`（en 源 + zh-Hans + zh-Hant，沿用 W11Appearance 等模块分表惯例），业务代码经 `AL(...)` 读取，不硬编码文案；主目录 Localizable.xcstrings 不改动（其完整性校验要求 10 语言齐全，且多条在途 PR 都会碰它）。

## 2. 集成方式

- `GestaltXApp` 以 `@AppStorage("LilaShift.aurora.enabled.v1")`（默认开启）在 `AuroraRootView` 与经典 `ContentView` 之间二选一；两者的环境对象注入（W8 计数器、操作日志、DVT、实时图表）保持不变，经典界面行为零改动。
- 旧页面直挂（2026-12-02 真机反馈后补齐）：真机验收发现详情页只有「在经典界面打开」等于每个功能都要整机切到旧界面使用。现改为由 `AuroraClassicPageHost` 在 Aurora 导航栈内直挂经典页面：宿主自备与 ContentView 同款的 `GestaltManager` + `HomeDiagnosticsCache`、变更复核 sheet、消息 alert 与分享 sheet，页面构成与 `ContentView.dashboardDestination` 逐项一致，进入时自动读取设备、返回时刷新。覆盖 9 个仪表盘目的地（承载 43 个目录页 + 10 个仪表盘条目）与 3 个经典标签页（MG 控制 / 备份 / 关于）。仅剩 3 个条目仍走「在经典界面打开」：路由到经典工具标签页正文的 `.advanced`（仪表盘高级条目、启动图、文件浏览器），其正文与 ContentView 的标签级状态（导入/导出/分享流程与四个附加模型）强耦合，直挂拆分留待后续。
- 唯一直接托管的旧页面是 IPA 安全中心（IPAAuditView 自包含、无环境依赖），且直挂方式本身就是白屏修复的一部分。
- 后续阶段建议：先把 GestaltManager 等状态对象上提到 GestaltXApp，再把 dashboardDestination 逐个迁入 Aurora 导航栈，最后移除开关。

## 3. 功能注册表与导航映射（LilaShift/LilaShiftFeatureRegistry.swift）

注册表由既有 `FeatureCatalog.pageItems`（45 页）自动生成，另加 10 个仪表盘目的地、3 个经典界面页、4 个 Aurora/在途条目，共 62 条；id 唯一（有单元测试锁定）。预设类功能（46 项）经 `dash.presets`（功能分类页）与经典界面目录到达，不逐项重复登记，避免双份清单漂移。

| 现有功能（目录页 id / 目的地） | Aurora 分类 |
|---|---|
| page.lilaIntelligence、page.safePatch、page.healthScore、page.dependencyAnalyzer、page.deviceFingerprint、page.acceptance、page.faultDiagnosis、page.diagnosticsExpansion、page.deviceDiagnostics、page.structuredLog、page.ipaAudit、page.reportLens、page.faultTranslator、page.intelligenceReport、page.resourceMonitor、page.liveCharts、page.devicePairingGuide、page.notificationSoundCaptureGuide | 工具 |
| page.fileBrowser、page.plistWorkspace、page.sessionLog、page.pairingFile、page.dvtLocation、page.brightnessWrite、page.passcodeTheme、page.appearance | 工具 |
| dash.unlock、dash.aiOnly、dash.siriAIMode、dash.esimRegion、dash.diagnostics、dash.advanced、dash.dvtLocation、dash.officialTools、classic.fields（MG 控制） | 工具 |
| page.networkProbe、page.networkCheck、page.egressProbe | 网络 |
| extra.networkHub（网络中心，5.2.0 开发中）、extra.nodeSubscription（节点订阅，5.2.0 开发中） | 网络（状态：开发中） |
| page.personalization、page.walletCardSkin、page.launchArtwork、page.wallpaperStudio、page.camloMorph、page.camloParallax、page.camloCutout、page.camloParticles、page.camloVideo、page.camloDayNight、page.camloPreview、page.camloInstalled、page.camloXray、extra.studio | 个性 |
| page.restoreIntelligence、page.backups、page.modifiedValues、dash.restore、dash.presets、classic.backups、classic.about | 我的 |
| extra.otaUpdateCenter（OTA 更新中心，5.3.0 开发中） | 我的（状态：开发中） |

搜索支持中文名、英文名、id、关键词与首字母（含拼音首字母，如「wlzx」→ 网络中心）。收藏与最近使用以 `@AppStorage` 持久化（逗号分隔 id 列表，最近使用上限 8）。

## 4. 首页仪表盘（LilaShift/LilaShiftHomeView.swift）

品牌区（版本/Build 读 Bundle，不硬编码）、设备概览卡（型号 / 系统版本 / 架构 / 电池 / 存储 / 网络 / 配对状态，全部运行时真实读取，读不到显示「未检测」；配对状态无公开读取路径，恒显示「未检测」而不冒充）、快捷功能（默认 8 项，收藏优先）、智能状态区（网络来自 NWPathMonitor 实时回调；软件更新 / 备份 / 配对无检测结果时显示「未检测」）、最近使用、全局搜索。网络探测在页面离开时取消，不后台常驻。

## 5. 性能修复（移植 PR #28 的 ca3372a，并扩展一处）

1. PerformanceMonitor：每 label 采样上限 512 条，超出丢最旧（main 原为无界增长）。
2. GlassCardModifier：内容卡片玻璃由 `.regular.interactive()` 改为 `.regular`（真控件保留各自 interactive 样式）。
3. HomeDiagnosticsDetailPage：List 根的 IPAAuditView 改为直接托管，不再嵌 ScrollView（5.1.2 真机白屏根因）。
4. ContentView 的.diagnostics 目的地同样把 IPAAuditView 嵌在 ScrollView 的 LazyVStack 中（#28 未覆盖此入口），改为 NavigationLink 直挂。
5. GlassBackground 三个 blur 半径 80–90 的大圆改为等效径向渐变（RadialGradient 本身无离屏模糊），其余页面背景观感不变。

以上均为代码级修复；Instruments 实测与优化前后帧率数据未取得（本机无 Xcode），标记为未验证，不得据此宣称已达 60 FPS。

## 6. 开源依赖核查

本分支不新增任何第三方依赖。现有依赖（据 THIRD_PARTY_NOTICES.md 与 pbxproj，2026-12-02 复核）：GestaltX（GPL-3.0，上游基线）、worse_query（GPL-3.0-or-later）、ZIPFoundation 0.9.21（MIT，SPM）、SnapshotTesting（MIT，仅测试）、IDevice.xcframework（DVT）、AirCard-iOS（MIT，复用数据）、Camlo / WQGuard 方向的既有页已在 5.x 波次中落地为本仓库代码（CamloStudio、IPAAudit*）。任务书所列其余项目（AppleLens、DeviceKit、Pulse、GoldenNugget-mobile、GestaltX、Erosion-CN、MGKeys 等）的集成状态与许可证以 docs/OPEN_SOURCE_REFERENCES.md 与 THIRD_PARTY_NOTICES.md 为准，本阶段未重复引入、未发现重复依赖。

## 7. 已知限制与未完成事项

- Swift 编译与全部测试只能由 GitHub Actions 验证；本机无 Swift/Xcode 工具链，本文件撰写时 CI 结果未验证（MCP 无 Actions 读取工具）。
- 真机验证未做：主题即时切换、五 Tab 导航、IPA 页直挂、电池/存储读取均待真机或模拟器确认。
- 截图（任务书 §22 的 14 张）未产出：需实际运行 App 后采集，本阶段不提供任何效果图冒充截图。
- Instruments / Time Profiler 实测、冷启动计时、长列表帧率对比未做。
- README 主页与 CHANGELOG 本阶段不改（避免与在途 PR 冲突），待 Aurora 合并后统一更新。
- 版本号保持 5.1.2 / 51000003；升 5.4.0 / 54000001 在发布阶段进行。
-.github/workflows 不改动：GitHub App 缺 workflows 权限（403），且本阶段无必须的工作流变更。
- 点按直达（2026-12-02 真机反馈后补齐）：点功能卡片/条目经 `AuroraFeatureRouteView` 直接打开功能页本身，不再先落详情页点第二次；最近使用在直达页出现时记录。详情页保留给长按菜单（收藏/详情）、开发中条目与 `.advanced` 三个经典交接条目。
