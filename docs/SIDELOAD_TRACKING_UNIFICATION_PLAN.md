# 侧载更新追踪双轨合一：设计与迁移方案（C2-P2-1）

状态：**方案稿，未落码**（2026-12-29，R4 第 5 项）。
定性结论：双轨分处两套存储介质、两套数据模型、两套渠道枚举，且功能双向不对等——合一必然包含跨存储数据迁移与功能补齐，属大改。按 R4 工单规则（大改只交设计与迁移方案），本文档即交付物；落码须按第 6 节分步另行排期。

审计依据：第二轮审计 C 路 C2-P2-1；本文档所有代码事实已在 6.3 组装基点（7c8a2719）上逐项复核。

---

## 1. 双轨现状：数据与调用关系图

### 系统甲（工具目录线）

```
入口  FeatureCatalog.swift:854  page.sideloadUpdates（advancedTools）
      → AuroraClassicPageHost.swift:226  SideloadUpdateView()
UI    GestaltX/SideloadUpdateView.swift（590 行）
        SideloadUpdateViewModel / SideloadNotifier / SideloadBackgroundRefresh
核心  GestaltX/SideloadUpdateCore.swift（687 行）
        TrackedSideloadApp / SideloadUpdateLibrary / SideloadUpdateEvaluator
        SideloadUpdateStorage / SideloadTokenStore / SideloadReleaseFetcher
        SideloadImporter（清单/源导入）
存储  文件 Application Support/LilaShift/sideload-updates.json
        （SideloadUpdateLibrary{apps, pendingInstalls}，sortedKeys+ISO8601）
      Keychain service "com.fafa.lilashift.sideload-updates"（GitHub token）
      下载落盘 Application Support/.../SideloadDownloads/
身份  id = "bundle:<bundleId>" 或 "github:<repo>"
渠道  SideloadChannel = stable / beta / nightly
后台  BG "com.fafa.lilashift.sideload-updates.refresh"
        注册点 SideloadUpdateView.swift:361（页面 task 内 registerAndSchedule）
通知  SideloadNotifier，标识 "sideload.<app.id>.<tag>"，notifiedReleases 去重
```

### 系统乙（OTA 更新页线）

```
入口  OTAUpdateView.swift:88-90  NavigationLink
        ← AuroraRootView.swift:61 注入 sideloadDestination → SideloadTrackingView()
UI    GestaltX/OTA/SideloadTrackingView.swift（176 行）
中枢  GestaltX/OTA/SideloadCenter.swift（513 行）
        SideloadCenter.shared / SideloadReader / SideloadIssue（错误分类文案）
引擎  GestaltX/OTA/SideloadUpdateTracker.swift（420 行）
        TrackedApp / AvailableUpdate / VersionCompare / AltStoreSource 解析
        （另被 .github/scripts/CheckPublicServices.swift 编译引用）
存储  UserDefaults.standard:
        "aurora.tracked.v1"        → [TrackedApp]
        "aurora.tracked.state.v2"  → [String: SideloadCheckState]
        "aurora.tracked.alerts"    → Bool
      自带一层 legacy 迁移（aurora.tracked.checkedAt.v1、aurora.sideload.<id>）
身份  id = bundle id 或源作用域 id（SideloadReader.validate 生成）
渠道  UpdateChannel = stable / beta（无 nightly）
后台  BG "com.fafa.lilashift.aurora.sideload.refresh"
        注册点 GestaltXApp.swift:115  SideloadCenter.register()
        按各应用下次可检时间调度、dueOnly 刷新
通知  UNUserNotificationCenter 直用，标识 "aurora.sideload.<id>"，
      状态机含 notifiedVersion / ignore / resume
```

### 关系

