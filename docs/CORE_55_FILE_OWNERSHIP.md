# 紫序 5.5.0 · 核心性能改动索引

PR #38 · [5.5.0 工程记录](engineering/5.5.0/README.md) · [文档目录](README.md)

独立分支 `codex/5.5.0-core-performance` / PR #38 继承 PR #37（`f34be14`）、PR #36（`75a2358`）与功能分支（`f3d3fd7`），从 `f6bdbd4` 续接。文件范围参照 Muse 在 `3e0d6ba7` 创建的 [文件归属](https://github.com/fafa888uk/LilaShift-3.0/blob/3e0d6ba7bf1f278a39727f9477a40c8a16505326/docs/engineering/5.5.0/FILE_OWNERSHIP.md)。该批次保留分工文件和协作目录，未修改 AuroraHomeView、AuroraRootView 或 AuroraFeatureRegistry。

改动文件（Codex）：

| 文件 | 用途 |
| --- | --- |
| `LilaShift/HomeDiagnosticsCache.swift`、`LilaShift/SafePatch.swift` | 诊断快照、共享预检计算 |
| `LilaShift/SearchDebouncer.swift`、`LilaShift/W8LiveChartsStore.swift` | 页面任务生命周期、监测数据投影 |
| `LilaShift/NetworkHub/NetworkHubModel.swift`、`LilaShift/NetworkHub/NetworkHubRequests.swift`、`LilaShift/W5NetworkProbe.swift` | 网络调度、数据状态及传输接线 |
| `NetworkHubCore/Sources/NetworkHubCore/{HubSubscriptionRefresh,HubWorkWindow,Subscription}.swift` | 请求窗口、订阅事务、可取消解析 |
| `LilaShift/CorePerformanceTrace.swift`、`scripts/compare-core-performance.cjs` | 只记录固定名称的测量点、真机样本对比 |
| `tests/{HomeDiagnosticsCacheConcurrencyTests,SearchDebouncerTests,W5NetworkProbeTests,W8LiveChartsTests}.swift`、`tests/core-performance-report.test.cjs`、`NetworkHubCore/Tests/NetworkHubCoreTests/Hub{WorkWindow,SubscriptionRefresh}Tests.swift` | 所属模块回归测试 |
| `docs/CORE_55_FILE_OWNERSHIP.md`、`docs/AURORA_55_CORE_PERFORMANCE.md` | 归属、交接及验收 |

续接增加／调整的归属如下：

| 文件 | 用途 |
| --- | --- |
| `AuroraDestination.swift`、`AuroraIntegrationAdapters.swift`、`SharedDashboardDestination.swift`；`AuroraClassicPageHost.swift`、`ContentView.swift` 的路由分发 | 规范目的地、复用总览、会话与外部入口适配器（供 Muse 集成） |
| `W5SharedEgress.swift`、`W5NetworkProbe.swift`、`W8ResourceMetrics.swift`、`GestaltXApp.swift` 计数器接线、`NetworkCheckView.swift` 查询入口 | 共享网络资源、生命周期、统计 |
| `NetworkHubModel.swift`、`NetworkHubRequests.swift` 和 NetworkHubCore 的 `HubRequestPool`、`HubProbeTargets`、`HubNodeListProjection` | 网络调度、缓存和数据投影 |
| `FeatureCatalogProjection.swift`、`FeatureCatalog.swift`、`FeatureCatalogViews.swift`、`SearchDebouncer.swift` | 后台数据读取、搜索、排序、取消和失败回退 |
| `HomeDiagnosticsCache.swift`、`StructuredLogProjection.swift`、`StructuredLog.swift`、`StructuredLogViews.swift` 的数据/导出接线 | 诊断并发、稳定日志身份及资源释放 |
| `DisplayThumbnail.swift`、`PreviewImageCache.swift`、`CustomizationStore.swift` 的预览读取 | 壁纸显示缩略图、内存预算 |
| 对应的现有 iOS XCTest 文件、新增 NetworkHubCore 测试、`tests/core-route-contract.test.cjs` 和性能报告脚本 | 回归及交付 |

未改 Liquid Glass、认证视图、备份写入/恢复实现、Xcode 工程、Codemagic、OTA 或发布设置。Aurora 根、节点列表和图库的交接点见 [验收文档](AURORA_55_CORE_PERFORMANCE.md)。
