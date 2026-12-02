# OTA 数据目录说明

本目录是 LilaShift OTA 远程更新中心的静态数据草案，当前状态为 `draft-unpublished`，尚未正式发布。所有文档使用简体中文。

## 目录结构

```text
ota/
  manifest.json                 总清单：通道入口、资源索引、公告、功能开关、已撤回版本与签名公钥
  manifest.sig                  总清单签名占位文件（见下文）
  channels/
    stable.json                 稳定通道发布清单（OTAReleaseManifest）
    beta.json                   测试通道发布清单
    nightly.json                每夜通道发布清单
  resources/
    index.json                  资源索引：每个资源的版本、大小、SHA256 与下载地址
    network-rules.json          网络规则摘要种子，来源：GestaltX/ProxyRuleGenerator.swift
    device-database.json        设备数据库，来源：GestaltX/WallpaperLibrary.swift 设备分辨率表
    wallpapers.json             壁纸索引结构（壁纸二进制不经 OTA 分发，items 为空并附说明）
    compatibility.json          兼容矩阵摘要，来源：GestaltX/CompatibilityMatrix.swift
  announcements/
    index.json                  公告列表
  features/
    flags.json                  功能开关列表
  history/
    releases.json               历史发布记录（当前仅收录已核实的 5.1.2）
  security/
    revoked-versions.json       已撤回版本列表
```

## 每类文件的要点

### 总清单 manifest.json

字段：`schemaVersion`（当前 1）、`sequence`（单调递增序号，防重放）、`generatedAt`、`channels`（通道名、版本、构建号与通道清单地址）、`resourceIndexURL`、`announcementsURL`、`featureFlagsURL`、`revokedVersionsURL`、`signing`（算法 Ed25519、keyID 与公钥）、`status`。

### 通道清单 channels/*.json

结构为 `OTAReleaseManifest`：`schemaVersion`、`sequence`、`version`、`buildNumber`、`channel`（与文件名一致）、`releaseDate`、`minimumIOS`、`minimumSupportedVersion`、`downloadURL`、`fileSize`、`sha256`、`signature`、`keyID`、`changelog`（`zh` 与 `en` 双语数组）、`rolloutPercentage`（0 到 100）、`revoked`、`resourceManifestURL`、`status`。

### 资源文件 resources/*.json

每个资源文件包含 `schemaVersion`、`resource`、`version` 与 `source`（注明仓库内来源文件），正文规模小而真实，不收录未经核查的内容。资源索引 `resources/index.json` 中的 `fileSize` 与 `sha256` 是对应文件的真实字节数与真实 SHA256，文件内容变化后必须重新计算并更新索引。

### 公告、功能开关、历史与撤回

- `announcements/index.json`：公告含 `id`、`type`、`severity`、双语 `title` 与 `body`、`publishedAt`、`expiresAt`（可为 null）、`relatedVersion`、`dismissible`、`enabled`。草案公告的 `enabled` 为 false，客户端不会展示。
- `features/flags.json`：开关含 `key`、`enabled`、`minimumIOS`、`minimumClientVersion`、`rolloutPercentage`，后三项可为 null 表示不限制。
- `history/releases.json`：仅收录已核实的历史版本，不要补写未经核实的版本。
- `security/revoked-versions.json`：`revoked` 为已撤回版本数组，草案为空。

## 签名、防重放与防降级规则

- 签名算法为 Ed25519，当前密钥标识 `keyID` 为 `ota-2026-01`，公钥写在总清单的 `signing.publicKey` 中，客户端内置同一公钥用于验签。
- 客户端在信任任何清单前必须先验签，再校验文件的 SHA256 与大小；验签失败、哈希不符、地址不在白名单内，一律拒绝并保留本地旧数据。
- 防重放：每份带序号的清单都有 `sequence`。客户端记录已见过的最高序号，序号不大于已记录值的清单一律拒绝。
- 防降级：远端版本不高于当前已安装版本时不提示更新；`minimumSupportedVersion` 用于判断当前版本是否过旧；已撤回版本通过 `revoked` 与撤回列表触发撤回警告。
- 灰度发布：按安装标识做稳定分桶，同一设备多次计算结果一致；`rolloutPercentage` 为 0 时无人命中，为 100 时全部命中。

## 草案占位字段说明

通道清单中的 `fileSize` 为 0、`sha256` 与 `signature` 为空字符串，是发布时才填充的占位值。客户端校验会拒绝未签名的草案清单，这是预期行为，不是数据损坏。`manifest.sig` 同样是占位文件，正式签名由发布流程签发后替换。

## 发布时填充流程

1. 构建正式安装包，得到真实 `fileSize` 与 `sha256`。
2. 把版本号、构建号、发布日期、下载地址、双语更新日志与灰度比例写入对应通道清单。
3. 发布流程使用保存在 GitHub Secret 中的 `OTA_SIGNING_PRIVATE_KEY` 对总清单与各通道清单签名，把签名写入 `signature` 字段与 `manifest.sig`。私钥不进仓库。
4. 递增 `sequence`，更新资源索引中的真实 `fileSize` 与 `sha256`。
5. 把 `status` 从 `draft-unpublished` 改为已发布状态后再合并发布。

## 独立域名迁移方法

迁移到独立域名时，只需改两处：客户端配置 `OTAConfig.baseURL`，以及本目录各清单内的绝对地址（总清单、通道清单、资源索引中的 `url` 等字段）。文件相对结构保持不变，不要只改其中一处。
