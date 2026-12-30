# 04｜Codex 13 文件补丁逐个复审（第二轮）

- 复审对象：审计副本 `~/workspace/lilashift-audit-60000041`（detached @42103178）工作区未提交的 Codex 补丁，13 文件 +741/−238，补丁 SHA-256 `2e3fbd168d2bae28c46acda13d1fba12f4171f21ccc74698fa15983b444442b1`（与存档一致）。
- 复审前 git status 与任务书描述完全一致，无差异。
- 结论：**未发现确凿缺陷，本轮二次修复 0 处。** 待定 2 项、次要观察 1 项（见下）。本机无 Xcode，以上为静态审查＋Python 回归结论，不声称 Xcode 编译通过；Swift 新增 XCTest 仍待真实工具链运行。

## 逐文件结论

| # | 文件 | 结论 |
|---|---|---|
| 1 | .github/scripts/build-ipa.sh | 通过。新增 `--source "$source_commit"`，变量在脚本第 36 行定义；同脚本 ADHOC_MANIFEST 生成的清单字段（app/variant/marketing_version/build/source_commit/signature/packet_tunnel_included/ipa{file,sha256,size_bytes}）与校验端逐字对齐。 |
| 2 | .github/scripts/package-adhoc-variant.sh | 通过。摘除 `--source` 是必须的：新校验规则下 `--source` 无 `--manifest` 直接失败关闭；此脚本是初检、无清单，摘除正确。 |
| 3 | GestaltX/NetworkHub.xcstrings | 通过。改动的键与 SigningCenter.swift:89 代码字面量逐字一致；5 种语言占位符均为 3×%@，与原文案一致，无键悬空。 |
| 4 | GestaltX/Signing/SigningAppManagement.swift | 通过。克隆改走确认框冻结快照（CloneConfirmation）＋确认时再查记录不可读/目标已登记；配对导入先确认替换、经 SigningArchive.read 限量读取（内部处理 security-scoped，与原手写逻辑等价或更严）、DVTFFIPairingFile.fromBytes 解析通过后才写钥匙串，解析失败不触碰旧记录。符号 fromBytes/DVTSecureBytes 均为既有实现。 |
| 5 | GestaltX/Signing/SigningCenter.swift | 通过。要点见下方专项核对。 |
| 6 | GestaltX/Signing/SigningEnhanceView.swift | 通过。批量页新增原包名口径说明、配对缺失时导航入口；开始按钮禁用条件加 overviewStale、配对三态、证书过期判断（`?? .distantPast` 对 nil 的处理正确）。 |
| 7 | GestaltX/Signing/SigningStorage.swift | 通过。要点见下方专项核对。 |
| 8 | GestaltX/Signing/SigningView.swift | 通过。要点见下方专项核对。 |
| 9 | GestaltX/Signing/SigningWorker.swift | 通过，1 项待定（见下）。要点见下方专项核对。 |
| 10 | scripts/verify-adhoc-ipa.py | 通过。新增清单身份校验（app/variant/版本/构建/source_commit 40 位十六进制/可选 --source 比对）、size_bytes 核对、摘要分块读取；`--source` 无 `--manifest` 改为失败关闭。另一调用方 codemagic.yaml 同时传 --source 与 --manifest，不受影响。 |
| 11 | tests/AdhocPresignWiringTests.py | 有效。AdhocManifestTests 经 runpy 真调用 verify_manifest_identity/inspect 并断言 SystemExit 与字段名，是行为测试而非字符串摆设。 |
| 12 | tests/LineJSigningManagementWiringTests.py | 有效（接线型）。新增 ManualInstallGuardTests 以字符串存在性/先后顺序钉住确认快照、预检顺序、批量不自动选目标、证书字节比对、三态配对等接线；能抓住接线回归，但不验证运行时行为，按其定位如实标注。 |
| 13 | tests/SigningArchiveTests.swift | 有效。新增 4 项真逻辑 XCTest：预检同包绑定与目标资格、缺失/过期/可刷新材料的区分、旧格式 PendingImport 解码兼容与新字段往返、三态配对文案互不相同。仅静态复审，未运行（无 Xcode）。 |

## 专项核对（复审维度逐项落实）

