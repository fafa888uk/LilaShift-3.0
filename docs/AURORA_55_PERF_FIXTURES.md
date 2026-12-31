# Aurora 5.5.0 · 性能回归与真机取证

性能测试资料 · [5.5.0 工程记录](engineering/5.5.0/README.md) · [文档目录](README.md)

## 1. 生成与隔离

使用 Python 3.10+（仅标准库）。在仓库根目录执行；脚本拒绝覆盖已有目标。两版使用同一份生成结果；不要把生成目录放进 Git 或真实用户容器。

```sh
mkdir -p "$HOME/aurora55-qa"
python3 scripts/generate-aurora55-perf-fixtures.py --output "$HOME/aurora55-qa/fixtures-v1" --import-archives
```

夹具版本 **1**，固定种子 **55000001**；图案、标识、顺序、时间及 ZIP 元数据按公式生成，没有公网请求、真实服务器、设备资料或用户凭据。同一 Python/zlib 环境下，重复生成后根 `manifest.json` 及其中记录的全部文件 SHA-256 应匹配；不保证不同 zlib 版本的 PNG 压缩字节一致。比对时保存生成工具版本与根清单 SHA-256。

| 夹具 | 数据和预期 |
| --- | --- |
| `wallpapers/Wallpapers` | 80 张原创几何 PNG；八种尺寸/比例，含 3840×2160 与 4096×3072。可作隔离 `CustomizationStore` 的根（`wallpapers`），64 个有效预览、8 个无预览、8 个不可解码预览。后 16 个应能从已知良好原图重建；若被测版没有接入恢复，记录缺项，不能把空白卡片当通过。比较原图 SHA-256，重建不能覆盖原图。 |
| `wallpapers/Import` | 可选 80 个独立导入 ZIP，用于真机图库滚动。标准导入会正常生成预览，**不**等价于丢失/损坏预览场景；恢复验证使用上面的隔离存储夹具。 |
| `nodes/library-{100,500,1000,15000}.json` | 直接供测试解码的合成 `HubLibrary`；15,000 为基线库上限，分 3 份；12 分组，名称重复、ID 唯一，三种协议、收藏和模拟测速历史。JSON 不是用户备份格式，不能直接写入应用的加密存储。 |
| `nodes/nodes-*.txt` / `invalid-nodes.txt` | 通过「网络中心 → 导入节点或订阅 → 从文件导入」导入指定规模的全部分片，用于端到端滚动。不要把不同规模叠加。纯文本导入不会携带模拟历史或分组；组/历史压力验证用 SwiftPM 夹具。3 条非法记录附入合法文件时应被拒绝，合法记录保留。合成域名仅在有受控 DNS/TCP 服务的独立实验网络中用于真实 TCP 测试，不发送给公网代理。 |
| `search.json` | 经典 45 个页面与 46 个预设（从当前源码提取）、Aurora 别名；中文、英文、大小写、空白、组合 Unicode、特殊字符、长文本、空结果和连续输入。XCTest 另遍历运行时的全部经典和 Aurora 功能 ID，用于捕捉生成器未识别的新增项。 |
| `structured-logs.jsonl` / `log-filters.json` | 20,000 条合成记录；信息、警告、错误、重复、异常内容及虚构敏感标识。筛选按关键词/级别/种类/时间复现，应看不到原始虚构设备标识。异常内容属于合法 JSONL 的 detail，不注入或读取真实日志。 |

清理：只删除本次测试创建的专用夹具目录；在备用真机上删除测试应用内导入的测试数据，或清理专用测试安装。不要清理用户正在使用的应用、容器或钥匙串。原始取证数据单独保留，不随夹具清理。

## 2. 测试门禁与 target 确认

**日常回归**：SwiftPM、`GestaltXTests` 及仓库 Node/Python 测试走正常门禁；路由、请求合并、取消、数据一致性、缓存容量和认证行为以功能断言为准。节点接线 PR 另有 SwiftPM 的 `HubNodeProjectionSessionTests`，验证版本/查询切换、离场、迟到结果、空库、重复项、异常延迟与库上限。不要以本页专项替代普通全量 XCTest。

```sh
swift test --package-path NetworkHubCore --force-resolved-versions
node --test tests/core-performance-report.test.cjs tests/core-route-contract.test.cjs
python3 -X utf8 -m unittest discover -s tests -p '*Tests.py'
```

**专项取证**（Mac、项目 CI 对应 Xcode、iOS 26+ / 兼容设备；不设固定耗时阈值）：新增重型测试只在 `AURORA55_PERF_EVIDENCE` 编译选项下出现，普通门禁没有空跑、预填成绩或跳过的测试。Xcode 不添加新工程文件：`Aurora55CorePerformanceTests` 位于已加入 `GestaltXTests` Sources 的 `tests/HomeDiagnosticsCacheConcurrencyTests.swift`。SwiftPM 自动发现 `NetworkHubCore/Tests/NetworkHubCoreTests/Aurora55HubPerformanceTests.swift`。

