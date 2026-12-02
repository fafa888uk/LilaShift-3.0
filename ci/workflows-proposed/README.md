# 待落位工作流文件（网页端操作说明）

本目录是 `.github/workflows/` 目标文件的完整副本。因 GitHub App / API 令牌均无
Workflows 权限（推送时返回 403 Resource not accessible by integration），这些文件
无法经 API 写入 `.github/workflows/`，需用 GitHub 网页编辑器落位（本仓库既有惯例）：

1. `ci-control.yml` → 新建 `.github/workflows/ci-control.yml`，内容与本目录同名文件一致。
2. `build.yml` → 覆盖 `.github/workflows/build.yml`（改动：push/PR 增加 docs-only
   paths-ignore；新增 SPM/DerivedData 缓存步骤；其余与 main 原文件逐字一致）。
3. `run-swift-tests.yml` / `swiftlint.yml` → 覆盖同名文件（改动仅为增加 paths-ignore）。

落位后删除本目录即可。落位前，仓库根的 codemagic.yaml、azure-pipelines.yml 与
tools/build-orchestrator 不受影响，可独立评审与使用。
