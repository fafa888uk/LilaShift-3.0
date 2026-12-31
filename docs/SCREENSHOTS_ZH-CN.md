# 紫序 LilaShift — 截图素材审计（5.1.2 文档升级）

[返回主页](../README_ZH-CN.md) · [下载最新正式版](https://github.com/fafa888uk/LilaShift-3.0/releases/latest) · [完整功能手册](FEATURES_ZH-CN.md) · [Telegram 官方更新频道](https://t.me/LilaShiftUpdates)

审计时间：2026-12-01。审计方法：通过 GitHub 官方接口（`search_code` / `get_file_contents`）逐项核对仓库 `fafa888uk/LilaShift-3.0` 的 `main` 分支（提交 `f4a9638f4cb728c62f2be3c017ffd8f3c0435af4`）实际存在的文件；只记录真实存在的路径，不推测、不补造。

## 结论

**仓库内暂无可公开的已审核运行截图。** `docs/` 目录下全部为 Markdown 文档，没有任何图片文件；仓库内真实存在的图片只有应用图标类资源与测试快照夹具（见下表）。因此三语 README 的截图章节只放 AppIcon，并链接到本审计页，不放任何运行画面。

- 禁止事项已遵守：没有伪造截图、没有编造图片路径、没有把设计效果图冒充真实运行画面。
- 聊天中出现过的用户真机截图（位于本地 `~/workspace/user/media_library/`，不在仓库内）未经逐张隐私检查，**不引用进 README 或任何公开文档**。

## 仓库内真实存在的图片（main 分支）

| 路径 | 来源 / 性质 | 隐私检查结论 | 可否用于主页 |
| --- | --- | --- | --- |
| `LilaShift/Assets.xcassets/AppIcon.appiconset/AppIcon.png` | 当前版本真实 AppIcon（已实际下载核验，blob SHA `3977eab208d03abfa82f50917ce90d22a9301294`） | 品牌图标，不含个人信息 | ✅ 可用，现行三语 README 已引用，本次保留 |
| `LilaShift/Assets.xcassets/AppMark.imageset/AppMark.png` | App 内品牌标记资源 | 品牌图形，不含个人信息 | ⚠️ 可用但与 AppIcon 视觉重复，主页不重复使用 |
| `LilaShift/Assets.xcassets/GitHubMark.imageset/GitHubMark.svg` | App 内 GitHub 标记（SVG） | 品牌图形，不含个人信息 | ⚠️ 仅为图标资源，不是软件截图，主页不作截图使用 |
| `tests/__Snapshots__/DashboardV3SnapshotTests/*.png`（12 张，约 1.9–3.3 MB/张） | Swift  snapshot 测试夹具：模拟器渲染、填充测试数据的页面快照（首页、AI、eSIM 地区、Siri AI 模式、预设、恢复、诊断、工具、解锁等目的地页） | 测试夹具数据，未逐张做公开用途隐私检查；且为测试渲染而非正式运行截图 | ❌ 不用于主页。仅可作为测试证据在测试文档中引用，并须注明"模拟器测试快照、测试数据" |
| `tests/__Snapshots__/ViewSnapshotTests/*.png`（8 张，约 0.3–0.84 MB/张） | 卡片级 snapshot 测试夹具（个性化中心、预设目录、智能故障诊断、系统健康评分卡片，各含 populated / unread 两态） | 同上，未逐张做公开用途隐私检查 | ❌ 不用于主页，理由同上 |
| `tests/__Snapshots__/ViewSnapshotTests/*.txt`（5 个） | 文本型快照（电池、缓存条目、连接状态），非图片 | 不适用 | ❌ 不是图片素材 |

## 仓库内不存在的图片（核对后确认）

- `docs/` 下没有任何 `.png` / `.jpg` / `.jpeg` / `.gif` / `.svg` 截图文件（19 个文件全部为 `.md`）。
- 仓库代码搜索 `extension:png`、`extension:jpg` 均无独立截图目录结果；不存在 `screenshots/`、`docs/images/` 等截图目录。
- 没有深色 / 浅色模式对照图、没有宣传封面图、没有 DVT / IPA 审计 / 网络诊断 / 壁纸工坊等页面的已审核运行截图。

## 后续补图要求（补图时必须遵守）

1. 来源必须可追溯：用户真机截图、模拟器截图或已审核测试快照，并在图注中注明来源类型。
2. 隐私检查后才能公开：不得出现序列号、UDID、IMEI、Apple ID、真实配对文件、网络密钥、真实 IP 等个人信息。
3. 已知问题不得用截图掩盖：IPA 安全审计页在 5.1.2 真机为空白（已定位、后续热修），在热修版本发布并验证前，不得放该页的"正常运行"截图。
4. 统一尺寸与压缩后再入库，避免主页加载过慢；文件名与路径以实际入库为准，文档只引用已入库路径。

[返回主页](../README_ZH-CN.md) · [下载最新正式版](https://github.com/fafa888uk/LilaShift-3.0/releases/latest) · [安装教程](INSTALL_ZH-CN.md) · [Telegram 官方更新频道](https://t.me/LilaShiftUpdates)
