# LilaShift 5.1.1 · 更新与验收记录

准备日期：2026-11-30（Asia/Shanghai）。应用版本 `5.1.1`，构建号 `51000001`，预期文件名 `LilaShift_5.1.1.ipa`。

本文随构建源码冻结，记录更新范围和验收入口。最终源码 SHA、实际 CI 结果和下载位置以本次集成 PR 与构建 manifest 为准；本文不预填运行结果，准备源码不等于已经公开发布。此前已发布版本为 [v5.1.0](https://github.com/fafa888uk/LilaShift-3.0/releases/tag/v5.1.0)（正式版，源码提交 `94e6245f7e6c4115ad2c6befc1e9b38d4e5ef96c`，build `51000000`）。5.1.1 发布为**正式版（Stable，不勾 Pre-release）**。

## 本次更新

| 范围 | 实际改动 |
|---|---|
| DVT 配对修复（fix14，真机失败根因） | iOS 挂起导致握手冻住：`BGContinuedProcessingTask` 保活（`DVTPairingKeepAlive`，`com.huami.gestultx.dvt.pairing-keepalive`）+ `beginBackgroundTask` 桥接；accept 拆分（Rust `prepare` + Swift NetService 发布 + POSIX 监听，pin 不动 `c8fff6d7`）；预置 6 位码（先生成先显示先投递，本地 Rust 补丁 `FFI/patches/idevice-fix14-preset-code.patch` 加 `pairable_host_set_setup_code`）；诊断日志 D1–D5（21 种事件、环形缓冲 200 条、可导出）；残留防护（代际号 + `acceptOutstanding` 重试被拒 + 超时分阶段）；配对页四态（等待 / 已连接 / 握手无响应 / 超时分阶段）+ 16 个新本地化键（2766 → 2768 键） |
| 编译修复（fix15–fix17） | 存储闭包删 `@escaping`；Advertiser 回调显式类型；KeepAlive 补 `title`/`subtitle`；Listener 改 `Darwin.close(fd)`；测试函数加 `throws`；xcframework 缓存键 v3→v4（三处工作流）+ 构建脚本头文件内容兜底检查 |
| 快照重录（fix18） | 首页快照 4 张重录：唯一差异是仪表盘顶栏版本号末位「5.1.0」→「5.1.1」，像素比对已证实无布局/文字/颜色变化；其余 14 张参考图在 #579 全部通过，未动 |
| 版本与文档 | 版本 5.1.0 → 5.1.1，构建号 51000000 → 51000001；CHANGELOG（中英）、三语 README、SECURITY.md、治理文档同步；`tests/PrepareReleaseTests.py` 期望值同步 |
| 验证发现的修复 | Check Licenses #370 失败：CHANGELOG 顶条目与 README 徽章仍为 5.1.0，与 MARKETING_VERSION 5.1.1 不一致；本次文档同步即修复该项 |

现有 5.1.0 导航、Wave 1/Wave 2 全部功能、Reloc 路线、DVT 引擎继续保留。本次只修配对握手与编译/文档问题，不改 DVT 定位逻辑。没有把此次修复宣称为已真机验证，也没有把源码存在视为性能提升。

## 开源更新核查

核查日期为 2026-11-30。本次无新增第三方依赖：idevice pin 不动（`c8fff6d7`，v0.1.68，MIT）；无新增许可证文本；THIRD_PARTY_NOTICES 与应用内 `ThirdPartyNotices.txt` 未动；AboutView 保持 18 项。完整审计见 `records/dvt-port-audit-2026-11-30.md`，完整声明见 `THIRD_PARTY_NOTICES.md` §15 与 `docs/OPEN_SOURCE_REFERENCES.md` 的 5.1.0 DVT 节。

## 验收记录

下列证据必须关联到同一份待交付源码。历史 PR 的绿色检查、分支徽章、被取消的任务以及旧版 IPA 均不能替代这份记录。本地无 Xcode 工具链，编译与 XCTest 须走 CI；本地已跑的 Python 套件与许可证检查见下表。

| 验收项 | 本记录状态 | 证据入口 |
|---|---|---|
| 最终源码 SHA | 由构建 manifest / 集成 PR 记录 | [Pull requests](https://github.com/fafa888uk/LilaShift-3.0/pulls) |
| IPA 构建 | 以同一源码对应运行的结论为准 | [Build LilaShift IPA](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/build.yml) |
| Swift 单元测试 | 以对应运行日志的实际结果与计数为准 | [Run Swift Tests](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/run-swift-tests.yml) |
| SwiftLint | 以完成结果为准；排队/取消不记为通过 | [SwiftLint](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/swiftlint.yml) |
| 许可证检查 | 本地 `python3 scripts/check-licenses.py` 通过（文档同步后重跑，版本一致为 5.1.1）；CI 运行结论以对应运行为准 | [Check Licenses](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/check-licenses.yml) |
| Python 套件 | 本地全量通过（见验证者记录） | `tests/`（本地运行） |
| 本地化 | 生成器两次运行幂等，2768 键，`tests/LocalizationTests.py` 5/5 通过 | `scripts/generate_localization.py` |
| IPA 大小与 SHA-256 | 成功构建后随产物生成，不在源码中预填 | `build-manifest.json` 与 `.ipa.sha256` |
| 真机安装、eSIM、AI 与恢复 | 未验证 | 尚无本版本的真机证据 |
| DVT 配对（iOS 27.0.1） | **未验证** | 验收标准是 At 真机一次配对成功并出现 6 位码；若失败，以应用内导出的诊断日志（D1/D2/D3）判定卡在哪段 |
| DVT 定位模拟（iOS 27.0.1） | **未验证** | 验收标准是地图蓝点实际移动，不是 DVT 返回成功 |
| 真机性能 | 未测量 | 不报告未经测量的提升百分比 |

已知的 5.1.0 测试计数不复用为 5.1.1 结果。fix18 树（6cfab70）曾跑 Tests #580（1,128 执行、1,126 通过、2 跳过、0 失败）与 Build #572（IPA 5.1.1/51000001）；本次文档更新后，最终提交须重跑四项 CI，全部以最终提交对应运行为准。

## 与 5.1.0 Build 51000000 的对比

| 维度 | 5.1.0 Build 51000000 | 5.1.1 Build 51000001 |
|---|---|---|
| DVT 配对 | 去设定后 App 被挂起、握手冻住；码只在设备发 M1 后才出现；无诊断日志；广播一直挂着 | BG 保活 + 拆分 accept + 预置码 + 诊断 D1–D5 + 残留防护 + 配对页四态 |
| 编译 / CI | Tests #570/#573/#576 编译失败 | 10 处编译错误已修；缓存键 v3→v4 |
| 首页快照 | 5.1.0 参考图 | 4 张重录（仅版本号末位变化） |
| 本地化键数 | 2766 | 2768（+2 `dvt.*`） |
| 版本 / tag | 5.1.0 / v5.1.0（正式版） | 5.1.1 / v5.1.1（正式版） |

## 是否建议更新

建议已在用 5.1.0 的用户更新：配对握手失败是 5.1.0 的真机实测问题，本次修复直接针对它；无已知回归（快照重录仅版本号末位变化）。但须注意：配对修复与 DVT 定位在 iOS 27.0.1 上尚未真机验证，**不要仅为 DVT 定位而更新后立刻依赖它完成重要行程**；Reloc 路线不受影响，可继续使用。最终是否建议安装的判断以 TG 频道发布时附的判断为准。

## 获取与核对 IPA

成功的构建会上传 `LilaShift-5.1.1-<run_id>-<run_attempt>` 产物，保留 14 天。解压后有以下文件：

- `LilaShift_5.1.1.ipa`
- `LilaShift_5.1.1.ipa.sha256`
- `build-manifest.json`

manifest 记录真实源码提交、源码仓库、构建 ref、版本/构建号、构建时间、Xcode、runner 镜像、工作流链接、依赖锁定、IPA 大小及摘要。App 与分享扩展的版本一致性、ad-hoc 签名和 App Group 检查在打包中执行；这些检查不代替重新签名后的安装验证。

在 macOS / Linux 上，可在文件所在目录核对：

```bash
shasum -a 256 -c LilaShift_5.1.1.ipa.sha256
```

## 发布与遗留项

- 发布形态：正式版（Stable），tag `v5.1.1`，不勾 Pre-release；绝不复用、绝不覆盖、绝不移动 `v5.1.0` 标签。
- TG 只发频道（不发群组），仍发 IPA 给 At，附是否建议安装的判断 + 与上一版对比。
- 已知问题（发布说明中同样列出，不得删除或隐藏）：DVT 配对修复与定位模拟在 iOS 27.0.1 上未验证（GeoPort issue #195 前例）；FFI 缺口 G-1/G-2、未证实项 U-B；U-A 发现一半已由 At 真机证实（设定里出现「Pair with LilaShift」），accept 路径尚未真机验证；互斥仅单向（Reloc 页无法反向拦截 DVT）；BrandMark 白底在深色下显示为白色方块，待截图决定；6 个非中文语种的 `dvt.*` 文案暂用英文兜底，待真实翻译。
- 首页快照：版本号升位会改变首页快照顶栏一位数字，属预期差异，重录前须像素比对确认无其他变化。
