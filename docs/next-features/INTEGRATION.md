# 紫序下一版三功能集成说明（2026-12-12）

## 现状核实（integration/aurora-5.5.2 @ 0d58a3c，只读）
- GPX 导入/导出已存在：`LilaShift/LocationShared/GPXCodec.swift`（483 行），不重复开发。
- 路线播放不存在：`DVTLocationViewModel.swift:666` 明示 "route playback does not exist"，多点 GPX 被拒绝。
- 网络探针已存在：`W5NetworkProbe.swift`（ping/traceroute），缺归因逻辑。
- OTA 中心只管紫序自身更新，缺侧载应用更新追踪。
- 上游许可证：Locus MIT、IPA-Watch MIT（2026-12-12 GitHub API 核实）；本目录为原创实现，未复制上游代码，Echoes 只借鉴 Doctor 归因思路。

## 本目录交付（独立模块，未入仓）
- `Location/RoutePlaybackEngine.swift`：路线播放状态机（once/loop/pingPong、速度预设、seek、heading）+ 摇杆移动器（死区、向量→方位角），复用现有 `RoutePoint/RouteGeometry` 接口（已按源码签名对齐）。
- `Location/JoystickView.swift`：Liquid Glass 材质摇杆，VoiceOver 标签。
- `NetworkDoctor/NetworkDoctor.swift`：证据→判定决策树（DNS 失败/污染、IP 不可达、TCP 阻断、SNI 过滤、TLS 失败、HTTP 失败、健康），探针顺序表。
- `SideloadUpdates/SideloadUpdateTracker.swift`：GitHub Release + AltStore 源解析、stable/beta 渠道过滤、版本比较、IPA 资产挑选、通知文案。
- `Tests/NextFeaturesTests.swift`：三模块 XCTest（播放完成/循环/往返、摇杆死区、SNI/DNS 判定、渠道过滤）。

## 集成步骤（需用户批准处理仓库后执行）
1. 自 `integration/aurora-5.5.2` 切独立分支 `feature/next-location-doctor-updates`。
2. 文件落位：RoutePlaybackEngine+JoystickView → `LilaShift/DVTPort/UI/`；NetworkDoctor → `LilaShift/`；SideloadUpdateTracker → `LilaShift/OTA/`；测试 → `tests/`。确认 pbxproj 文件引用方式（同步组或手动加引用）。
3. 接线：DVTLocationViewModel 增加播放/摇杆模式（timer tick → 现有模拟位置应用路径）；GPX 多点导入改走播放引擎；NetworkCheckView 增加 Doctor 入口（探针执行层接 W5 pinger + NWConnection TCP/TLS + DoH）；OTAUpdateCenter 增加侧载追踪页（TrackedApp 持久化 + UNUserNotificationCenter）。
4. 本地化：新增 doctor.verdict.*/advice.* 及摇杆/播放/追踪词条（zh-Hans 100%）。
5. GitHub Actions 跑 Swift Tests 回归；D-30 main 快照问题与本分支无关，不重录参考图。
6. 真机验收后才可标正式/三联动（铁律）。

## 待真机验收项
- 摇杆移动与路线播放时模拟位置连续更新、停止后恢复真实定位。
- Doctor 对已知 SNI 过滤/污染域名判定正确。
- 侧载更新通知送达、点按跳转签名器路径。
