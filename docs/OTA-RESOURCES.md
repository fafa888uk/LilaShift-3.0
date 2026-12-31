# LilaShift OTA · 远程资源更新教程

本文说明 OTA 远程资源中心的数据结构、更新方法与回滚流程，与 `ota/resources/` 的真实文件和客户端资源引擎实现一致。

## 1. 资源是什么

远程资源是无需重新发版即可更新的小体积数据，托管在仓库 `ota/` 目录并经 GitHub Pages 分发。客户端在「设置 → 远程资源中心」查看与更新。资源只允许数据、静态资源和预定义配置，**不允许**下发可执行代码、动态库或任意脚本。

当前资源索引（`ota/resources/index.json`）共 12 项：

| 资源 id | 内容 | 仓库内来源 |
| --- | --- | --- |
| network-rules | 网络分流规则摘要 | LilaShift/ProxyRuleGenerator.swift |
| device-database | 设备数据库 | LilaShift/WallpaperLibrary.swift 设备分辨率表 |
| wallpapers | 壁纸索引结构（不分发壁纸二进制） | 结构定义 |
| compatibility | iOS 兼容矩阵摘要 | LilaShift/CompatibilityMatrix.swift |
| dns-templates | DNS 模板（fake-ip-filter 名单） | ProxyRuleGenerator 的 Stash 覆盖 |
| ad-rules | 广告过滤规则结构（仅占位示例，无真实广告域名） | ProxyRuleGenerator 规则语法 |
| mg-keys | MG 键名数据库摘要 | LilaShift/MGDatabaseSeed.swift、MGKeyChineseNames.swift |
| tutorials | 功能使用教程索引 | docs/ 现有教程文档 |
| faq | 常见问题与故障排查摘要 | docs/FAQ_ZH-CN.md、TROUBLESHOOTING_ZH-CN.md |
| themes | 预定义主题/预设索引 | LilaShift/PresetCatalog.swift |
| diagnostics-rules | 诊断规则分类 | LilaShift/DiagnosticsEngine.swift |
| recommendations | 官方推荐资源列表 | LilaShift/OfficialToolsPage.swift |

每个资源文件包含 `schemaVersion`、`resourceID`（旧文件为 `resource`）、`version`、`updatedAt`、`minClientVersion`、`items` 数组与 `source` 来源说明。条目必须真实可溯源，禁止编造数据凑数；`ad-rules` 目前只有规则结构与 `example.invalid` 占位示例，添加真实规则时必须逐条审核。

## 2. 客户端更新机制（已实现）

1. 拉取 `resources/index.json`，按 `version` 判断哪些资源有新版本，并做最低客户端版本与兼容性检查。
2. 下载资源文件后先校验 `fileSize` 与 SHA256，与索引不符直接拒绝。
3. 校验通过后**原子替换**本地文件：先写临时文件，再整体替换，替换中途失败不会留下半个文件。
4. 更新失败自动保留旧版本；每个资源保留上一版本，可在资源中心回滚。
5. 「恢复默认资源」会删除已下载的远程资源，回到 IPA 内置的默认数据。
6. 资源按版本增量判断（只下有新版本的资源），文件本体为完整替换；离线时使用本地缓存，资源服务器不可用不影响 App 启动与既有功能。

## 3. 发布一个新资源版本

1. 直接编辑 `ota/resources/<id>.json`：修改 `items`，把 `version` 加 1，更新 `updatedAt`。
2. 重新计算该文件的真实字节数与 SHA256，写入 `ota/resources/index.json` 对应条目的 `fileSize` 与 `sha256`，并同步条目的 `version` 与 `updatedAt`；索引的 `sequence` 加 1。

   ```bash
   stat -c%s ota/resources/mg-keys.json
   sha256sum ota/resources/mg-keys.json
   python3 -m json.tool ota/resources/mg-keys.json > /dev/null   # 校验 JSON 合法性
   ```

3. 提交并走 Pull Request 合并到 main；`ota/` 部署到 Pages 后客户端即可拉取。
4. 合并后抽查 Pages 上的文件内容与索引哈希一致。

## 4. 新增一种资源

1. 在 `ota/resources/` 新建 `<id>.json`，按第 1 节的字段结构填写，`source` 注明仓库内真实来源。
2. 在 `index.json` 新增条目（`id`、`category`、`version`、`fileSize`、`sha256`、`url`、`updatedAt`、`minimumClientVersion`），`url` 使用 Pages 地址 `https://fafa888uk.github.io/LilaShift-3.0/ota/resources/<id>.json`。
3. 如客户端需要新的解析逻辑，先发客户端版本，再发布资源，并把资源的 `minClientVersion` 设为该客户端版本，避免旧客户端拉到无法解析的资源。

## 5. 回滚资源版本

- 仓库侧回滚：对引入问题的提交执行 `git revert`（或在 PR 中恢复上一版本文件内容），同时把 `index.json` 中该条目的 `fileSize`、`sha256`、`version` 回滚为与文件一致的值，并递增索引 `sequence`。**不要只改索引哈希而不改文件本体**，客户端会因校验不符拒绝更新（这正是防篡改设计）。
- 客户端侧回滚：用户可在资源中心把单个资源回滚到本地保留的上一版本，无需等待仓库修复。
- 恢复默认：用户可在资源中心一键恢复 IPA 内置默认资源。

## 6. 注意事项

- 资源文件保持小体积；壁纸等大文件只分发索引，不分发二进制本体。
- 所有地址必须是 HTTPS 且位于白名单域名下，客户端会拒绝白名单外的下载地址。
- 修改资源后务必同步索引的哈希与大小，这是最常见的发布错误来源。
