# Aurora Pro 5.5.0 · 核心架构与性能

核心性能分支 · [5.5.0 工程记录](engineering/5.5.0/README.md) · [文档目录](README.md)

## 集成顺序

功能分支 `f3d3fd7` → [A 批 #36](https://github.com/fafa888uk/LilaShift-3.0/pull/36) `75a2358` → [B 批 #37](https://github.com/fafa888uk/LilaShift-3.0/pull/37) `f34be14` → [核心草稿 PR #38](https://github.com/fafa888uk/LilaShift-3.0/pull/38)。这批改动从核心提交 `f6bdbd4` 续接；同一分支、同一 PR。按依赖顺序集成，不把后续代码反向合进 A/B。PR 的 HEAD 是集中构建请求的准确提交号。5.4.0 对比基线：`8762b8dcf79f2c385bd480383c29313d063e3107`。

交接时 GitHub 状态：A 已合入功能分支，B 仍开放且未合并，因此 #38 继续以 B 为差异基线，避免混进 B 的提交。B 由 Muse 集成后，可将 #38 改投 5.5.0 集成分支。本批不改动其他 PR。

## 路由、会话与去重

- 保留 62 个历史 ID、58 个规范目的地、4 个兼容别名。注册表及 [A 批映射表](AURORA_55_BATCH_A_ROUTES.md) 未改，目的地解析提到独立 `AuroraDestination` 文件。经典目录的具体页面和 Aurora 共用 `AuroraFeatureRouteView`，不再跳回分类总览；预设仍按原逻辑展开。经典直达不因此新增自动读设备动作。
- 经典和 Aurora 的四组主功能、诊断、恢复、预设及工具总览共用 `SharedDashboardDestination`；仍分别提供高级工具、审核/分享和 IPA 独立页的宿主。经典外观继续使用原有的经典设置状态。总览与具体工具、不同数据源的日志、通用出口与 IPv4/IPv6 不当作同义功能。
- `ExternalNetworkRoute` 校验经典网络快捷指令和分享 URL。带路径、参数、凭证或错误 scheme 的分享 URL 不解码为节点页。合法入口仍去 `NetworkHubProtectedRoot`。Aurora 根未改；接入下方适配器后该入口才会在 Aurora 默认模式响应。
- 同一界面模式内，备份和 MG 控制继续共用原有文档会话；未改暂存、备份/恢复、校验、签名、Keychain 及保护门。不在 Windows 执行真实恢复，不清理用户数据。

## 跨页面网络请求

| 路径 | 行为 |
| --- | --- |
| 快查、W5/W7 出口 | 共用 `W5SharedEgress` 和临时会话。同一资源在途只发一次；各等候者独立取消，最后一个取消才停止传输。失败或取消不缓存。 |
| 公网 IP 与 ASN | 公网 IP 只合并在途请求，不回放完成的 IP，避免把未通知的代理切换前地址当作当前地址。用新测的可公开路由 IP 查前缀；按 IP 缓存前缀/起源 ASN 30 秒、按 ASN 缓存运营信息 120 秒；最多 32 项、8 个不同在途资源。IP/ASN 单响应分别限 16/64 KiB。 |
| 路径、代理、认证相关事件 | NWPath、VPN 状态、前后台、观察到的网络锁偏好改变、查询前/返回前读取到的系统代理变化推进代际，废弃旧结果与旧连接。系统未报告的第三方代理和隧道内部静默切换无法完整探知；不缓存已测的 IP，切换效果由 Muse 真机实测。受保护中心的数据不进入共享池。 |
| 重试与统计 | 仅 GET 在起始 2 秒内快速断链时重试一次，超时、授权、TLS、取消不重试。W8 从共享会话的实际交易计数，复用或缓存命中不重复计流量。网络中心 IPv4、IPv6、路由信息仍由不同既有服务测量；观察到路径/VPN 变化即撤销旧查询和旧显示。 |
| 订阅、节点及共享导入 | 继承 3 路订阅、304、失败退避、按批加密校验及原子写入。节点仍最多 8 路，同一主机/端口在一次测速中只测一次，再分配到各自样本历史。按至多 128 个目标分组提交，取消不丢已收集样本。共享配置收件箱扫描移出主线程，原确认和解密不变。 |

## 主线程、内存与 CPU

- 首页诊断仍复用一次评估并聚合发布；现在最多一个实际后台计算，忙时只保留最后一次刷新输入，防止同时读取/校验同一批备份。正在执行的同步 I/O 只能到阶段边界响应取消。
- 功能目录读取本地设置、过滤和排序移到后台；只采用当前任务的结果；目录设置保存失败回到上次已保存的状态。已有 Aurora 共享索引、搜索/收藏/最近入口保留；防抖不重启同一个待执行请求。
- 结构化日志不在视图 body 反复构建、脱敏和筛选；可复用行保持身份，后台生成导出文件，取消时清理本次临时导出。不宣称全应用日志均已优化。
- 自定义壁纸包列表只取最长边 512 像素的显示缩略图，原图和导出路径不变。解码缓存每实例按 40 项、估算 48 MiB 双限额；内存告警仍清空。图库缺失缩略图按需再读、逐出后的补图与 UI 层的大列表集成当时仍待 Muse 处理。
- 未锁定 120 Hz、未增加后台轮询。冷/热启动、全局流畅度、GPU、耗电和泄漏没有真机结论。

## 界面集成与剩余工作

1. **Aurora 快捷/分享**：把 `AuroraExternalNetworkIntake` 安装在 Aurora 的选中 Tab 和导航路径拥有者上；回调收到 `AuroraCatalogRoute` 时选 Network Tab，并向现有网络栈追加该路由（已处于同一目的地时不再压栈）。不要创建额外的非保护页面或第二个网络中心模型。验证锁已开/未配、取消认证、子页切后台及分享队列不自动导入。
2. **跨模式文档**：`AppDocumentSession` 提供惰性的 `document` 和 `diagnostics`。若要切换模式仍保留暂存，由 app 同时让两个根接入同一会话，不能只接一边。当前未改共享根文件；用隔离数据验证暂存、备份、恢复、读回及异常恢复。
3. **节点大列表**：`HubNodeQuery` 和 `NetworkHubModel.projectNodes(_:)` 已提供可取消的后台筛选、排序和分组，防止旧库结果覆盖。由节点页面负责人用 `(query, nodeLibraryRevision)` 作为任务身份，只应用当前结果。目前未接入节点 UI，不把旧同步排序算已移除。
4. **首屏、滚动、GPU**：对照 `ContentView` 的启动读数据、经典详情首次打开、Aurora/工具直达、`WallpaperLibraryViews.loadPreviews`（大库并发和缩略图恢复）及 `NetworkHubNodesView.visible`（旧同步过滤）。以 80 张图、近存储上限的节点夹具及 30 次进出复现；抓 Commit/Render/GPU、CPU 调用栈、Allocations 和 Leaks。只根据可归因的帧修改视觉层，不凭源码断定 Liquid Glass 是瓶颈。

## 集中构建与验证

```sh
python3 -m unittest discover -s tests -p '*Tests.py' -v
node --test tests/core-performance-report.test.cjs tests/core-route-contract.test.cjs
swift test --package-path NetworkHubCore
xcodebuild test -project LilaShift.xcodeproj -scheme GestaltX \
  -destination 'platform=iOS Simulator,id=<simulator-UDID>' \
  -only-testing:GestaltXTests/AuroraDesignSystemTests \
  -only-testing:GestaltXTests/DashboardV3NavigationTests \
  -only-testing:GestaltXTests/DashboardV3SnapshotTests \
  -only-testing:GestaltXTests/FeatureCatalogTests \
  -only-testing:GestaltXTests/HomeDiagnosticsCacheConcurrencyTests \
  -only-testing:GestaltXTests/SearchDebouncerTests \
  -only-testing:GestaltXTests/PreviewImageCacheTests \
  -only-testing:GestaltXTests/StructuredLogTests \
  -only-testing:GestaltXTests/W5NetworkProbeTests \
  -only-testing:GestaltXTests/W8LiveChartsTests \
  -only-testing:GestaltXTests/NetworkHubPlatformTests \
  -resultBundlePath /tmp/LilaShift-Core-Performance.xcresult
```

- Windows 实跑：54 项 Python 仓库测试、6 项 Node 测试。另做 Swift 语法树、路由/归属/认证静态检查及补丁正反向校验。Swift **未编译**，XCTest、iOS 构建、Instruments/真机、IPA **未运行**。未另启 Codemagic、付费资源或发布。Muse 集中构建时留存 `.xcresult`、原始日志和构建 SHA，再验签名、权限与版本。
- 同一台设备、系统、签名/Release 或 Profile 配置、刷新模式、透明度/动态效果、网络及电源，比 5.4.0、B 批和最终候选。每个场景至少 5 条独立样本；冷启动和热回前台分开。保留原始 `.trace` 与 `.xcresult`；模拟器不能替代真机。
- 用 App Launch、Time Profiler、Animation Hitches、Allocations、Leaks、Network 和电源轨道，记录首页可交互、Tab/返回、滚动、输入到结果、预览、正常/取消时的请求次数、内存峰值与长时留存、后台唤醒。切 Wi‑Fi/蜂窝、切应用代理/节点、取消两个等待者中的一个和最后一个、模拟慢/超长/不响应；再重复验证认证、加密数据及备份会话。
- OSSignpost 子系统 `com.lilashift.performance`、分类 `Core`：`HomeDiagnostics`、`RefreshSubscriptions`、`LoadSubscription`、`MeasureNodes`、`ProjectFeatureCatalog`、`ProjectStructuredLog`、`DownsampleDisplayThumbnail`。不含 URL、IP、私有节点或设备 ID。当前未加 MetricKit 采集器或 XCUITest 目标。

### 真机数据格式

`node scripts/compare-core-performance.cjs baseline.json candidate.json` 给出中位数、最近秩 P95、候选最差值、样本数和绝对/相对变化。工具检查声明的来源和条件，但不鉴别实际设备；空数组是模板，不是测试结果。目标仍是冷启动 -30%、常用页打开 -40%、明显卡顿 -80%、峰值内存 -20%；无意义重复请求和已确认泄漏需独立证明为零。

```json
{
  "source": "physical-device",
  "sha": "<40位构建提交SHA>",
  "conditions": {
    "device": "<同一台设备>", "os": "<同一系统版本>", "buildMode": "Profile",
    "refreshMode": "<系统设置>", "workload": "<场景+数据版本>",
    "network": "<网络条件>", "power": "<电源、温度和低电量状态>"
  },
  "metrics": {
    "coldLaunch": {"unit": "ms", "samples": [], "evidence": "<原始trace/xcresult索引>"}
  }
}
```
