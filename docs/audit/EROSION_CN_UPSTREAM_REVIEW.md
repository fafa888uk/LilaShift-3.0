# Erosion-CN 上游审查（2026-12-17）

## 结论

上游 `Kianuni/Erosion-CN` 自已审查基线以来**没有新提交**。
本轮实质修复一项：中文拨号键位语言前缀识别
（`zh-Hans`/`zh-Hant` 此前被截断为 `zh`），并补四例测试。
大目录/多选性能与设置一致性为静态审查结论，未编造提升百分比。

## 核查证据（gh，2026-12-17）

- 仓库：`Kianuni/Erosion-CN`，默认分支 `main`，许可证 GPL-3.0。
- HEAD：`f449d1011b222690a222ba3da25390bfc668e4bd`（2026-12-16，
  “security(wifi-share): add HTTP security headers and sync AppGroupHub
  rules with AppleFlow v1.0.3”），与已审查基线 `f449d10` 完全一致。
- 最新 Tag：`v1.0.11`（`63cb290`）；最新 Release：
  “Erosion-CN v1.0.11 (Build 36)”（2026-12-16，非预发布）。
  HEAD 领先 Tag 的提交为 AltStore 同步与 Wi-Fi 分享安全头，未发版。
- 上一审查基线 `094df45` → `f449d10`：16 个提交、34 个文件
  （`gh api repos/Kianuni/Erosion-CN/compare/094df45...f449d10`）。

## 分类口径

A 已移植 / B 等价实现 / C 部分实现 / D 未实现 / E 本地回归 /
F 无关（文档、AltStore 同步、交叉推广等）/ G 需真机验证。

## 16 个提交分类（094df45 → f449d10）

| 提交 | 内容 | 分类 | 本地证据 |
| --- | --- | --- | --- |
| `8e299ba` | file-manager imports/multi-select/confirmations/safety（v1.0.8） | B | `GestaltX/W6FileBrowser.swift` 多选状态注释明引 v1.0.8；导入与安全校验为本地实现 |
| `ca53c13` | Chinese keypad theme, polluted region toggle, legacy 80% limit guard, rules | C（本轮补齐键位前缀） | 拨号前缀见下；地区开关/充电上限/规则更新未逐项移植，属既有待办，不在本轮范围整包搬运 |
| `94ef39a` | perf(filemanager): eliminate main-thread hangs on large directories and multi-select | C | 本地文件浏览器仍有同步枚举路径，见“大目录/多选性能” |
| `f449d10` | wifi-share HTTP security headers + AppGroupHub rules sync | C/G | 本地 Wi-Fi 分享与 AppGroup 浏览为独立实现；安全头逐项对照与真机分享行为未验证 |
| `63cb290` | Release v1.0.11 UI footers/jargon cleanup | F | 上游界面文案整理，本地界面独立 |
| `6e60c04` | iOS 27.3 final compatibility notes | F | 文档；本地支持范围以自身验收为准 |
| `e563e09`、`e8c7634`、`ece4bfb`、`82ee34b` | AltStore apps.json 同步 | F | 上游分发元数据 |
| `08b18f6`、`8cd9895`、`73e5392`、`0c1a30f`、`3122b58`、`31ecf47` | Lokey 交叉推广文档 | F | 无关 |

未发现 E（本地回归）。

## 中文拨号前缀四例（本轮修复）

文件名结构为 `<语言前缀>-<键位片段><外观后缀>`。旧实现取第一个
`-` 分量，`zh-Hans-2-A B C--mask.png` 被截为 `zh`，主题文件会写到
电话 App 永不读取的前缀下。现改为剥离已知键位片段与外观后缀反推前缀，
非 `other` 前缀优先于 `other`。

| 文件名 | 语言前缀 | 键位 | 外观 |
| --- | --- | --- | --- |
| `en-2-A B C--mask.png` | `en` | 2（A B C） | mask（浅色） |
| `other-1---white.png` | `other` | 1 | white（深色） |
| `zh-Hans-2-A B C--mask.png` | `zh-Hans` | 2（A B C） | mask |
| `zh-Hant-2-A B C--mask.png` | `zh-Hant` | 2（A B C） | mask |

证据：`GestaltX/DialerSkin.swift` `regCode(from:)`；
`tests/DialerSkinTests.swift` `testLanguagePrefixDetectionKeepsScriptSubtag`
覆盖四例、混合集合优先级与生成名往返。本机无 Swift 工具链，测试未实际运行；
电话 App 实际读取哪个前缀仍属 G（需真机）。

## 大目录/多选性能（静态）

- 上游 `94ef39a` 针对大目录与多选的主线程卡顿。本地
  `GestaltX/W6FileBrowser.swift` 仍有多处同步
  `FileManager.enumerator`/`contentsOfDirectory` 与 `sorted()`；
  是否在主线程执行取决于调用方，本轮未逐调用链验证，
  不宣称已等价，也不编造提升百分比。记录为大项：目录枚举移出主线程、
  多选状态用集合而非数组扫描、行模型预计算排序键。
- 本轮范围内可修小项已修（见性能静态审查文档）；文件浏览器不在本轮
  允许修改范围，未动。

## 设置一致性（静态）

- 上游 `ca53c13` 的“地区开关污染、旧 80% 充电上限护栏”在本地无逐项
  对应实现记录；本地地区/充电相关设置以自身存储键为准。
  未发现同一设置多处写入互相覆盖的证据（本轮范围文件内），
  但全仓设置键审计不在本轮范围，不下全仓结论。

## 版权与许可

Erosion-CN 为 Kianuni 作品，GPL-3.0；本地为设计参考与数据复用、
无逐字复制，归属保留在 `THIRD_PARTY_NOTICES.md` 与
`GestaltX/Licenses/`。不整仓覆盖上游。

## 后续

- 地区开关/充电护栏/Wi-Fi 安全头如需对齐，单独立项逐项对照 + 真机。
- 文件浏览器大目录性能单独立项，先量测再改，不预设百分比。