```sh
export AURORA55_FIXTURES="$HOME/aurora55-qa/fixtures-v1"
OUT="$HOME/aurora55-qa/evidence/$(git rev-parse HEAD)"
mkdir -p "$OUT"
set -o pipefail
swift test --package-path NetworkHubCore --force-resolved-versions \
  -Xswiftc -DAURORA55_PERF_EVIDENCE --filter Aurora55HubPerformanceTests \
  2>&1 | tee "$OUT/hub-perf.log"

bash .github/scripts/resolve-packages.sh
args=(-project LilaShift.xcodeproj -scheme GestaltX -destination 'platform=iOS Simulator,name=iPhone 17'
  -disableAutomaticPackageResolution '-only-testing:GestaltXTests/Aurora55CorePerformanceTests'
  'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) AURORA55_PERF_EVIDENCE')
xcodebuild test "${args[@]}" -enumerate-tests -test-enumeration-format json \
  -test-enumeration-output-path "$OUT/ios-perf-test-list.json"
xcodebuild test "${args[@]}" -resultBundlePath "$OUT/ios-perf.xcresult" 2>&1 | tee "$OUT/ios-perf.log"
xcrun xcresulttool get test-results tests --path "$OUT/ios-perf.xcresult" > "$OUT/ios-perf-results.json"
```

同一输出目录的 `.xcresult` 不可覆盖；重复取证使用新目录。核对 SwiftPM 输出含 `Aurora55HubPerformanceTests` 的 3 项、Xcode 列举及实际执行结果均含 `Aurora55CorePerformanceTests` 的 6 项。节点分支合入后另验证普通 SwiftPM 清单含 `HubNodeProjectionSessionTests` 的 6 项。遇到 0 测试或未列出类，先修运行条件或 target，不能标通过。

XCTest 记录的是局部设置读取和首页装配、诊断缓存复用、功能目录搜索、MG 键索引构建/热查询、结构化日志投影和本地图片缓存/下采样，以及 SwiftPM 节点投影。复用现有固定名称的 `com.lilashift.performance / Core` 标记；节点接线后增加 `ProjectHubNodeList`。模拟器/SwiftPM 数值不是 App 启动时间、真机帧率、功耗或 GPU 成绩。

## 3. 真机 A/B 复现

从 5.4.0 预发布 IPA 构建清单和 5.5.0 候选构建清单分别取得**准确**源码 SHA。使用同一设备、iOS 版本、同等 Profile/Release 签名与构建类型、语言、刷新率设置、电源模式/亮度、温度范围、网络与数据。记录构建号、安装类型（原版/独立版）、证据工具版本及夹具 SHA。冷热启动按不同场景记录；每场景独立跑至少 5 次，A/B 交替并在热状态、充电条件等变化时重新采样。长时运行与回收可先按固定时长（例如 30 分钟）采集，再用同一时长复测，不能混合时长。

| 场景 | 操作与证据 |
| --- | --- |
| 冷/热启动 | 冷：终止后按同一等待流程打开应用；热：保持进程在后台，按相同等待时间返回。用 App Launch / Time Profiler 分别记录到可交互；不要以 XCTest 局部函数代替。 |
| 首页与 Tab | 首页进入和退出；常用页重复 30 次；用固定路线快速切换 Tab；记录页面可交互时间、CPU 峰值及 30 次退出后内存回落。 |
| 搜索 | 依次输入、清空及快速改变 `search.json` 中的序列；记录按键到当前结果时间、旧结果是否覆盖。 |
| 节点 | 分规模滚动、快速搜索/排序，测速过程中滑动与退出再进；记录卡顿、帧时间、峰值内存与实际 TCP 请求数，核验收藏/详情/历史。开启后端测速仅用已配置的隔离测试网络。 |
| 图库 | 导入 80 个档案，连续快速滑动并多次打开预览后返回。在隔离缺图夹具确认补图与原图哈希，记录 CPU/GPU、帧时间及峰值内存。 |
| 网络/保护 | 固定时间表切换 Wi‑Fi/蜂窝、VPN 及前后台；验证取消后的旧结果不覆盖；开启网络中心认证验证后台重锁、重进需认证；记录变化与请求计数。 |
| 长时/回收 | Instruments 对照 Allocations/Leaks、Energy 日志、后台持有资源；重复 30 次进退后等待相同冷却期再取样，记录退出后变化和热状态，不能把单次稳定值称为无泄漏。 |

将 trace/原始 JSON、设备条件、原始样本路径和异常/剔除原因保存在 `evidence/<准确SHA>/`。GPU/帧时间用 Core Animation 或设备端等效跟踪，内存峰值/长期增长分别使用峰值与时间序列，耗电用真机 Energy 工具；不混用模拟器证据。加密、认证、历史和其他安全行为另作为必需功能门禁；不以性能改善替代。

## 4. 报告输入

基线和候选各一个 JSON。填 `source`（`physical-device`）、`version`、40 位提交 `sha`、`conditions`（`device`、`os`、`buildMode`、`refreshMode`、`workload`、`network`、`power`、`thermal`、`locale`），以及以稳定名称索引的 `metrics`。每个指标填 `scenario`、`metric`、`unit`、`samples`（每次从真实原始证据取得的非负数）及 `evidence`（对应原始文件或相对路径）。峰值内存和实际请求数分别用独立指标；统一使用约定单位，如 `bytes`、`count` 或 `ms`。未测项目可留空数组、空路径，或不提供指标；不填 0。

```sh
node scripts/compare-core-performance.cjs "$HOME/aurora55-qa/baseline.json" \
  "$HOME/aurora55-qa/candidate.json" > "$HOME/aurora55-qa/comparison.json"
```

状态：`not-measured` 未测/没有证据，`incomparable` 条件、来源、指标或单位不符，`insufficient-samples` 样本不足，`comparable` 可对照。只有可对照且基线中位数大于 0 才输出相对变化，正号表示数值增长，并不一律代表改善。P95 至少 20 个同侧样本才输出经验最近秩结果，即使达到 20 也不作稳健总体推断。工具不会伪造样本或核验 trace 文件内容；需要强制门禁时加 `--strict`（不完全可比较退出 2；输入无效退出 1）。
