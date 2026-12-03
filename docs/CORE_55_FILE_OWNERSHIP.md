# 5.5.0 核心性能批次：文件归属

从 PR #37 的 `f34be146b474281a510ff423ccb47d3845c2471c` 开出独立分支 `codex/5.5.0-core-performance`。该提交包含 PR #36 的 `75a2358` 及功能分支 `f3d3fd7`。基线上没有 `FILE_OWNERSHIP.md`；此独立清单不覆盖 Muse 后续的总归属文件。

| 本批由 Codex 修改 | 用途 |
| --- | --- |
| `GestaltX/HomeDiagnosticsCache.swift`、`GestaltX/SafePatch.swift` | 诊断快照、共享预检计算 |
| `GestaltX/SearchDebouncer.swift`、`GestaltX/W8LiveChartsStore.swift` | 页面任务生命周期、监测数据投影 |
| `GestaltX/NetworkHub/NetworkHubModel.swift`、`GestaltX/NetworkHub/NetworkHubRequests.swift`、`GestaltX/W5NetworkProbe.swift` | 网络调度、数据状态及传输接线 |
| `NetworkHubCore/Sources/NetworkHubCore/{HubSubscriptionRefresh,HubWorkWindow,Subscription}.swift` | 请求窗口、订阅事务、可取消解析 |
| `GestaltX/CorePerformanceTrace.swift`、`scripts/compare-core-performance.cjs` | 只记录固定名称的测量点、真机样本对比 |
| `tests/{HomeDiagnosticsCacheConcurrencyTests,SearchDebouncerTests,W5NetworkProbeTests,W8LiveChartsTests}.swift`、`tests/core-performance-report.test.cjs`、`NetworkHubCore/Tests/NetworkHubCoreTests/Hub{WorkWindow,SubscriptionRefresh}Tests.swift` | 所属模块回归测试 |
| `docs/CORE_55_FILE_OWNERSHIP.md`、`docs/AURORA_55_CORE_PERFORMANCE.md` | 归属、交接及验收 |

没有修改页面布局、视觉组件、认证视图、备份写入/恢复实现、共享文档会话、Xcode 工程、Codemagic、OTA 或发布设置。涉及 `AuroraClassicPageHost`、经典 `ContentView`、壁纸模型所在页面和后台重锁触发点的后续接线，由 Muse 或双方约定唯一编辑者后改动。
