# 紫序 5.5.0 · 分支与集成顺序

2026-12-03 · [工程记录](README.md) · [文件分工](FILE_OWNERSHIP.md)

## 当时的分支

| 分支 | 基线或提交 | 内容 |
| :-- | :-- | :-- |
| `main` | `8762b8dc` | 已合入 5.4.0 |
| `feature/5.5.0-aurora-pro` | `f3d3fd7a` | 5.5.0 基线和 D-06 设备信息修复 |
| `codex/5.5.0-aurora-batch-a` | `75a23589` | [PR #36](https://github.com/fafa888uk/LilaShift-3.0/pull/36)，基线之后的第一个提交 |
| `codex/5.5.0-aurora-batch-b` | `f34be146` | [PR #37](https://github.com/fafa888uk/LilaShift-3.0/pull/37)，基于 A 批 |
| `muse/5.5.0-product-ui` | 从 `f3d3fd7a` 切出 | 产品功能与界面 |

## 集成计划

1. 以 `integration/5.5.0-aurora-pro` 为目标，先检查提交关系。B 批已经包含 A 批，合并时避免重复引入。
2. 先接入路由和服务，再适配产品功能与界面。版本号和发布配置放在最后。
3. 重点复查功能回退、页面重复、状态冲突和性能变化。合入 `main` 和发布测试版的前提是完成全量编译、测试与回归。

## 当天记录

Codex 通过 PR 和交接记录提供底层改动；Muse 建立产品分支及本目录，负责集中调度构建。构建 #14 单独验证 A 批，不代表最终集成结果。
