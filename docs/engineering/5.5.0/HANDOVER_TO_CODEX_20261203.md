# 5.5.0 技术接线与真实性检查移交 Codex（2026-12-03 分工调整）

用户 2026-12-03 16:25 分工调整：Aurora 快捷入口、跨模式文档会话、图库补图、页面技术整改及功能真实性检查由 Codex 接管；Muse 集中负责 Liquid Glass 原生美化、品牌视觉统一、页面布局、动画交互、深浅色模式与产品体验收尾，以及全部 Codemagic 构建、最终集成与发布。本文件为正式交接记录，请勿重复开发已完成成果。

## 一、已完成（Muse 已交付，不要重做）

提交 4106ac04（integration/5.5.0-aurora-pro，待构建验证）：

1. **跨模式文档会话**：GestaltXApp.swift 以 @StateObject 持有唯一 AppDocumentSession（GestaltX/AuroraIntegrationAdapters.swift），并向 AuroraRootView 与 ContentView 注入同一 GestaltManager 与 HomeDiagnosticsCache。两根视图改为 @ObservedObject 注入 + 独立默认值构造，测试直接构造 ContentView()/AuroraRootView() 不受影响（全仓仅 tests/DashboardV3SnapshotTests.swift:197 一处直接构造 ContentView，已核实兼容）。
2. **Aurora 快捷入口**：AuroraRootView 网络 Tab 改为路径绑定 NavigationStack（networkPath），AuroraExternalNetworkIntake 已安装于 Aurora 根：快捷指令/分享触发时选中网络 Tab 并向现有栈追加 AuroraCatalogRoute(extra.networkHub)，同目的地且栈未变化时不重复压栈；不新建第二栈、不打开非保护页。

如后续构建在上述文件报编译或行为问题，归 Codex 修复（文件归属见第三节），走独立修复分支 + PR，不要直接改 integration 分支。

## 二、移交 Codex 继续完成的任务

1. **图库补图（未完成）**：GestaltX/DisplayThumbnail.swift（512 像素显示缩略图）与 GestaltX/PreviewImageCache.swift（双限额解码缓存）已由核心批交付；GestaltX/WallpaperLibraryViews.swift 的 loadPreviews 已用 PreviewImageCache 做库内预览。剩余：自定义壁纸包列表改用 DisplayThumbnail 显示缩略图（原图与导出路径不变）、缩略图被逐出后的按需补图、图库大列表接线。依据 docs/AURORA_55_CORE_PERFORMANCE.md 第 31 行与第 34 节第 4 项。
2. **页面技术整改**：各页面数据源统一后的残余技术问题（重复请求、旧同步排序残留、任务取消缺失等），不含视觉样式（视觉归 Muse）。
3. **功能真实性检查（D-08 等）**：按 docs/engineering/5.5.0/ 的 ACCEPTANCE.md 与 BLOCKERS.md 口径，逐项核查状态显示与真实证据一致（配对状态枚举、DVT 定位七分状态、代理状态不得默认显示可用）。代码层可核查项给出结论与证据位置；真机项标注待验收，不得预填通过。
4. PR #37/#38/#40/#41 所属底层模块的后续编译错误与集成冲突修复（Muse 会在对应 PR 提供真实错误日志）。

## 三、共享文件归属（避免冲突）

- **Codex 归属**：GestaltX/AuroraIntegrationAdapters.swift、GestaltX/AuroraDestination.swift、GestaltX/SharedDashboardDestination.swift、GestaltX/NetworkHub/ 全部、NetworkHubCore/、GestaltX/W5*、GestaltX/HomeDiagnosticsCache.swift、GestaltX/FeatureCatalog*.swift、GestaltX/StructuredLog*.swift、GestaltX/DisplayThumbnail.swift、GestaltX/PreviewImageCache.swift、GestaltX/SearchDebouncer.swift、路由与注册表、缓存与状态管理、tests/ 中对应模块测试。
- **Muse 归属**：GestaltX/AuroraRootView.swift 的视觉与布局部分、Aurora 设计系统与主题（LilaTheme、玻璃背景、卡片与设计令牌）、GestaltX/AuroraHomeView.swift、各页面视觉样式、动画与手势、深浅色、CHANGELOG 与发布文件、codemagic.yaml、integration 分支本身。
- **共享高冲突文件**（改动前在对应 PR 说明，尽量错峰）：GestaltX/GestaltXApp.swift、GestaltX/ContentView.swift、GestaltX/AuroraRootView.swift 的接线部分（4106ac04 已落，接线逻辑归 Codex 维护，视觉部分归 Muse）。

## 四、集成与构建纪律（不变）

- integration/5.5.0-aurora-pro 为唯一集成分支，仅 Muse 操作；Codex 的交付走独立分支 + PR。
- Codemagic 构建由 Muse 统一调度；Swift 编译与 XCTest 以 Muse 的构建结果为准；不得自行启动构建、不得启用 Billing。
- 交接时集成头：17516931（已含 PR #38 修复 a899e6d8、PR #40 72d65158、PR #41 79ebe32f 与 Muse 接线 4106ac04）。

请在交接 PR 评论中确认接管，并按任务逐项回报提交号与 PR。
