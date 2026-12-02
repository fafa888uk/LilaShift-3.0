# LilaShift OTA · 管理员后台操作教程

本文面向仓库管理员，说明 LilaShift Admin Center 的登录方式、每类管理操作的真实执行路径与审计方法。内容与当前实现一致：当前 OTA 数据仍为草案状态（`draft-unpublished`），正式发布前请先完成 OTA-RELEASE.md 的发布流程。

## 1. 后台地址与登录方式

- 后台是一个纯静态页面，源码在仓库 `docs/admin/`（`index.html` + `app.js` + `style.css`，无构建步骤），随 GitHub Pages 一起托管，地址为站点的 `docs/admin/` 路径。
- **没有自建账号和密码。** 管理身份就是 GitHub 账号：只有仓库协作者（具备运行 Actions 的权限）才能触发管理与发布工作流。打开后台页面本身不需要登录，页面只展示公开的 OTA 数据与操作入口；真正执行操作时跳转到 GitHub，由 GitHub 完成身份认证与权限校验。
- 后台页面**不会直接执行任何发布操作**。所有操作都通过 GitHub Actions 的 `workflow_dispatch` 手动触发完成，页面上的按钮只是带说明的跳转链接。
- 页面提供一个「临时 Token 模式」用于向 GitHub API 核对身份：Token 只保存在页面内存中，关闭页面即消失，不写入 localStorage、Cookie 或任何文件。**默认不要使用它**，优先用工作流方式；如确需使用，请用有效期短、仅限本仓库的细粒度 Token 并在使用后立即撤销。

## 2. 前提：工作流文件必须先就位

受 GitHub App 权限限制，`.github/workflows/` 下的新工作流无法通过 API 推送，必须由账号所有者用自己的 GitHub 登录在网页端推送（或给 Meta Muse AI 应用补授 Workflows 权限）。需要就位的两个工作流：

- `ota-admin.yml`：管理操作（发布公告、撤回版本、设置灰度、暂停通道）。
- `ota-release.yml`：正式发布（构建、测试、签名、创建 Release、更新通道清单）。

草案文件在本工作区与仓库文档中均有说明；在它们被推送到 `.github/workflows/` 之前，后台里的操作链接会返回 404，管理操作无法执行，请勿把草案当作已上线流程。

## 3. 状态总览怎么看

后台首页通过 fetch 读取同站的 OTA 数据并展示：

- `ota/manifest.json`：总序号、状态、签名算法与 keyID。
- `ota/channels/stable.json` / `beta.json` / `nightly.json`：各通道当前版本、Build、状态、灰度百分比与撤回标记。
- `ota/resources/index.json`：远程资源清单与各自版本。
- `ota/announcements/index.json`：公告总数与启用数。
- `ota/features/flags.json`：功能开关状态。
- `ota/security/revoked-versions.json`：已撤回版本列表。
- `ota/history/releases.json`：发布历史表。

数据基址优先使用相对路径 `../../ota/`（按 Pages 部署结构：站点根为仓库根、管理页位于 `docs/admin/`），失败时回退到官方 Pages 绝对地址。页面顶部会显示实际使用的数据基址。

## 4. 每类操作的执行方法

所有工作流操作路径一致：GitHub 仓库 → Actions → 选择对应工作流 → Run workflow → 按说明填写输入 → 运行。运行结束后，工作流会把数据修改提交回仓库；客户端在下一次检查时拉取到新数据。

### 4.1 发布新版本清单

走 OTA-RELEASE.md 的完整发布流程（`ota-release.yml`），不要手工改通道 JSON：发布工作流负责递增 `sequence`、写入真实文件大小与 SHA256、用保存在 GitHub Secret 的 `OTA_SIGNING_PRIVATE_KEY` 签名，并把通道清单的 `status` 从草案改为已发布。

### 4.2 更新通道指针

通道指针（每个通道当前指向哪个版本）同样由发布工作流在发布成功后统一更新。只调整某个通道时，在发布工作流输入中只选该通道。手工改通道 JSON 会导致序号与签名不一致，被客户端拒绝。

### 4.3 发布公告

运行 `ota-admin.yml`，`action` 选择 `publish-announcement`，`announcement_json` 填入单个公告对象：

```json
{
  "id": "example-1",
  "type": "release",
  "severity": "info",
  "title": {"zh": "标题", "en": "Title"},
  "body": {"zh": "正文", "en": "Body"},
  "publishedAt": "2026-12-02T00:00:00Z",
  "expiresAt": null,
  "relatedVersion": "5.3.0",
  "dismissible": true,
  "enabled": true
}
```

同 `id` 的公告会被替换，可用于修订。安全类公告（`severity` 高）即使被用户关闭，客户端仍会保留展示，不要用普通公告冒充安全公告。

### 4.4 下线公告

重新运行 `publish-announcement`，提交同 `id` 公告并把 `enabled` 改为 `false`（或把 `expiresAt` 改为过去时间）。客户端下次拉取后停止展示；用户本机的已读记录不会被远程删除。

### 4.5 撤回版本

运行 `ota-admin.yml`，`action` 选择 `revoke-version`，`version` 填版本号。工作流把该版本写入 `ota/security/revoked-versions.json` 并标记对应通道清单。撤回是严肃操作：客户端会向仍在使用该版本的用户显示撤回警告。执行前请再次核对版本号，撤回记录会永久留在审计历史中。

### 4.6 暂停版本分发

运行 `ota-admin.yml`，`action` 选择 `pause-channel`，`version` 填目标版本。暂停后该版本不再向新设备分发；恢复需要再次运行工作流或提交恢复提交，两种方式都会留下审计记录。

### 4.7 调整灰度百分比

运行 `ota-admin.yml`，`action` 选择 `set-rollout`，`version` 填目标版本，`rollout` 填 0–100 的整数。灰度按匿名本地分组稳定分桶，同一设备多次计算结果一致。把灰度调到 0 等同于暂停分发。

### 4.8 更新功能开关

目前没有专用工作流动作。直接编辑 `ota/features/flags.json` 并走 Pull Request 合并：每个开关包含 `key`、`enabled`、`minimumIOS`、`minimumClientVersion`、`rolloutPercentage`（后三项可为 null 表示不限制）。涉及高风险功能的开关不要默认开启；PR 合并记录即审计记录。

### 4.9 回滚资源版本

见 OTA-RESOURCES.md 第 5 节：对坏提交做 revert 并走 PR 合并。不要只改 `resources/index.json` 的哈希而不改文件本体。

## 5. 审计与发布历史

- 后台「发布历史」读取 `ota/history/releases.json` 展示。
- 操作审计来自 GitHub 本身，不来自本页：Actions 运行记录（谁、何时、运行了哪个工作流、输入参数）与 `ota/` 目录的提交历史（每次变更的提交者与差异）。两者互相印证，管理员也无法在本页篡改。
- 每次管理操作后，请到 Actions 页面确认运行成功，并抽查对应提交的差异是否符合预期。

## 6. 安全红线

- 私钥 `OTA_SIGNING_PRIVATE_KEY` 只存 GitHub Secrets，绝不写入仓库、前端代码、IPA 或聊天记录。密钥轮换与撤销见 SECURITY.md 的 OTA 一节。
- 不要在公开 Issue 或 PR 中粘贴任何 Token、私钥或签名文件内容。
- 后台页面是公开静态页，不要在其中加入任何只对管理员可见的敏感信息。
