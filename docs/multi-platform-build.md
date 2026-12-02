# 多平台免费编译与自动发布系统 — 接入与维护说明

> 基线：main HEAD `626dcde84a7420488cefd87b08db2b0d7feb81e6`（2026-12-02 核查）。
> 本系统是纯编译基础设施升级：不改业务功能、UI、版本号与正式发布内容；
> 独立分支 `ci/multi-platform-build` 开发，PR 交 OTA 整合线评审后合入。

## 架构与单一配置源

- 唯一工具链/项目配置源：`ci/build-config.json`（Xcode 固定版本 26.0、scheme、Bundle ID、
  打包脚本、签名方式、各平台机器档位与免费政策锁）。所有平台 yaml 只引用/对齐它，
  所有平台编译同一个 Commit SHA、跑同一套测试、复用同一个打包脚本
  `.github/scripts/build-ipa.sh`、过同一道门禁 `tools/build-orchestrator/verify_release.py`。
- 四条通道：
  1. **GitHub Actions（主）**：现有 build / tests / swiftlint / licenses 工作流，
     本次增加 docs-only 路径过滤与 SPM/DerivedData 缓存；`ci-control.yml` 提供
     `workflow_dispatch` 统一入口，`platform` 参数支持 AUTO / GITHUB / CODEMAGIC /
     AZURE / SELF_HOSTED 五种模式（AUTO/手动指定双模式）。
  2. **Codemagic（免费备用）**：仓库根 `codemagic.yaml`，`mac_mini_m2` 锁定，
     个人免费账户每月 500 分钟 M2；禁止启用 Billing、禁止 Team、禁止 M4 档
     （yaml 与 build-config.json 双重锁定，配置中无任何付费项）。**自动触发已
     关闭**：`triggering` 不定义任何 events（按 Codemagic 官方文档，未定义
     events 时只能手动启动构建），构建只能由调度中心通过 Codemagic API 手动
     触发，或在控制台 Start new build 手动触发；push / PR / tag 不会自动构建。
     Xcode 固定 26.0（`environment.xcode: 26.0`），与 GitHub / Azure 对齐。
  3. **Azure Pipelines（第二备用，默认禁用/待授权）**：仓库根 `azure-pipelines.yml`，
     变量开关默认 false。免费额度（私有项目 1 并行 job / 1800 分钟每月）需先把
     Azure DevOps 组织关联 Azure 订阅才授予；用户完成账户授权前保持禁用。
  4. **Self-hosted Runner（仅预留）**：调度中心含 `self_hosted` provider 占位；
     未来自备 Mac 时用 labels `self-hosted, macOS, lilashift` 注册 Runner，
     并在 build-config.json 中打开开关即可，本期不启用。

## 调度中心（tools/build-orchestrator）

- `orchestrator.py`：三平台 API、排队检测（默认 >300 秒才评估备用，config 可调）、
  额度检测、故障切换、去重、持久化发布锁（flock + state.json 落盘，跨进程）、
  自动重试、构建历史、JSONL 结构化日志（自动脱敏）、健康检查、控制中心
  （`status` 输出 JSON + 静态 HTML：平台在线状态、排队、剩余额度、编译记录、错误）。
- 硬规则（代码强制）：额度未知不触发第三方编译；代码/测试失败不切换平台掩盖；
  取消冗余任务只允许取消本调度中心登记过的 run，且 workflow 名 + head SHA +
  provider + run id 四重匹配，严禁误取消 Codex/Muse/人工任务。
- 凭据只走环境变量（`GITHUB_TOKEN` / `CODEMAGIC_API_TOKEN` / `AZURE_DEVOPS_TOKEN`），
  不写入仓库、日志与发布附件。

## coconut 部署（隔离方案，待部署）

本期实测：执行环境无 prized 客户端且 WireGuard 隧道连接被重置，**未部署、未改动
coconut 任何现有服务**。部署时执行 `tools/build-orchestrator/install/install.sh <版本>`，
隔离方式：专用系统用户 `lilashift-ci`、独立目录 `/opt/lilashift-ci`（版本化 releases +
current 指针）、独立配置 `/etc/lilashift-ci/`、独立数据 `/var/lib/lilashift-ci`、
独立 systemd unit `lilashift-ci.service`（ProtectSystem=strict、只写自身状态目录）；
不修改 sing-box、WireGuard 与其他服务的文件/配置/端口。调度中心只需出站 HTTPS
调 API，与 coconut 无公网入站的限制不冲突。升级 `upgrade.sh`、回滚 `rollback.sh`、
卸载 `uninstall.sh` 均已在本地沙箱实测全流程。

## 用户待办清单（仅账户本人事项，集中一份）

1. **Codemagic（账户注册与仓库关联已完成，2026-12-02）**：个人免费账户已注册、
   仓库已关联、App ID 已取得、Billing 未启用、免费额度 500 分钟/月未使用。
   剩余仅两项：把 App ID 填入调度中心配置、API Token 存入 GitHub 仓库 Secret
   `CODEMAGIC_API_TOKEN`（或 coconut 的 `/etc/lilashift-ci/orchestrator.env`）。
   自动触发已关闭，触发只能经调度中心 API，或 GitHub Actions 页面 →
   `CI Control (Multi-Platform Dispatch)` → Run workflow → platform 选 CODEMAGIC。
2. **Azure（可选，第二备用）**：注册 Microsoft 账户 → 创建 Azure DevOps 组织 →
   关联 Azure 订阅以申请免费并行额度（1800 分钟/月）→ 关联 GitHub 仓库 →
   把项目变量 `lilashiftAzureEnabled` 设为 true。未完成前通道保持禁用。
3. **工作流文件落位（如 PR 中工作流未能经 API 推送）**：按 PR 说明用 GitHub 网页
   编辑器把 `ci-control.yml` 与三处工作流改动粘贴落位（沿用本仓库既有惯例）。

## 复用于其他项目（例：DualAgent）

调度中心与门禁不硬编码紫序：项目参数全部来自 `--project-config` 指向的 JSON。
示例：`tools/build-orchestrator/examples/dualagent.config.json`。复用步骤：
复制示例改 repo/Bundle ID/scheme/打包脚本 → 在目标仓库放一份 codemagic.yaml
（改 workflow 名与脚本路径）→ 调度中心命令加 `--project-config <文件>` 即可。

## 维护说明

- Xcode 版本固定为 26.0，单一来源 `ci/build-config.json` 的
  `toolchain.xcodeVersion`；各平台已对齐（GitHub `xcode-version: "26.0"`、
  Codemagic `xcode: 26.0`、Azure `xcode-select` 到 `Xcode_26.0.app`）。
  升级 Xcode 时只改 build-config.json 并同步各平台 yaml，禁止使用
  `latest` / `latest-stable`，避免各平台漂移到不同版本。
- 阈值改 `tools/build-orchestrator/config.json`：`queueThresholdSeconds`（排队阈值）、
  `maxRetries`、`quotaReserveMinutes`（额度保留）、`fallbackOrder`。
- Codemagic 额度台账：平台无公开剩余额度 API，调度中心默认视额度为未知而不触发；
  每月在 Codemagic 控制台核对已用分钟后，把本月已用值写入配置
  `codemagicUsedMinutes` 才允许自动切换（保守策略，宁可等待不盲触）。
- 每次发布后核对：Release 附件可下载 → 再走 OTA 正式流程更新清单并签名；
  本系统只生成 `ota-draft.json` 草稿，永不直接改写 `ota/` 正式清单、永不覆盖正式版。
