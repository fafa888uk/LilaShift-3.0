# LilaShift 5.1.0 · 更新与验收记录

准备日期：2026-11-30（Asia/Shanghai）。应用版本 `5.1.0`，构建号 `51000000`，预期文件名 `LilaShift_5.1.0.ipa`。

本文随构建源码冻结，记录更新范围和验收入口。最终源码 SHA、实际 CI 结果和下载位置以本次集成 PR 与构建 manifest 为准；本文不预填运行结果，准备源码不等于已经公开发布。此前已发布版本为 [v4.2.0](https://github.com/fafa888uk/LilaShift-3.0/releases/tag/v4.2.0)，其源码提交为 `3152fc7c49ccb00f80f97da90666a65fb66a6d89`，build `42000001`。5.0.0 源码（build `50000003`，tag `v5.0.0`）未单独发布；5.1.0 发布为**正式版（Stable，不勾 Pre-release）**。

## 本次更新

| 范围 | 实际改动 |
|---|---|
| DVT 虚拟定位（第二条路线） | 新增 DVT 引擎（idevice FFI v0.1.68，MIT，pin `jkcoxson/idevice@c8fff6d7`）：RSD 握手 + DTX + `LocationSimulation` 会话（`simulateLocationWithLatitude:longitude:` / `stopLocationSimulation`）、iOS 27+ 本机配对（PairableHost 广播 + 6 位码 + 120 秒倒计时）、RPPairing 记录存 device-only Keychain、调用层超时、5 秒保活 + 断线整链重建一次、会话级生效确认（100 米内且 `isSimulatedBySoftware` 才算确认）。xcframework 二进制未提交，须在 Mac/CI 上由 `GestaltX/DVTPort/FFI/build-xcframework.sh` 构建 |
| DVT 页面与接线 | 新目的页 `DVTLocationPage`（诚实卡、VPN 卡、配对卡、地图、会话、机制列表、启动开关）+ 目录项 `page.dvtLocation`（类别 `.advancedTools`）；目录 45 → 46 页、91 → 92 项；目的页 10 → 11；首页分区 10 → 11；`advancedTools` 10 → 11 项 |
| VPN 跳转与探测 | 明确入口按钮 → `localdevvpn://enable?scheme=gestaltx` → 返回后双层探测（utun `10.7.x.x` + TCP `10.7.0.1:49152`，最多 6 秒）+ M12 pair-verify 门禁；回调到达 ≠ 已连接；不做静默后台自动连；启动开关只控制是否弹出提示 |
| 匹配机制 M1–M16 | 配对验证、隧道、RSD、DVT 通道、保活按机制逐条显示成功 / 失败 / 超时 / 需重新配对四态；三类失败文案区分（VPN 不通 ≠ 配对失效 ≠ 版本不兼容）；“需重新配对”按钮只在 M6 `PairVerifyFailed`、M3 `InvalidHostID`、M8 alt_irk 丢失时出现 |
| 深色修复 | token 层：`gestaltAccent` / `lavenderDeep` / `lavenderBlue` 改为按深浅自适应（浅色值冻结），状态色深色提亮，`heroTint` 深色改用独立卡片色 `#402E66`（与页底 1.53:1）；Reloc 页 `RLTheme` 自适应，删除已死的 `AppAppearanceMode`；`AccentColor` 深色变体与 `gestaltAccent` 同源；新增 `GlassSecondaryButtonStyle`；新增深色对比度单元测试 `DVTDarkContrastTests`（正文级 token 深浅两变体 ≥ 4.5:1；浅色状态色本就未过 AA、保持冻结，见测试内钉死原值用例） |
| 新 Logo | AppIcon 与 AppMark 同换紧凑版双 L 标（1024×1024，SHA-256 `90942a2758da4260a2e378efbb9a7ccc032e9007acb02eb0a54f54bf8a52b200`）；旧紫花标退役 |
| 本地化 | 新增 124 个 `dvt.*` 键，覆盖全部 10 个语种（2626 → 2750 键）；生成器两次运行幂等（xcstrings SHA-256 `b225a2a3d8b02c34dd68788fa883bb632460aed0eaa6c82e5f084acb2c520df3`）；除英文外的 6 个非中文语种暂用英文值兜底，繁体中文已翻译 |
| 许可证 | THIRD_PARTY_NOTICES 加 DVT 条目 **#15**（idevice MIT、GeoPort Desktop GPL-3.0、pymobiledevice3 GPL-3.0、LocalDevVPN StosVPN License），与应用内 `ThirdPartyNotices.txt` 逐字节同步；新增 `GestaltX/Licenses/` 三份文本（`idevice-MIT.txt`、`GeoPort-GPL-3.0.txt`、`pymobiledevice3-GPL-3.0.txt`）；AboutView 保持 18 项 |
| 权限 | `Configuration/App-Info.plist` 加 `LSApplicationQueriesSchemes`（`localdevvpn`）与 `NSLocalNetworkUsageDescription`；`NSBonjourServices` 未加（U-A 未证实）；本 App 不需要 VPN / Network Extension 权利 |
| 版本与文档 | 版本 5.0.0 → 5.1.0，构建号 50000003 → 51000000；CHANGELOG（中英）、三语 README、SECURITY.md、治理文档同步；`tests/PrepareReleaseTests.py` 期望值同步 |
| 验证发现的修复 | `GlassSecondaryButtonStyle` 曾用未定义的 `Color.heroTint`（编译错误），验证时改用 `GlassTokens.heroTint`；三个范围外计数断言同步到 46/92 |

现有 5.0.0 导航、Wave 1/Wave 2 全部功能、Reloc 路线继续保留。没有把此次新增功能宣称为已真机验证，也没有把源码存在视为性能提升。

## 开源更新核查

核查日期为 2026-11-30。完整审计见 `records/dvt-port-audit-2026-11-30.md`，完整声明见 `THIRD_PARTY_NOTICES.md` §15 与 `docs/OPEN_SOURCE_REFERENCES.md` 的 5.1.0 DVT 节。

| 项目 | 核查版本 / 提交 | 本次处理 |
|---|---|---|
| [idevice](https://github.com/jkcoxson/idevice) | v0.1.68，`c8fff6d7fb2690eaeb591ce510754effa7b1e19b`（MIT） | DVT 引擎基线：FFI 桥接（Rust 静态库 + cbindgen 0.29.0 C 头 + xcframework 构建脚本）；只签入 reviewed subset 头文件，二进制由 CI 构建，不提交 |
| [Locus](https://github.com/ChrisMack32/Locus)（fork `RicePollution/Locus`） | commit `bd0c1c39`（MIT） | 开源参照实现，`Vendor/idevice` 内含 FFI；流程参照，未抄代码 |
| [LocSim](https://github.com/oscs1024-pixel/locsim) | MIT | 开源参照实现，用上游预编译 xcframework v0.1.68；流程参照，未抄代码 |
| [GeoPort Desktop](https://github.com/GeoPortApp/geoport-desktop) | v5.0.3，`df94568173f988545e5f6cc6695b68a3be0a429d`（GPL-3.0） | 只借流程顺序；其 DVT 调用已过期（`DvtSecureSocketProxyService` 在当前 pymobiledevice3 中不存在），不可逐字复制 |
| [pymobiledevice3](https://github.com/doronz88/pymobiledevice3) | `a7821be5833160bf33e4035f172f841bd41c5343`（GPL-3.0） | 协议层逻辑参照（`DvtProvider` + `LocationSimulation` async 形态），须重写为 Swift/Rust |
| [LocalDevVPN](https://github.com/jkcoxson/LocalDevVPN) | `c4566ce0`（StosVPN License，SideStore Team） | 只调用外部 App（URL scheme），不复用其代码；引用其名与 App Store 链接时署名须正确 |
| GeoPort iOS / RoamControl | 未核实 / 专有 | **绝不抄代码**，只作流程参照；许可证未核实，SPDX 选择不默认 |

开源署名、直接依赖、设计参考和未集成项目的区别见 [OPEN_SOURCE_REFERENCES.md](OPEN_SOURCE_REFERENCES.md) 与 [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md)。

## 验收记录

下列证据必须关联到同一份待交付源码。历史 PR 的绿色检查、分支徽章、被取消的任务以及旧版 IPA 均不能替代这份记录。本地无 Xcode 工具链，编译与 XCTest 须走 CI；本地已跑的 Python 套件与许可证检查见下表。

| 验收项 | 本记录状态 | 证据入口 |
|---|---|---|
| 最终源码 SHA | 由构建 manifest / 集成 PR 记录 | [Pull requests](https://github.com/fafa888uk/LilaShift-3.0/pulls) |
| IPA 构建 | 以同一源码对应运行的结论为准 | [Build LilaShift IPA](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/build.yml) |
| Swift 单元测试 | 以对应运行日志的实际结果与计数为准 | [Run Swift Tests](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/run-swift-tests.yml) |
| SwiftLint | 以完成结果为准；排队/取消不记为通过 | [SwiftLint](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/swiftlint.yml) |
| 许可证检查 | 本地 `python3 scripts/check-licenses.py` 通过（bump 后重跑，版本一致为 5.1.0）；CI 运行结论以对应运行为准 | [Check Licenses](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/check-licenses.yml) |
| Python 套件 | 本地全量通过（见验证者记录） | `tests/`（本地运行） |
| 本地化 | 生成器两次运行幂等，2750 键，`tests/LocalizationTests.py` 5/5 通过 | `scripts/generate_localization.py` |
| IPA 大小与 SHA-256 | 成功构建后随产物生成，不在源码中预填 | `build-manifest.json` 与 `.ipa.sha256` |
| 真机安装、eSIM、AI 与恢复 | 未验证 | 尚无本版本的真机证据 |
| DVT 定位模拟（iOS 27.0.1） | **未验证** | 验收标准是地图蓝点实际移动，不是 DVT 返回成功 |
| 真机性能 | 未测量 | 不报告未经测量的提升百分比 |

已知的 5.0.0 测试计数不复用为 5.1.0 结果。新增或修改的回归测试以本次最终测试运行的实际计数为准。

## 与 5.0.0 Build 50000003 的对比

| 维度 | 5.0.0 Build 50000003 | 5.1.0 Build 51000000 |
|---|---|---|
| 虚拟定位路线 | 仅 Reloc（须自备 MFi-v3 凭据） | Reloc + DVT 双路线；DVT 无需 MFi 凭据，须配对 + LocalDevVPN |
| VPN 跳转 | 无 | 有（明确入口 + 返回后双层探测 + 启动提示开关） |
| Logo | 紫花标 | 紧凑版双 L 标（AppIcon + AppMark） |
| 深色模式 | 别扭（主紫深色对比度 3.62:1，hero 卡与页底 1.16:1） | 已修复（正文级 token 深浅两变体 ≥ 4.5:1，hero 卡与页底 1.53:1） |
| 目录 / 目的页 / 分区 | 45 页 / 91 项 / 10 目的页 / 10 分区 | 46 页 / 92 项 / 11 目的页 / 11 分区 |
| 本地化键数 | 2626 | 2750（+124 `dvt.*`） |
| 第三方声明 | 14 条（Reloc #14） | 15 条（DVT #15） |
| 版本 / tag | 5.0.0 / v5.0.0（预发布） | 5.1.0 / v5.1.0（正式版） |

## 是否建议更新

建议已在用 5.0.0 的用户更新：新增第二条虚拟定位路线、深色修复与新 Logo 均属用户可见改进；无已知回归（浅色像素冻结，浅色快照基线原样通过）。但须注意：DVT 在 iOS 27.0.1 上尚未真机验证，**不要仅为 DVT 定位而更新后立刻依赖它完成重要行程**；Reloc 路线不受影响，可继续使用。最终是否建议安装的判断以 TG 频道发布时附的判断为准。

## 获取与核对 IPA

成功的构建会上传 `LilaShift-5.1.0-<run_id>-<run_attempt>` 产物，保留 14 天。解压后有以下文件：

- `LilaShift_5.1.0.ipa`
- `LilaShift_5.1.0.ipa.sha256`
- `build-manifest.json`

manifest 记录真实源码提交、源码仓库、构建 ref、版本/构建号、构建时间、Xcode、runner 镜像、工作流链接、依赖锁定、IPA 大小及摘要。App 与分享扩展的版本一致性、ad-hoc 签名和 App Group 检查在打包中执行；这些检查不代替重新签名后的安装验证。

在 macOS / Linux 上，可在文件所在目录核对：

```bash
shasum -a 256 -c LilaShift_5.1.0.ipa.sha256
```

## 发布与遗留项

- 发布形态：正式版（Stable），tag `v5.1.0`，不勾 Pre-release；绝不复用、绝不覆盖、绝不移动 `v5.0.0` 标签。
- TG 只发频道（不发群组），仍发 IPA 给 At，附是否建议安装的判断 + 与上一版对比。
- 已知问题（发布说明中同样列出，不得删除或隐藏）：DVT 在 iOS 27.0.1 上未验证（GeoPort issue #195 前例）；FFI 缺口 G-1/G-2、未证实项 U-A/U-B；互斥仅单向（Reloc 页无法反向拦截 DVT）；BrandMark 白底在深色下显示为白色方块，待截图决定；6 个非中文语种的 `dvt.*` 文案暂用英文兜底，待真实翻译。
- xcframework 接线待办（Mac/CI）：跑 `GestaltX/DVTPort/FFI/build-xcframework.sh`（先核对 pin SHA），把 `IDevice.xcframework` link 进 app target（只 link，不 embed）；决定 CI 构建还是提交二进制。
- 首页快照：新首页分区 + 目的页会改变首页快照，Reloc 前例是首次运行失败、再 extract 重录。
