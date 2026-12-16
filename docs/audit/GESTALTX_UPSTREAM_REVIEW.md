# GestaltX 上游审查（2026-12-17）

## 结论

上游 `huami1314/GestaltX` 自已审查基线以来**没有新提交**，本轮无需移植新内容，
也不得整仓覆盖。已移植的三项数据完整性语义在当前代码与测试中仍有效（见下）。

## 核查证据（gh，2026-12-17）

- 仓库：`huami1314/GestaltX`，默认分支 `main`，许可证 GPL-3.0。
- HEAD：`971e9dd3a9118dd7bc2c05fa02ff7fb3602ae790`（2026-12-03，
  “Merge pull request #192 from Bonnie-Blue-AIO/gestaltx-v1.1.2-upstream”），
  与已审查基线 `971e9dd` 完全一致。
- 最新 Tag / Release：`v1.1.1`（`f34d5a7`，2026-11-13 发布，非预发布）；
  其后无新 Tag、无新 Release。HEAD 领先最新 Tag 的内容尚未发布为正式版。
- 上一审查基线 `311f789` → `971e9dd`：17 个提交、33 个文件
  （`gh api repos/huami1314/GestaltX/compare/311f789...971e9dd`）。

## 分类口径

A 已移植 / B 等价实现 / C 部分实现 / D 未实现 / E 本地回归 /
F 无关（文档、翻译、合并提交等）/ G 需真机验证。

## 17 个提交分类（311f789 → 971e9dd）

| 提交 | 内容 | 分类 | 本地证据 |
| --- | --- | --- | --- |
| `7608d1b` | fix: preserve empty customization file contents | A | `GestaltX/CustomizationFiles.swift` 空文件与缺失文件区分（`CustomizationOriginal.data` 可空、零字节读为空 `Data`）；`tests/CustomizationTests.swift` 空文件读取/替换恢复/回滚三例 |
| `c60bce4` | fix: preserve external edits during customization rollback | A | `CustomizationFileTransaction.perform` 回滚所有权注释明引 `c60bce4`：只回滚本事务仍拥有的值，外部修改保留且报错；`tests/CustomizationTests.swift` 回滚所有权五例 |
| `ba13c37` | fix: scope named sound overrides to app data | A | `GestaltX/AppSoundStore.swift` 账本仅覆盖主容器（`entry.group == nil` 才走 ledger）；`tests/AppSoundTests.swift` 组选择忽略主容器账本、组恢复不清账本等例 |
| `9b38fa2` | Add Dialer Themer ported from Erosion | B/C | 本地 `GestaltX/DialerSkin.swift` 为等价重实现（备份恢复、原子写、ZIP 路径校验）；上游独立 DialerThemer 界面未整包移植。语言前缀识别本轮修复，见 Erosion 审查 |
| `d59c8eb` | Add Clear Collections and Videos to Wallpaper Settings | C/G | 本地壁纸库（`WallpaperLibrary*.swift`、`W9WallpaperStudio*.swift`）有集合/视频管理，但“清除集合与视频”入口与上游语义未逐项对照；涉及 PosterBoard 容器行为，需真机验证后才可定级为等价 |
| `11eeb41` | Fix wallpaper Restore after Delete and Videos import issues | C/G | 同上，删除后恢复与视频导入的本地路径存在，但未与上游逐例对照，需真机 |
| `38f2cd5` | fix: discard oversized syslog records through their delimiter | F | 本地不打包 DeviceConsole/syslog 连接（`NotificationSoundCapture.swift` 注释明确无 syslog connect）；仅解析行格式。无对应代码路径，不移植 |
| `f034528`、`8caea88` | 韩文翻译与 README_KO | F | 本地语言表含 `ko`，翻译内容不整包同步 |
| `afa9d14`、`7c92773`、`e6850c3`、`ba2385a`、`abbfc0b`、`d16fdef`、`c7ed924`、`971e9dd` | 合并提交 | F | 内容已按被合并的实质提交逐项分类 |

未发现 E（本地回归）：三项已移植语义的代码与测试均在，且无后续提交推翻。

## 已移植三项复核

1. **空文件保留**：`CustomizationFiles.read` 对零字节常规文件返回空 `Data`
   而非错误；事务日志 `CustomizationOriginal` 以 `data == nil` 表示原本缺失、
   空 `Data` 表示原本为空文件，恢复时分别删除/写回空文件。
2. **事务回滚所有权**：`perform` 回滚时逐路径比较当前值与写入值/原值；
   既非原值也非本事务写入值的路径视为外部修改，保留不动并以
   “Some files could not be restored” 失败，不冒充干净回滚。
3. **主容器音频范围**：命名音频覆盖账本只对主容器条目生效
   （`selection.entry.group == nil`）；App Group 条目不读、不清、不删账本记录。

以上为静态代码与测试证据；本机无 Swift 工具链，未实际运行测试，真机行为未验证。

## 版权与许可

GestaltX 为 huamidev 作品，GPL-3.0；LilaShift 同为 GPL-3.0，
归属与许可证全文保留在 `THIRD_PARTY_NOTICES.md` 与
`GestaltX/Licenses/`。本审查不改变任何版权声明，不整仓覆盖上游。

## 后续

- 上游出现新 HEAD/Tag/Release 时，按同一 A–G 口径增量审查，不整仓合并。
- 壁纸清除/恢复/视频导入（C/G）如需对齐，先真机对照再决定移植范围。
