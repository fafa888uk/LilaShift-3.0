# 5.5.0 Aurora Pro 核心批次：交接与验收

## 基线与集成

功能分支 `f3d3fd7` → [A 批 #36](https://github.com/fafa888uk/LilaShift-3.0/pull/36) `75a2358` → [B 批 #37](https://github.com/fafa888uk/LilaShift-3.0/pull/37) `f34be14` → 本批。先按 A、B 的依赖顺序集成，不把核心分支反向合入 A/B 来替代各自验收；B 尚未合入目标时，本 PR 以其分支为差异基线。由 Muse 在 B 集成后把核心 PR 改投 5.5.0 集成分支，或按提交逐项纳入。不要把本批单独发布。文件归属见 [清单](CORE_55_FILE_OWNERSHIP.md)。

## 导航和重复功能

- 对照源码与 [路由映射](AURORA_55_BATCH_A_ROUTES.md)：62 个历史 ID、58 个规范目的地、4 个别名均保留。Muse 继续使用 `LilaFeatureRegistry.canonicalID(_:)`、`feature(id:)`、`features(ids:)`、`search(_:category:)`；打开功能使用 `AuroraFeatureRouteView(feature:)`，不要把旧 `routeID` 当作新的目的地直跳。网络中心必须进入 `NetworkHubProtectedRoot`；不能跳过该根直接露出订阅/节点页。备份和 MG 控制继续使用同一个 Aurora 文档会话。
- 本批没有把功能入口数当成去重完成。源码复核确认经典与 Aurora 诊断、恢复及预设总览仍各自组装相同卡片；总览、具体工具和具有不同数据源的日志不是可直接删除的同义路由。后续应从共享数据/动作接口收敛，再由一个文件负责人替换相应页面组合。
- 公网 IP 快查与 ASN 沿用 B 批的 RIPEstat 客户端；网络中心的 IPv4、IPv6、地域/ASN 是不同的测量，不合并为一个请求。跨页面同时请求去重、按网络路径失效以及切后台后旧结果是否应保留，尚未实现或验收。切 VPN 后不能把旧 IP 当实时结果。

## 本批代码与技术边界

| 发现 | 实际整改 | 仍需验收 |
| --- | --- | --- |
| 已读文档刷新时，首页报告和 3 个只读模拟分别生成完整资格评估 | `SafePatch.inspectHome` 以同一快照复用一份评估及一次文档比较；保留每个模拟自己的依赖、改动差异、序列化和安全检查；明确的独立模拟仍重新评估，不采信缓存 | 同一夹具对比结果；Time Profiler 核对评估路径。未声明 iOS 启动加速比例 |
| 多个诊断字段逐项通知；已被替换的任务可能仍启动工作 | 聚合为一个可观察的结果；保留刷新状态和旧结果；启动后台工作前检查替换状态，并在析构时取消。没有关闭真实诊断或变更备份内容 | 对照刷新/滚动期间的更新次数；大备份校验期间的取消仍只能在步骤边界生效 |
| 每次订阅刷新逐条请求、验证、加密并写入整个库 | 最多 3 条并行；同批结果用一次加密原子持久化，遇到容量限制按条恢复写入、不重发已完成的 HTTP 请求。事务核对来源、UA 和验证器，保留 304、上次成功结果、失败退避和加密格式 | 注入 200/304、慢响应、超时、取消、容量错误。已落盘的完成批次保留；未提交批次不会因取消而写成失败。认证、重锁和 Keychain 未修改 |
| 节点测速的固定 8 条一组等待最慢连接，重复 ID 可启动重复连接 | 唯一节点 ID；同时最多 8 项，完成一项即补位；每至多 128 条结果落盘，取消时保留已收集样本。多次连接复用一个回调队列；节点列表按当前库版本延迟投影，而不是每次访问重新展开 | 混合快慢受控节点、连续取消和重进；检查同一节点只测一次和历史样本条数 |
| 公网地址其中一路信息查询串行等待；搜索定时任务会延长离场对象寿命 | 三个既有请求同时发起，仅相同 IPv4 才附加对应 ASN；未增加服务商或持久缓存。搜索防抖不再持有离场对象，原 200 ms 不变 | 用 Network 模板核对三路各一次，后台取消；输入至结果延迟仍须实测 |
| ASN 请求使用另一套无响应体上限的读取流程 | 与 IP 快查共用 RIPEstat 流式读取；IP 16 KiB，ASN 64 KiB；失败/越界时停止传输，取消后不继续查 ASN。保留快查的会话和流量计数委托 | 用无 Content-Length、慢响应、成功的测试夹具验证；跨页面的在途请求合并未做 |
| 两个 W8 循环可写同一秒运行时间；重绘时频繁构造内存统计数组 | 同一秒不重复发布；内存采样的统计在写入时计算，未测流量不触发状态刷新；不改变采样频率或用户既有记录 | 在前台 W8 页和退出后的 60 s 对照唤醒次数，并确认 120 点滚动窗口 |

### Muse 页面适配：已确认的源码路径、不是设备结论

- `WallpaperLibraryViews.loadPreviews` 为所有缺失缩略图创建任务，保留原始字节，现有解码缓存还只按数量限制；缓存逐出和内存警告后，已存在的字节条目不一定会触发补图。用 ≥80 个缩略图，连续进入/返回、滚动并施加内存压力，对照峰值和缩略图恢复。后续拆出独立缩略图服务后，再由页面负责人接入按需解码、字节预算和补图；不在本批改视觉文件。
- `AuroraClassicPageHost` 与 `ContentView.dashboardDestination` 的重复卡片组装、嵌套导航和空缓存诊断的同步回退尚未整改。保留经典附件导入、暂存和分享契约；先用相同快照分别进诊断总览与工具直达，再定位具体成本。
- Liquid Glass 和动画：未测到可归因的 GPU 热点，不建议盲删材质。先在同一台设备、同一系统设置和交互路径对照 Hitches 的 Commit/Render/GPU 轨道；只把已复现的视图和录制位置交给 Muse。不要锁定 120 Hz。
- 本批不声称全量修复冷/热启动、长列表、跨页重复加载、CPU/GPU/内存或耗电，也不声称无泄漏。不同模式的诊断缓存仍由各根管理；从同一会话迁移时必须验证暂存、收藏、历史及备份不丢失。

## 可执行检查和 Instruments

```sh
node --test tests/core-performance-report.test.cjs
python3 -m unittest discover -s tests -p '*Tests.py' -v
swift test --package-path NetworkHubCore
xcodebuild test -project GestaltX.xcodeproj -scheme GestaltX \
  -destination 'platform=iOS Simulator,id=<simulator-UDID>' \
  -only-testing:GestaltXTests/HomeDiagnosticsCacheConcurrencyTests \
  -only-testing:GestaltXTests/SearchDebouncerTests \
  -only-testing:GestaltXTests/W5NetworkProbeTests \
  -only-testing:GestaltXTests/W8LiveChartsTests \
  -only-testing:GestaltXTests/AuroraDesignSystemTests \
  -only-testing:GestaltXTests/NetworkHubPlatformTests \
  -resultBundlePath /tmp/LilaShift-Core-Performance.xcresult
```

- Windows 本地实际运行：54 项 Python 仓库测试与 3 项对比报告测试通过；对照基线完成 Swift 源码语法树、路由、认证文件未改动及差异空白检查。Swift 语法树不是 Swift 编译。Swift/XCTest、iOS 构建、Instruments、真机和 IPA 均未执行。没有另启 Codemagic 或付费 Runner。
- 用同一设备、iOS、签名方式、Profile/Release 配置、透明度/动态效果/刷新模式、电源及网络，分别录制 5.4.0 RC（A/B 文档记作 `8762b8d`，由 Muse 最终核对完整 SHA）、B 批及最终 5.5.0 构建。每场景至少 5 次，同样的测试数据和网络夹具；保留每次原始 `.trace` 或 `.xcresult`。
- 冷启动用 App Launch，热回前台另录；Time Profiler 记录首页首次可点、五个 Tab 快速切换、搜索、进返回与备份/MG 入口。OS Signpost 子系统 `com.lilashift.performance` / `Core` 提供 `HomeDiagnostics`、`RefreshSubscriptions`、`MeasureNodes` 区间；这些标记刻意不含 IP、URL、订阅或设备 ID。当前未加 MetricKit 订阅器或 XCUITest 目标；手工走场景不等于 XCUITest。
- Animation Hitches、Allocations、Leaks、电源记录：做长列表滚动、预览拖动、30 次进出及前后台切换。用同一脚本验证保护门、后台重锁，以及备份/MG 暂存的读回结果。单列异常温度、电池模式、网络抖动，并保存失败轮次。
- 对比报告：按下面结构保存两个 JSON，执行 `node scripts/compare-core-performance.cjs baseline.json candidate.json`。模板中的空样本会被拒绝；填真实记录。报告给中位数、候选最差值和值变化，不代填验收结论。建议门槛分别为冷启动 -30%、页面打开 -40%、明显卡顿 -80%、峰值内存 -20%；请求重复和泄漏需单独证明为 0，不能用百分比代替。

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
