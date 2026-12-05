# 5.5.0 集成顺序

## 分支关系（2026-12-03 实查）

- main = 8762b8dc（5.4.0 已合并）。
- feature/5.5.0-aurora-pro = f3d3fd7a（基线 + D-06 设备信息修复）。
- codex/5.5.0-aurora-batch-a = 75a23589（PR #36，领先基线 1 提交）。
- codex/5.5.0-aurora-batch-b = f34be146（PR #37，叠在 A 批之上）。
- muse/5.5.0-product-ui = 自 f3d3fd7a 切出（产品/UI 独立开发）。

## 集成流程

1. 各分支独立推进；Codex 通过 PR 与交接报告提交，Muse 通过 muse/5.5.0-product-ui 提交。
2. 最终建立 integration/5.5.0-aurora-pro，按提交关系处理 PR #36/#37 的叠加依赖，避免重复引入同一提交。
3. 集成顺序：先底层路由与服务（Codex 成果），再适配 UI 与产品功能（Muse 成果），最后版本号与发布配置。
4. 集成后检查：功能回退、页面重复、状态管理冲突、性能退化；全量编译 + 全量测试 + 回归通过后才合并 main 并发布测试版。

## 交接记录

- 2026-12-03：Muse 建立 muse/5.5.0-product-ui 与本协作目录；构建调度权统一归 Muse（构建 #14 为 A 批验证，单独进行）。