- 同域功能（追踪 GitHub Release / AltStore 源的新版本并本地通知），**零共享**代码与存储。
- `Configuration/App-Info.plist` 的 BGTaskSchedulerPermittedIdentifiers 里两个 BG 标识并列（117、118 行），双轨是正式接线现状，不是死代码。
- 用户在两处添加同一应用 → 两套 BG 任务各跑一遍、两种标识各发一份通知、两处「已装版本」记录互不可见且可互相矛盾（审计 C2-P2-1 原文）。

## 2. 差异矩阵

| 维度 | 甲 | 乙 |
|---|---|---|
| 存储介质 | JSON 文件 | UserDefaults（两键） |
| 应用模型 | TrackedSideloadApp（富：installedBuild/Commit、monitorUpdates、notifiedReleases、latestRelease、lastChecked、downloadedReleaseTag） | TrackedApp（瘦：id/name/installedVersion/channel/githubRepo/altStoreSourceURL）＋独立 SideloadCheckState 字典 |
| 渠道 | stable/beta/**nightly** | stable/beta |
| 追踪来源 | GitHub Release | GitHub Release ＋ **AltStore 源** |
| 独有能力 | 清单/源导入、IPA 下载并递交安装器、pendingInstalls 确认安装流、Keychain GitHub token、verifiedPackage 包名校验门、逐应用 monitor 开关 | 逐应用检查状态机（ignore/resume/重试节奏）、SideloadIssue 完整错误分类文案（C2-P3-1 的对照面）、alerts 总开关 |
| 通知去重 | notifiedReleases 列表 | state.notifiedVersion |

## 3. 为什么是「大改」而非口径统一

1. **跨介质迁移**：甲的用户数据在文件 JSON，乙在 UserDefaults；合一必须写一次性迁移并处理冲突合并，不是改一处口径。
2. **模型不等价**：甲的富字段（installedBuild、pendingInstalls、downloadedReleaseTag）在乙无落点，须先扩乙模型或明确裁掉；乙的状态机（ignore/resume）在甲无对应语义。
3. **渠道枚举不一致**：nightly 在乙不存在，迁移前须先给 UpdateChannel 补 nightly 及其分类规则。
4. **退役面广**：一个 BG 标识＋plist 条目、一个目录入口、一套通知标识、一处 Keychain 服务名，且乙的 TrackedApp 被仓库外 CI 脚本编译引用，动模型须同步核对该脚本。

## 4. 合一方案（按审计推荐口径）

**幸存者：乙套**（SideloadUpdateTracker＋SideloadCenter）。理由（审计 C 路原文）：乙的错误分类与文案体系更完整；且乙与软件更新页同居一处，是用户找「更新」的自然入口；甲套入口与存储做迁移后下架。

**功能对齐门（硬前置）**：甲退役前，甲独有能力必须逐项落点——移植进乙，或经用户明确裁掉，不许静默丢功能：

| 甲独有能力 | 拟落点 |
|---|---|
| nightly 渠道 | 给 UpdateChannel 补 nightly＋SideloadChannelFilter 等价分类规则 |
| 清单/源导入（SideloadImporter） | 移植到乙的添加流程（输入校验走 SideloadReader.validate） |
| IPA 下载＋递交安装器＋pendingInstalls 确认流 | 移植到乙（状态挂 SideloadCheckState 扩展字段）；若用户裁掉则整项删除并公告 |
| Keychain GitHub token | 乙读取时双服务名兜底（先新后旧），写入只写乙服务名 |
| verifiedPackage 包名校验门 | 移植到乙的 update 判定（hasUpdate 等价物） |
| monitorUpdates 逐应用开关 | TrackedApp 加可选字段（Optional 解码兼容旧数据） |

## 5. 数据迁移设计（甲 → 乙，一次性、幂等、只读原件）

触发：合一版首次启动时，若迁移标记键 `aurora.tracked.migratedFromSideloadFile.v1` 不存在且甲文件存在，则执行；执行完写标记。重跑直接跳过（幂等）。

字段映射（TrackedSideloadApp → TrackedApp ＋ SideloadCheckState）：

| 甲字段 | 乙落点 | 规则 |
|---|---|---|
| bundleId / repo | id / githubRepo | id 归一：bundleId 非空用 bundleId（小写），否则 "github:<repo>" 与乙 validate 口径对齐后比对 |
| name | name | 原样 |
| installedVersion / installedBuild | installedVersion /（扩字段）installedBuild | build 随第 4 节扩字段落点 |
| channel | channel | nightly 须待 UpdateChannel 补齐后映射，未补齐前该条暂缓迁移并计数上报 |
| lastChecked | state.lastAttemptAt / lastSuccessAt | 有 latestRelease 视为成功过 |
| notifiedReleases / lastNotifiedTag | state.notifiedVersion | 取 lastNotifiedTag 的版本归一值；列表其余标签并入防重通知集合 |
| latestRelease | state.visibleUpdate | 仅当其版本仍高于 installedVersion 时生成 |
| downloadedReleaseTag / pendingInstalls | 第 4 节移植落点 | 未移植前不迁移、整项留待对齐门通过 |
| monitorUpdates=false | （扩字段） | 迁移后保持不检查 |

冲突合并（同一归一 id 两边都有）：已装版本取较高者；检查状态取 lastChecked 较新一侧；通知去重取并集（宁可少发不可重发）；名字/repo 取乙（用户最近编辑面）。

收尾：甲文件不删除，改名 `sideload-updates.json.migrated` 保留一个发布周期；Keychain 旧服务名条目保留只读兜底一个周期。

## 6. 落码分步（每步独立提交、独立云端验证）

1. **乙功能对齐**：补 nightly、导入、token 双读、verifiedPackage 门、monitor 与 installedBuild 扩字段（全部向后兼容解码）。不动甲。
2. **迁移上线**：第 5 节迁移＋甲入口（page.sideloadUpdates）改指乙的 SideloadTrackingView；甲页面与 BG 保留但不再被新数据写入（BG handler 首行检查迁移标记，已迁移则直接完成）。
3. **观察一版**：真机核对双添加场景只剩一份通知、迁移计数与抽样记录无误。
4. **甲退役**：删甲 UI/Core 文件、BG 标识与 plist 条目、Keychain 旧服务名兜底、`.migrated` 备份文件清理提示。

回滚口径：第 2 步前任意时刻可回退（乙扩字段全兼容）；第 2 步后回滚＝恢复甲入口与 BG 注册，甲原件文件未动（迁移只读），数据不丢；第 4 步后回滚需从 `.migrated` 备份恢复，作为退役前置检查项写入第 4 步提交说明。

## 7. 测试方案（落码时执行，本方案阶段不写）

- 迁移夹具测试：甲 JSON 夹具（空库/单条/多条/nightly/损坏 JSON/重复 id）→ 迁移后乙存储断言（条数、字段、去重、标记幂等）。
- 双边冲突夹具：同 id 两边都有，按第 5 节规则断言合并结果。
- 渠道分类等价测试：甲 SideloadChannelFilter 与乙补齐后的 nightly 分类同输入同输出。
- CI 脚本回归：CheckPublicServices.swift 编译引用 TrackedApp，模型扩字段后跑一次其编译步确认不破。
- 真机项：同应用双添加只发一份通知；甲老用户升级后记录在位（待真机清单）。

## 8. 待用户拍板点

1. 甲的「IPA 下载＋递交安装器＋确认安装流」：移植进乙，还是随合一裁掉？（影响第 4 节工作量最大的一项）
2. nightly 渠道：保留（补进乙）还是随合一取消？（存量 nightly 用户的条目去留）
3. 甲入口 page.sideloadUpdates：第 2 步起改指乙页面，还是直接下架、只留软件更新页一个入口？

以上三点定了，第 6 节第 1 步即可开工；未定前双轨维持现状（诚实双入口，不假装已合一）。
