# Aurora Pro 5.5.0 · 首个集成验证候选

> [5.5.0 工程记录](engineering/5.5.0/README.md) · 下文记录早期双模式、双安装包的构建安排。后续采用了 [Aurora 单界面、单安装包方案](AURORA_55_UNIFIED_RELEASE.md)。

## 源码继承

该候选从 Muse 冻结提交 `7233699a1072226cf18ed3b2e9662d65656e5f0f` 继续开发；父提交是 Muse 的 `0cdec7fa` 和 PR #42 的 `5b6f76a4`。#36、#37、#38、#40、#41、#42 都已经是 Git 祖先；不重新合并 Draft。#39 的 D-07 文档内容已在集成中，最终交接与分工记录保留在 [Muse 的交接提交](https://github.com/fafa888uk/LilaShift-3.0/blob/fbf97d6115883c38659cb97cf101a1a96304a5e3/docs/engineering/5.5.0/FINAL_HANDOVER_TO_CODEX.md)。

旧 `docs/AURORA_55_ROOT_HANDOFF.patch` 保留作证据，**不可重放**：在 `0cdec7fa` 上实际无法应用；`7233699a` 已手工接入其中的导航及会话逻辑。重做自动合并即使退出 0，也会重复定义 `AppDocumentSessionKey`。

## 本批源码与验收边界

| 实际处理 | 验收范围 |
| --- | --- |
| 会话隔离 | 保持 App 的单一 `StateObject` 会话身份，持有类不跨 Actor 访问可变数据；内部文档、诊断以及启动任务都由 MainActor 管理。备份索引并发入口共享同一个任务；显式读取、鉴权、加密存储与备份写入不改。 |
| 根观察及暂存 | 两个根由环境选择同一会话，再直接观察它提供的文档及诊断对象。测试/预览无根会话时独立持有。没有把 Actor 服务当作同步默认参数，也不靠 fallback 发布通知。 |
| 重复导航 | 保留 62 个历史入口、58 个规范目的地、4 个兼容别名。五 Tab 值路径、快捷指令/分享进入保护 Hub、搜索/收藏/最近使用均不再重复接线。Aurora 侧实际已经用 `SharedDashboardDestination(.aurora)`，不另造页面。全应用逐层真机巡检尚未执行。 |
| 原生玻璃与状态 | 保留现有普通模式的 iOS 26 原生玻璃与品牌令牌；低电量/严重热状态切换为轻量背景和控件反馈，尊重减少透明度/减少动态效果。iOS 26 玻璃以身份效果替换材质，不替换卡片内容的 SwiftUI 身份。未逐页重做视觉、未测 GPU 或帧率。 |
| 语言与 DVT 真实性 | 两版设置一致地进入 iOS 的 LilaShift 应用设置；只有 iOS 提供「首选语言」时由用户在那里切换。不会伪装应用内实时语言切换。DVT 离开有效会话后不再显示上一轮确认成功；**不声称解决 D-01 一分钟复位**，未改变后台权限、配对或传输机制。 |
| 性能 | 复用既有图片、节点、日志和搜索夹具；保留请求合并、节点异步投影、图库补图及取消。没有新增性能数字；不能把脚本运行时间当成 iOS 性能。 |

## 构建计划（由 Muse 统一调度）

- 在 PR 给出的**实际候选 SHA**运行仓库现有 `lilashift-ios`，保留完整日志和 `.xcresult`。不重复构建、不开新付费额度。
- 先跑普通 `swift test --package-path NetworkHubCore --force-resolved-versions`（macOS 13 下限已在基线）；再跑 `GestaltXTests`，关注 `ModuleBoundaryTests`、`AuroraDesignSystemTests`、`DashboardV3NavigationTests`、`Stage8AcceptanceTests` 及图库 Xcode 测试目标实际含测试的清单。
- 构建 #18 的源码是 **0cdec7fa** 不是本 PR；无论其结果怎样，不可记为当前源码通过。当前 Windows 的 Swift 语法树检查也不是本 PR Swift 编译/XCTest。
- 独立版是同一源码的**单独身份投影**，不能覆盖原版分支。若采用交付的独立版构建输入，必须记录两份各自准确的 git SHA、版本和 IPA SHA256；App Group / 分享扩展及证书核验以实际 IPA 为准。未经真机验收不发布，OTA beta/stable 不在本次改动中。

## 真机验收顺序

1. 双装：原版 `com.huami.gestultx` 与独立版 `com.fafa.lilashift.aurora` 分别运行，分享、钥匙串和 App Group 数据不串扰。
2. 双根：输入暂存后切换经典/Aurora 再切回，复核同一文档、备份列表、诊断刷新、错误弹窗及恢复提示。快捷指令、分享、快速退回后再进保护 Hub；后台重锁仍生效。
3. 图库与列表：80 图修复、滚出再返回、缓存逐出与原图导出；15,000 节点查询、测速中滚动、离场取消；20,000 条日志筛选和快速搜索。使用隔离数据，依性能夹具文档逐项记录原始样本。
4. 界面：浅色、深色、减少透明度、减少动态效果、低电量、高热状态、Dynamic Type、VoiceOver；开关视觉降级时保留当前 Tab、表单及编辑状态。
5. 配对/开发者模拟：以设备授权范围验证配对及状态真伪。D-01 单独记录 1/5/10/30/60 分钟观测；未定位真实根因前不声明通过。
6. 发布状态与 OTA 单独验收：确认实际 beta 通道、原版/独立版包及校验和；当前不创建 Release，不更新 beta/stable。