- **新字段解码兼容（重点）**：PendingImport 新增 `updateSHA256: String? = nil` 为 Optional 带默认值，旧持久化记录缺该键可正常解码；`isLilaShiftUpdate` 为计算属性不入编码。第 13 号文件的 XCTest 用旧格式 plist 实测解码通过路径已写死。判定兼容。
- **verifyUpdateMaterial 拆分无丢失**：原 verifyOTAUpdateHandoff 的材料核对（团队与收据一致、有效期须延长、覆盖全部组件）完整保留在拆出的 verifyUpdateMaterial 内，仍走 OTAHandoffTerms.rejection；且 signAndInstall 在签名（BundleSigner.signWithOutcome）之前对更新包二次复核材料＋逐字比对 updateSHA256 与待安装文件摘要。顺序由第 12 号文件接线测试钉住。
- **改名链不会误杀正常路径（重点）**：SigningPolicy.renameCandidates 在「已有可用描述文件匹配原包名」时返回空集，且候选永不包含主包名本身；SigningView 的 renameTarget 只来自 pendingRenameCandidates。故 worker 新增的「renameTarget 必须仍在候选内、否则 staleTask」只在确认后资料发生变化时触发，属失败关闭并有明确文案，不构成对正常路径的误阻断。旧代码「原包名可用则静默忽略 renameTarget」在现行 UI 下不可达（原包名可用时候选为空、无目标可选），行为无实际变化。
- **manualInstallBlocker 不误伤无资料用户**：certificateUnreadable 仅在 material.bin 存在时才在 overview() 内置位（fileExists 门内），无资料时走「请先保存签名证书或登录 Apple ID」分支，顺序正确。
- **loadIfPresent 语义成立**：SigningStorage.load() 底层为 Data(contentsOf:)，文件缺失抛 CocoaError.fileReadNoSuchFile → 返回 nil；文件被数据保护锁定（未解锁）抛无权限错误 → 向上抛，不会被误判为「无资料」。save() 的 prior 读取同步收紧：非缺失错误直接抛，不再像旧 `try?` 那样把不可读的旧资料当不存在、失败时误删。
- **证书身份比对**：configure/configureAppleID/refresh 三处均改为按实际证书字节（identity().certificate）判同证书，重导出 P12（容器、口令、盐变化）不再误丢描述文件；保留旧描述文件的过滤同时加了团队/未过期/含证书/覆盖本机四重条件。
- **三态配对贯通**：SigningOverview 删除 installChannelPaired/installChannelPeerName 后全仓无残留引用；installPairingRecordPresent: Bool?（nil=读不到）贯通 Worker/Center/View/Management，文案三态互不相同（有 XCTest 钉住）。
- **Actor 隔离**：SigningCenter 为 @MainActor 类，perform() 内回写 overview.installPairingRecordPresent 在主 Actor 上下文，无隔离问题；SigningWorker 为 actor，新增逻辑无跨隔离可变共享。
- **确认框冻结**：SigningView 以 InstallConfirmation 结构体冻结 pending/目标/增强/插件/降级标记/摘要文案，onChange 改为观察整个 PendingImport（含 importedAt），同包同版本重新导入也会使旧确认与插件选择失效；installPending 入口再以 manualInstallBlocker 复检 pendingImport == pending（Equatable 含 importedAt），双层防线。
- **批量安装**：需改名条目与同批重复包名后续条目改为跳过并逐项报告，seenIDs 按小写包名去重；跳过发生在 seen 登记之前，重复的需改名条目会各自得到「需单独确认」而非误报重复，顺序合理。
- **枚举落盘兼容**：SigningCheckOutcome 新增 actionNeeded 经 rawValue 存 UserDefaults；旧值可读、新值由同版本读写、旧版本读到新值走 flatMap 兜底，无兼容问题。
- **有意的行为收紧（非缺陷，记录在案）**：perform() 配对预检由「仅明确无记录才拦」改为三态——钥匙串读不到（nil）也拦下并提示解锁后重试。自动续签在后台遇设备未解锁会失败一轮并按既有重试机制记录，与三态文案设计一致。

## 待定（2 项，不擅自改）

1. **refreshAppleIDProfiles 与另两处入口的口径不一致**（SigningWorker.swift）：configure/configureAppleID 用 `try SigningStorage.loadIfPresent()`（缺失→nil→走新建），refreshAppleIDProfiles 改用 `try SigningStorage.load()` 并删去原 `prior ?? SigningMaterial(...)` 兜底。现行两个调用点都在 signAndInstall 内、进入前已成功 load()，缺失文件路径不可达，判断为大概率有意收紧（防损坏资料被静默清空重建）；但若将来出现「账号在、资料缺失、以 refresh 为恢复手段」的入口，此处会抛原始 CocoaError 而非重建。需要的证据：在真实工具链/真机上构造「Apple ID 账号记录存在、material.bin 缺失」状态，确认 refresh 是否被任何现行入口用作恢复路径；若是，改回 loadIfPresent 并恢复兜底。
2. **tests/OTAUpdateCenterTests.swift:1566 的 `nonisolated(nonsending)`**：位于 LiveFixtureServer 测试替身的 LiveFetching 协议实现参数上，基线既有、非本补丁引入。只能标注为待真实 Xcode 工具链判定，本轮不下结论（与 Codex 报告口径一致）。

## 次要观察（1 项，不修）

- manualInstallBlocker 对「带摘要的更新包＋renameTarget≠nil」组合返回的文案是「这是旧版留下的更新包」，该组合在现行 UI 路径不可达（更新包的 renameTarget 恒为 nil），仅程序化调用时文案不精确，无功能影响。

## 回归结果（本机实跑）

- 全量 Python 回归：`python3 -X utf8 -m unittest discover -s tests -p '*Tests.py'` → **Ran 1023 tests，FAILED (failures=1)**。
- 唯一失败：Build131AssertionFixWiringTests.test_rerecorded_references_backfilled_from_build132，断言快照基准图 testV3PresetsDestinationSnapshot.aurora-presets-populated.png 存在。该图在基线提交 42103178 本身即被删除（提交说明 "drop stale presets snaps
...[truncated 720 chars]