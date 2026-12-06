# 更新日志

[English](CHANGELOG.md) | 简体中文

## [5.5.0 Build 55000019] - 验收候选

- 完成 55000018 未修完的容器存取修复：同一道词法路径检查仍守着其余目标位于自家容器之外的功能，且在每台真机上都会拒绝——拨号键盘皮肤（Phone 应用的数据容器）与代理规则注入（代理客户端的 AppGroup 容器）的文件操作改为在持有设备访问租约期间执行，与 55000018 已修的三个 store 同一形态；SystemGroup 四件套中，资产标签写入与假监管残留清理改为持租约写入，崩溃报告扫描与电池遥测改为直读并报告真实错误（不再报门控编造的错误），报告清理在删除前保留可达性检查；共享 AppGroup 全量扫描改为经 GX 持租约枚举父目录，不再恒为空。
- 版本哨兵的门控收敛为单一判据 `VersionSentinel.gatesFunction`，应用声音入口、系统设置、还原引擎与跨应用浏览/统计四处共用：已确认的 blocked 构建与完全读不到构建号时仍前置拒绝并给出指引，无法解析的构建字符串按 55000017 以来的分类 fail-open，由真机上的租约实测决定。
- GX 租约路径（`acquirePath`）与 Tier C 共用同一回退规则：租约候选组由 `GXEntitlementsReader` 的单一规则给出——可用组优先，无任何签名组能解析出容器时用签名中的第一个组——重签构建的组解析失败时不再让每个 GX 租约在开始前直接失败。
- `worse_query` 对齐 Erosion-CN 加全局互斥锁串行化：并发获取租约时不再交错该漏洞在每次查询前后对 Library/Caches 做的符号链接交换与还原。

## [5.5.0 Build 55000018] - 验收候选

- 修复第三方容器已验证通过却仍被拒绝存取的问题：启动图、应用声音与 PosterBoard 定制先经设备访问租约与身份校验解析出其他应用的容器，随后又被一道只允许自家 home 与组容器路径的词法检查拦下——其他应用的数据容器永远不可能是这种路径形态，于是每个第三方应用都被拒之门外。现在文件操作改为在持有访问租约期间执行，与应用枚举同一形态，点进第三方应用可正常读取、套用与还原。版本哨兵与租约组回退不变。

## [5.5.0 Build 55000017] - 验收候选

- 启动画面恢复真功能：可选应用读取当前启动图、保存、套用新图与还原原图，与其他工具共用同一设备访问通道。移除只能本地预览的页面与「无法存取系统启动画面」横幅；既有启动图备份保持可用。
- 设备访问租约的组发现对齐 Erosion 的回退策略：没有任何签名 App Group 能解析出容器时，改用签名中的第一个 App Group 继续尝试租约，不再在开始前直接失败。
- 版本哨兵不再因 build 号解析不出而拦截：解析失败改为 fail-open，由真机租约实测决定；24C5049d 拦截阈值不变。设备 build 号现写入设备访问诊断日志。
- Packet Tunnel 扩展的源码 entitlements 补齐与签名成品相同的两个 application-groups（group.com.fafa.lilashift.aurora 与 systemgroup.com.apple.mobilegestaltcache），源码直出构建与手工补签成品一致。

## [5.5.0 Build 55000016] - 验收候选

- 恢复 55000012 路线的上游实时租约设备访问：设备访问引擎重新链接进主程序，拆除产品隔离排除集与恒失败的占位实现，系统 MobileGestalt 缓存的读取、写入与恢复重新走实时访问通道。
- 启动画面页明确 iOS 的第三方访问限制，支持本地预览、保存到相册和还原默认预览。历史备份保留在原位置。
- 桌面图标、应用内标识和启动页共用浅色及深色 Aurora 图案。
- MobileGestalt 系统访问仅使用运行进程实际获得的授权。保留 AI、eSIM 预设行为，新增共同写入及重新读取本地 plist 的回归用例。

## [5.5.0 Build 55000015] - 验收候选

- 实时 MobileGestalt 读取、写入与恢复改走 Build 55000012 已真机验通的上游 GestaltX 设备访问路线：worse_query 引擎重新链接进 App，遮蔽它的产品桩文件已删除，文件存储按上游原法获取租约（逐个尝试可用 App Group，-4 时先建 Library/Caches 再重试）。直接容器检查保留为诊断信息，不再单独决定实时路线是否可用。

## [5.5.0 Build 55000014] - 验收候选

- MG 控制页显示生效的系统授权、系统缓存和 plist 导入状态，以及实际读取时间与失败原因。本地更改保留在 plist 工作区。
- GitHub 候选构建交付一份未签名 iPhoneOS IPA，内含分享和 Packet Tunnel 扩展。

## [5.5.0 Build 55000013] - 验收候选

- Aurora 更新页按所选通道展示历史。安装包下载经当前通道的已签名清单和包校验。
- 本地副本首次导入若回读失败，仅在文件仍与本次写入字节相符时移除副本。测试夹具覆盖 SHA-256、读回和按字节恢复。
- 候选版访问 MobileGestalt 前检查实际系统授权。plist 详情显示来源、快照时间、缓存字段和 SHA-256。系统写入前重新校验磁盘备份，并记录中断事务供复核。
- 维护者已确认 55000012 在 iPhone Air / iOS 27.0.1 上通过 MobileGestalt 实时读取。设备写入、读回、恢复、同签名覆盖安装与最终签名仍须分别验收。

## [5.5.0] - 2026-12-05

版本 `5.5.0`，Build `55000008`——紫序 Aurora 候选版。保留 Aurora 身份（`com.fafa.lilashift.aurora`），5.4.0 同签名覆盖升级仍需真机验收。


- 设备读取改为三层诚实模型：公开设备信息（机型、系统版本与 Build、原生 Apple Intelligence 支持、实时探针结果）来自系统 API，始终可显示；MobileGestalt 文档通过应用内文件导入或分享导入打开——无法验证归属的文件以只读预览导入且恢复保持锁定，确认属于其他设备的文件仍被拒绝；当前安装环境不支持实时读取系统缓存时，应用会明确显示真实原因并提供导入入口，不再弹出统一的失败提示。
- Build 55000008：修复设备访问相关文案（实时读取不可用原因、读取设备状态、导入 MobileGestalt 文件、导入验证提示、有可用更新）在非英语设备上显示英文的问题。这些文案的译文此前只写进了字符串目录、没有进入本地化生成器的源表，打包时目录被重新生成而丢失；现已补入生成器源表与全部语言镜像，10 个语种随包发布。
- Build 55000007：开源与法律页取消「技术来源」详细清单（许可证正文、GPL v3 全文与法定署名保持不变）；法律、隐私、兼容性与许可证页面统一改用与全应用一致的 Aurora 页面背景，不再显示系统列表背景。
- 验收修复（Build 55000006）：应用内品牌 Logo 改用与桌面图标相同的原图；每个文档页顶栏在「读取」旁提供 MobileGestalt 文件导入入口，实时读取不可用时直接显示真实原因（原因文案已本地化）；首页「智能状态」改为真实状态——软件更新来自 OTA 检查结果、备份状态来自实际备份索引、配对状态来自已保存的 DVT 配对，不再永久显示「未检测」占位。
- 国行 AI 页显示公开设备信息，并分开呈现实时能力、文档能力、原生支持与配置状态，新增应用内文件导入入口。
- 包含候选线已完成的网络中心、加密资料备份（v1 导入、v2 导出含完整性清单）等全部 5.5.0 质量整改成果。
- 范围说明：与已交付的 5.4.0 相同，本包包含分享扩展、不包含 Packet Tunnel 扩展；系统级 Packet Tunnel 模式需要签名验收线。

## [5.5.0] - 2026-12-03

版本 `5.5.0`，构建号 `55000001`。Aurora Pro 是唯一正式界面及分发目标。沿用紫序正式版标识，测试版须通过实际构建、测试和安装包校验后发布；正式 OTA 稳定通道继续保留 5.3.0。

### 新增 — 集成与路由

- 统一入口注册表：62 项已审计功能收敛为 58 个规范入口加 4 个兼容别名，Aurora、快捷指令与分享链接共用同一套路由，同一功能不再有重复页面。
- Aurora 单一根界面持有一份文档会话和诊断缓存。迁入经过确认的 plist 与壁纸导入、MG 审阅与备份和各分类工具；移除经典导航与界面切换。
- Aurora 外部入口接线：快捷指令与分享链接会选中网络页签，并在现有导航栈上打开受保护的网络中心——不新建第二个导航栈、不打开非保护页面、同一目的地不重复压栈。

### 新增 — 网络

- 节点列表改为可取消的后台投影（筛选、排序、分组），以查询词与节点库版本为任务身份，旧结果不会再覆盖新结果。
- 共享出口请求池与有界调度：订阅刷新最多 3 路并行、节点探测最多 8 路并发，网络变化按代际废弃在途结果。

### 变更 — 性能基础

- 仪表盘数据路径统一：首页诊断快照只计算一次并复用，不再逐页重复计算。
- 壁纸预览改为后台合成，解码缓存有上限；自定义壁纸包列表使用 512 像素显示缩略图，原图与导出路径不变。
- 搜索改用共用索引并防抖；首页磁盘容量改为异步读取。
- 性能门禁套件已入仓（XCTest 性能测试、80 张图库与 1000+ 节点库的确定性夹具、基线对照工具）。本版本不宣称任何帧率、启动耗时或内存数字：这些数据只在真机 Instruments 实测后发布。

### 修复

- Aurora 首页设备信息曾把硬件标识符（如 iPhone18,4）显示在「架构」一行。现改为显示营销型号名、编译期 CPU 架构，硬件标识符单列一行；未识别的标识符原样显示，绝不猜测。
- 语言入口打开真实 iOS 应用设置；沿用已明确选择的 Aurora 主题，在未选择时继承旧应用外观偏好。Aurora 首页可继续使用用户选定的库内壁纸，配对行显示已有 DVT 状态，不将配对记录当作实时连接。

### 已知限制

- ad-hoc / OTA 分发的 IPA **不包含** PacketTunnel 扩展；数据包转发需要正式签名构建。
- 真机验收待完成：DVT 定位 1/5/10/30/60 分钟持续性、配对流程、网络中心转发、Instruments 性能实测。以上通过前，5.5.0 保持预发布状态。

## [5.4.0] - 2026-12-02

版本 `5.4.0`，构建号 `54000001`。本版本为发布候选（Release Candidate）：完整 CI 门禁（1242+ 项测试、SwiftLint、许可证、IPA 校验）已通过，但真机验收尚未完成，因此先以预发布形式提供，真机验收通过后转正式版。OTA 稳定通道保持 5.3.0，5.4.0 通过 beta 通道分发。

### 新增 — Aurora 界面

- Aurora 界面正式整合：五大导航（首页、工具、网络、工作室、我的）、七套主题、全局搜索、收藏与最近使用，全部由单一功能注册表驱动（62 项），本版本已逐项核对每项的状态与路由。
- 点按功能直接打开，不再经过中间详情页、不需要第二次点按。经典界面保留，通过共用开关切换（经典界面关于页 → 界面分组，或 Aurora 我的页开关），无需重启、不删除任何数据。

### 新增 — 网络中心

- 网络中心正式整合：订阅导入与节点管理、智能路由、DNS 模板与诊断，沿用既有生物识别锁保护。网络中心与节点订阅已在 Aurora 中转正并提供直达路由。

### 变更 — OTA 安全加固

- 根清单签名校验改为强制：客户端校验 `manifest.sig`（对清单原始字节的 Ed25519 签名），签名缺失或无效时失败关闭。
- 签名密钥轮换与撤销：经校验的根清单可公告后继密钥；被撤销的密钥 ID 会被拒绝。管理工作流新增 `revoke-key` 动作。
- 六个 OTA 接口的健康检测（根清单、根签名、通道清单、资源索引、公告、撤销列表），并在更新中心提供入口。
- Aurora 我的页「数据与更新」分组中，软件更新入口置顶。

### 已知限制

- 侧载 / OTA 分发的 IPA **不包含** PacketTunnel 扩展；数据包转发需要正式签名构建，且待真机验收。
- 三个高级条目（启动图、文件浏览器、仪表盘高级条目）从 Aurora 打开时仍进入经典界面。
- 待真机验收：OTA 应用内更新流程、网络中心数据包转发、Aurora 其余页面、Instruments 性能实测。

## [5.3.0] - 2026-12-02

版本 `5.3.0`，构建 `53000001`，经 OTA 自动化发布流水线发布；IPA 与 SHA256 校验文件见 GitHub Release `v5.3.0`。OTA 全流程仍待真机验收，不标记为已真机验证。

### 新增 — OTA 远程更新中心

- 设置页新增「软件更新」：启动自动检查与手动检查、当前/最新版本与构建号展示、Stable/Beta/Nightly 三通道、语义化版本比较、iOS 兼容性检查、中英文更新日志、发布时间与安装包大小。
- 下载支持进度、速度与剩余时间显示，暂停/继续/取消、断点续传与网络异常自动重试、Wi-Fi 环境优先下载、下载前存储空间检查与 SHA256 完整性校验。
- 发布清单 Ed25519 数字签名验证，防旧清单重放与恶意降级；历史版本浏览、忽略指定版本、已撤回版本警告；下载完成后经系统分享菜单交给签名工具安装；下载缓存管理；更新前配置备份。
- 远程资源中心：网络规则、DNS 模板、广告过滤规则结构、设备数据库、MG 键名数据库、兼容矩阵、壁纸索引、教程、常见问题、预定义主题、诊断规则与官方推荐列表等版本化远程数据，带 SHA256 校验、原子替换、回滚上一版本、恢复默认资源与离线缓存。
- 消息中心：新版本、维护、功能上线、安全提醒、兼容性提醒、紧急通知与普通公告，支持已读/关闭记录；高严重程度安全公告持续展示。
- 功能开关支持最低 iOS、最低客户端版本与灰度百分比控制，只分发数据配置，不下发可执行代码。
- 开发者管理后台：`docs/admin/` 静态管理页；全部管理操作经受保护的 GitHub Actions 工作流（workflow_dispatch）以 GitHub 身份执行，审计来自 Actions 运行记录与仓库提交历史；Token 与私钥不写入 App、前端代码或仓库。
- OTA 文档：`docs/OTA.md`、`docs/OTA-ADMIN.md`、`docs/OTA-RESOURCES.md`、`docs/OTA-RELEASE.md`、`docs/OTA-INSTALL.md`、`docs/OTA-FAQ.md`。

### 并入 — 5.1.3 性能修复（来自 PR #28）

- PR #28 的 5.1.3 热修复代码并入本版一同发布，不再单独发版：性能采样上限、IPA 安全审计空白页修复（List 根页面被嵌入 ScrollView 宿主的问题）、静态卡片去除 interactive 玻璃以降低滚动卡顿。PR #28 本身保留待用户决定关闭，其代码变更已由本版承载。

### 说明

- 普通非越狱 iOS 不能静默替换自身：OTA 只负责下载与校验 IPA，安装由用户通过合法签名工具完成（见 `docs/OTA-INSTALL.md`）。
- OTA 全流程尚待真机完整验收，不标记为已真机验证。
## [5.1.3] - 未发布

候选构建 `51000004`。针对 5.1.2 真机反馈的流畅度热修。此条目不代表已完成真机验收：5.1.3 先以预发布形式提供，待真机复验滑动流畅度与 DVT 配对无回归后再转正式版。

- GlassCard：静态内容卡片改用 regular（非 interactive）Liquid Glass。interactive 玻璃会持续重算折射与高光，是 5.1.2 真机滑动掉帧的头号嫌疑；真正的交互控件保留各自的 interactive 样式。
- GlassBackground：三个全屏光斑不再使用实时模糊（半径 80–90），改用径向渐变实现同样的柔和衰减，背景成为静态栅格，滑动时不再逐帧重合成。
- 修复：IPA 安全审计页在 5.1.2 真机上打开为空白。该页根视图为 List（自带滚动容器），却被嵌入 ScrollView 宿主，高度塌陷为零。两处宿主均已修复：首页诊断详情页改为直接宿主，控制台诊断页改为导航入口整页打开。
- PerformanceMonitor：每个 label 的采样上限为 512 条（超出丢弃最旧），不再无上限增长；新增上限回归测试。
- DVT 配对实现未做任何改动，处于回归保护之下。

## [5.2.0] - 未发布

新增网络中心基础兼容测试版，提供本地订阅与节点管理、服务器 TCP 测速、公开端点检测、DoH 诊断及加密备份。

## [5.1.2] - 未发布

候选构建 `51000003`。此条目不代表有 IPA、已创建 Release 或已完成真机验收。

- 退役 Reloc MFi 入口，保留 DVT 定位路线。
- 保留七大功能分类、统一功能卡片、Liquid Glass 设计与 BrandMark 更新。
- 将遗漏的功能卡片、分类、UI 和工具路由测试接入 Xcode 测试目标。
- 快照候选与 XCTest 证据仅上传为附件供审核，不回写源码分支。

DVT 配对、地图蓝点移动和三种主题均待真机验证。见[验证记录](docs/RELEASE_5_1_2.md)。

## [5.1.1] - 未发布（2026-11-30 准备）

基于 5.1.0 源码历史的补丁更新。应用内版本 `5.1.1`，构建号 `51000001`；预期 IPA 文件名 `LilaShift_5.1.1.ipa`。确切源码、CI 与产物证据见 [5.1.1 记录](docs/RELEASE_5_1_1.md)。此条目不代表已经公开发布或完成真机验证。发布后为**正式版**（非预发布）。

### 修复 — DVT 配对（2026-11-30 真机失败）

- At 在 5.1.0 上真机配对失败（iPhone Air，iOS 27.0.1）：设定里出现「Pair with LilaShift」，输完 6 位锁屏密码后页面一直转圈，无成功、无报错。根因：用户去设定后 iOS 挂起 App，整个配对 accept 运行时（Rust tokio + Swift 倒计时/超时）随进程一起冻结——设备连上监听端口、发出握手，等不到任何回应。5.1.0 的配对路径上没有任何后台保活。
- 后台保活：`BGContinuedProcessingTask`（同栈已发布应用 AltLoad 同款）于 `startPairing()` 提交、accept 结束释放，另加约 30 秒 `beginBackgroundTask` 桥接（仅过渡）。
- 拆分 accept：Rust 只绑定并生成身份（`pairable_host_prepare`）；Swift 用 NetService 发布、自持 POSIX 监听（不再有不可见的 mdns-sd 广播、不可观测的端口/连接）。拆分 API 在 pin 住的 idevice 提交 `c8fff6d7` 内已存在，无需移 pin；唯一的本地 Rust 补丁是设码器（`FFI/patches/idevice-fix14-preset-code.patch`）。
- 预置 6 位码：离开 App 前生成、写入句柄、显示、投递并复制到剪贴板，用户去设定前手里已有码；`startPairing()` 时请求通知授权。
- 诊断日志 D1–D5：绑定端口 / 入站连接 / PIN 回调 / accept 返回原因 / 后台任务状态，只记事件、绝不含码值或密钥，应用内可看、可导出。
- 残留防护：代际号、迟到结果丢弃、旧 accept 在途时重试被拒（`.pairingRetryBlocked`，UI 内明示）；尝试结束后广播现已停止（之前一直挂着）。
- 配对页四态区分显示：等待 / 已连接握手中 / 握手无响应 / 超时（注明停在哪阶段）。新增 16 个本地化键（2766 → 2768 键）。
- 配对修复本身**尚未真机验证**：At 用新版只试一次；若仍失败，应用内导出的诊断日志会显示 D1/D2/D3 缺了哪一段。

### 修复 — CI 发现的编译错误

- `DVTPairableHost` 存储闭包属性误写 `@escaping`（只允许在参数位置）；已删除。
- `DVTPairingAdvertiser` 的 `return nil` 在 `withLock` 闭包内无上下文类型；回调现已加显式类型。
- `DVTPairingHostRunner` 找不到 `pairable_host_*` 拆分符号：CI xcframework 缓存键（`v3`）早于 fix14 的头文件改动，CI 一直恢复旧的 fix14 前 xcframework。缓存键现为 `v4`（三处工作流），构建脚本会拒绝头文件缺拆分声明的缓存 xcframework。
- iOS 26 SDK 的 `BGContinuedProcessingTaskRequest` 须传 `title`/`subtitle`；两者现来自 `dvt.*` 本地化键。
- `DVTPairingListener` 裸 `close(fd)` 被本类的 `close()` 遮蔽；改为 `Darwin.close(fd)`。
- do/catch 外裸 `try await` 的测试函数现声明 `async throws`。

### 变更

- 版本 5.1.0 → 5.1.1，构建号 51000000 → 51000001。
- 首页快照参考图重录（4 个文件）：唯一像素差异是仪表盘顶栏版本号末位，「LilaShift 5.1.0」→「LilaShift 5.1.1」。

### 验证与限制

- 本版 CI 须在同一源码提交上通过构建、Swift 测试、SwiftLint 与许可证检查。5.1.0 的旧通过不算 5.1.1 的通过。
- 配对修复与 iOS 27.0.1 上的 DVT 定位模拟**未验证**：尚无真机证据表明 `LocationSimulation` 在 27.0.1 上生效，GeoPort Desktop 有公开的 iOS 27 报告「显示成功、地图不动」（issue #195）。验收标准是地图蓝点实际移动，不是 DVT 返回成功。

### 已知问题

- DVT 在 iOS 27.0.1 上未验证（见上）；FFI 缺口 G-1（重配对总生成新身份）、G-2（RSD 握手 UUID 无 FFI 绑定）。U-A 的发现一半已由 At 2026-11-30 真机测试证实：设定里出现「Pair with LilaShift」，mdns-sd 组播在沙盒里通；fix14 改的是 accept 路径，尚未真机验证。U-B（真实 iOS 27.0.1 定位重置窗口）仍未证实。
- 互斥仅单向：Reloc 页无法在 DVT 模拟时反向拦截自己。
- BrandMark（白底新 Logo）在深色下显示为白色方块，待截图决定。

## [5.1.0] - 未发布（2026-11-30 准备）

基于 5.0.0 源码历史的小版本更新。应用内版本 `5.1.0`，构建号 `51000000`；预期 IPA 文件名 `LilaShift_5.1.0.ipa`。确切源码、CI 与产物证据见 [5.1.0 记录](docs/RELEASE_5_1_0.md)。此条目不代表已经公开发布或完成真机验证。发布后为**正式版**（非预发布）。

### 新增 — DVT 虚拟定位，第二条虚拟定位路线（与 Reloc 并存）

- DVT 虚拟定位（idevice FFI v0.1.68，MIT，pin `jkcoxson/idevice@c8fff6d7`）：与 Reloc 并存的第二条虚拟定位路线。需要本机配对（iOS 27+ 本机配对，6 位码）与外部 LocalDevVPN 应用（`localdevvpn://enable?scheme=gestaltx`），**无需 MFi 凭据**；Reloc 仍须用户自备 MFi-v3 凭据。两条路线不得同时运行：DVT 页在 Reloc 运行时禁止开始；反向无法从 DVT 侧强制（见已知问题）。
- VPN 跳转与启动提示：明确入口按钮打开 LocalDevVPN，返回 LilaShift 后重测隧道（utun `10.7.x.x` 接口 + TCP `10.7.0.1:49152`，最多 6 秒）。回调到达不等于已连接。不做静默后台自动连；启动开关只控制是否弹出提示。
- 匹配机制 M1–M16：配对验证、隧道、RSD 握手、DVT 通道与保活按机制逐条显示成功 / 失败 / 超时 / 需重新配对四态，恢复文案区分明确（VPN 未连绝不报成配对失效）。
- 会话级生效确认：`set` 后 App 自读一次定位，仅当坐标在 100 米内**且** `isSimulatedBySoftware` 为真时才报已确认。这不证明地图蓝点已移动。
- 本地化：新增 124 个 `dvt.*` 键，覆盖全部 10 个语种（2626 → 2750 键）。除英文外的 6 个非中文语种暂用英文值兜底、待真实翻译；繁体中文已翻译。

### 新增 — 深色修复与新 Logo

- 深色 token 层：`gestaltAccent`、`lavenderDeep`、`lavenderBlue` 改为按深浅自适应（浅色值冻结）；深色下状态色提亮；深色 hero 卡改用独立卡片色（`#402E66`，比深色页底亮一档）。正文级 token 深浅两变体均达 WCAG AA 4.5:1，由新增的 `DVTDarkContrastTests` 覆盖（浅色状态色本就未过 AA、保持冻结，见测试内的钉死原值用例，不是重新评级）。
- Reloc 页深色修复（R9/R10）：`RLTheme` 颜色按深浅自适应；删除已死的第二套外观状态 `AppAppearanceMode`（`CredentialStore.swift` 剩一行历史注释）。
- 新 Logo：AppIcon 与 AppMark 同换紧凑版双 L 标（1024×1024，SHA-256 `90942a27…b200`），旧紫花标退役。白底新标在深色下的展示待截图决定（见已知问题）。

### 变更

- 版本 5.0.0 → 5.1.0，构建号 50000003 → 51000000。导航接线：目录 45 → 46 页、91 → 92 项；目的页 10 → 11；首页分区 10 → 11。
- 修复验证发现的编译错误：`GlassSecondaryButtonStyle` 曾用未定义的 `Color.heroTint`，现改用 `GlassTokens.heroTint`。
- 三个范围外计数断言同步到新总数（W11LiquidGlassTests、W12PairingGuideTests、CamloStudioTests：45/91 → 46/92）。

### 验证与限制

- 本版本的构建、Swift 测试、SwiftLint 与许可证检查须在同一源码版本上通过。5.0.0 的通过记录不能作为 5.1.0 的通过依据。
- 本版本的真机安装、eSIM、Apple Intelligence、恢复行为与 DVT 定位模拟均未实测。不宣称无风险升级或可量化的性能提升。
- DVT 在 iOS 27.0.1 上**未验证**：无真机证据表明 `LocationSimulation` 在 27.0.1 上生效，且 GeoPort 桌面版有 iOS 27 下“显示成功、地图不动”的公开报告（issue #195）。验收标准是地图蓝点实际移动，不是 DVT 返回成功。

### 已知问题

- DVT 在 iOS 27.0.1 上未验证（见上）；FFI 缺口 G-1（重配对总生成全新身份）与 G-2（RSD 握手 UUID 尚无 FFI 绑定）；未证实项 U-A（iOS 沙盒内 Rust mdns-sd 组播是否可用）与 U-B（iOS 27.0.1 真实定位重置窗口；保活取最保守的公开先例 5 秒）。
- 互斥仅单向：Reloc 页无法在 DVT 模拟运行时自我拦截。
- BrandMark（白底新 Logo）在深色下显示为白色方块，待截图决定。

## [5.0.0] - 未发布（2026-11-28 准备）

基于 4.2.1 源码历史的重大更新。应用内版本 `5.0.0`，构建号 `50000003`；预期 IPA 文件名 `LilaShift_5.0.0.ipa`。确切源码、CI 与产物证据见 [5.0.0 记录](docs/RELEASE_5_0_0.md)。此条目不代表已经公开发布或完成真机验证。

### 新增 — Wave 1 诊断与审计（23 项功能）

- 设备诊断（W1，借鉴 DeviceKit，MIT）：实时屏幕指标（点/像素/缩放）、生物识别状态、低电量模式、亮度与可用磁盘空间，另有机型表（iPhone 6 至 iPhone 18 Pro Max，含 iPhone Air `iPhone18,4`）与已公开的屏幕参数。不引入 DeviceKit 依赖，读数均用公开 iOS API。
- 结构化日志（W2）：分级操作日志，支持搜索、筛选与 JSON/纯文本导出。只记录本 App 自身的操作事件，不含任何网络请求记录。
- IPA 安全审计（W3，借鉴 WQGuard，MIT）：Mach-O 解析（胖二进制、加载命令、`svc #0x80` 扫描）、代码签名 SuperBlob / Slot 5 XML / Slot 7 DER 分析、IPA 包扫描（Zip-Slip 与解压炸弹防护）、四级裁决威胁库、CVE 雷达（13 项分数已按 NVD 逐条重核，未采用上游分数），以及 JSON/Markdown/纯文本报告导出。
- MobileGestalt 键值表（W4）：943 个 Apple Wiki 键名与可读名及描述，已与 worstgestalt（GPL-3.0，不是 AGPL）逐键核对，另有 122 个已审校的简体中文名。键值表由紫序自有生成器重新生成，未复制上游文件。
- 网络探针（W5，借鉴 ip-tools，MIT）：无特权 ICMP socket 的 ping 与 traceroute，含最小/平均/最大/标准差/抖动/丢包统计，以及经 RIPEstat 的出口 ASN/BGP 查询。私网地址在请求前即被拒绝；离线时如实显示离线状态。
- 文件浏览（W6，借鉴 Erosion-CN v1.0.8 / WQFiles，GPL-3.0）：多选批量分享与打包 ZIP、递归文件夹导入（保留两者或覆盖）、只读跨应用浏览与各应用缓存统计，以及开屏广告路径表（全部路径标注“待核实”）。未做批量删除、广告锁定与跨应用清理。
- 导航接线：5 个新页面加入功能目录（页面项 13 → 18，总数 59 → 64）与首页诊断分区（11 → 15）。MG 键值表增强现有字段编辑器，不新增页面。
- 本地化：补齐 Wave 1 缺失的 281 个字符串，覆盖全部 10 个支持语种（共 1934 键），本地化测试重新全绿。12 个在 `L(...)` 键内带首尾空格的片段键已在代码中修复（空格移入拼接处），渲染出的英文输出不变。
- 许可证：Wave 1 第三方声明并入 `THIRD_PARTY_NOTICES.md`（§12），新增 3 份 bundled MIT 文本（DeviceKit、WQGuard、ip-tools）；应用内声明保持字节一致。

### 新增 — 与 4.2.0 及官方接口版合并（构建号 50000002）

- 一个 IPA 同时包含完整的 4.2.0 功能集（已核实：4.2.0 正式版的 425 个文件全部在本树中，不缺任何一项，无需补回）与官方接口版新增功能及 Wave 1 诊断功能。隔离的官方接口树是剥离的 CI 树（删了 465 个文件）；这些删除一项都未带进合并——本次合并只加不删。
- 官方接口工具（新增“官方接口工具”页、7 个新目录页，页面 18 → 25、总数 64 → 71）：屏幕亮度写入（写后读回核对、切后台自动恢复）、离线 Apple Intelligence 报告读取、资源监控（本进程内存曲线、内存压力事件、累计流量）、经 RIPEstat 的网络出口检查、视差壁纸工坊（导出静态 PNG）、本地 plist 工作区（只改应用内副本、逐键差异、写后读回核对、可恢复原始或上次备份）、会话操作日志，以及三档应用外观切换（浅色 / 深色 / 跟随系统；默认浅色，与 4.2.0 行为一致）。
- 接线修复：Wave 1 的四张卡（设备诊断、结构化日志、IPA 审计、网络探针）现也挂在“高级与诊断”页上，之前指向该页的目录项不再是死胡同。
- 未合并：平行的 `LilaShift.xcodeproj` 工程、独立的 `LilaShiftApp.swift` 入口、`UnavailableLegacyView` 的“不支持”清单（在完整树里其说法不成立——它列出的功能在这里都能用）、不完整的 `PrivacyInfo.xcprivacy`、仅供 CI 的 `check-merged-offline.yml` 工作流，以及 `Package.swift` 第二套构建系统。这些都不是功能损失，原因见合并记录。


### 新增 — Wave 2（21 项功能加 Liquid Glass 界面统整，构建号 50000003）

- AppleLens iOS 子集（W7，借鉴 AppleLens，MIT）：透明报告/日志解码（本机解码，不上传）、结构化故障翻译器、iOS 出口/QUIC/TLS 探针。独立实现，未复制上游代码。
- 实时监控图表（W8）：本进程内存实时曲线、内存压力趋势、累计流量统计与运行时间，每项均标注统计口径。
- Camlo 创作子集（W9，Camlo 1.3.4，GPL-3.0）：上滑变身工坊、裸眼 3D 视差、AI 抠图破框、粒子流光、视频/Live 动态锁屏、昼夜双生、120Hz 试穿预览（仅预览，不宣称帧率）、已装锁屏管理、X-Ray 透视/导出。只导出不写锁屏，不直写 PosterBoard。
- AirCard（W10，AirCard-iOS 1.3.2，MIT）：钱包卡面个性化、锁屏密码键盘主题、配对文件导入导出与设备自配对指引。只预览与导出，尚无写入路径，不出现无功能按钮。
- Liquid Glass 界面（W11）：深色/浅色/跟随系统的应用外观（默认浅色，与 4.2.0 一致）、统一按钮/弹窗/设置页、动画/触觉/过渡、新功能图标、分类搜索与简体中文。
- 上游配对（W12，GestaltX v1.1.1，GPL-3.0）：设备配对与通知声音捕获指引，对照上游流程编写。只给指引，不在本 App 内配对或采集。
- 导航接线：19 个新页面加入功能目录（页面项 25 → 44，总数 71 → 90）。
- 本地化：Wave 2 新增 269 个字符串，覆盖全部 10 个语种（1986 → 2255 键）。
- 许可证：Wave 2 第三方声明并入 `THIRD_PARTY_NOTICES.md`（Camlo GPL-3.0、AirCard MIT、AppleLens MIT）；应用内声明保持字节一致。AirCard 已列入应用内关于页，许可证检查限定恰好 18 项。

### 变更

- 版本 4.2.1 → 5.0.0，构建号 42000002 → 50000002。README 新增版本徽章，由许可证检查校验。
- 4.2.1 的维护改动（ZIPFoundation 0.9.21、本地化补齐、治理/CI）继续包含在基线中。

### 验证与限制

- 本版本的构建、Swift 测试、SwiftLint 与许可证检查须在同一源码版本上通过。4.2.1 的通过记录不能作为 5.0.0 的通过依据。
- 本版本尚未在真机上测量安装、eSIM、Apple 智能、恢复行为与性能。不宣称无风险升级或未经测量的性能提升。
- Wave 1 仍需真机的项目：`iPhone18,4` 机型映射与 Display Zoom 判定、生物识别各状态、iOS 27.x 沙盒内的无特权 ICMP、14 条开屏路径、真实签名 IPA 的 DER Slot 7 回归。Wave 2（AppleLens 诊断子集、实时监控图表、Camlo 创作子集、AirCard 钱包主题、Liquid Glass 界面、上游配对/通知声音捕获）已在本版本内（构建号 50000003）。Wave 2 仍需真机的项目见各功能记录：真实网络下的 QUIC/TLS 探针、真实锁屏上的 Camlo 导出效果、对照真实上游 App 的配对指引。

## [4.2.1] - 未发布（2026-11-27 准备）

基于 4.2.0 源码历史的维护更新。应用内版本 `4.2.1`，构建号 `42000002`；预期 IPA 文件名 `LilaShift_4.2.1.ipa`。确切源码、CI 与产物证据见 [4.2.1 记录](docs/RELEASE_4_2_1.md)。此条目不代表已经公开发布或完成真机验证。

### 修复

- ZIPFoundation 0.9.20 → [0.9.21](https://github.com/weichsel/ZIPFoundation/releases/tag/0.9.21)，固定提交 `e7048f0569f0ba37df26f8357f560b9d25e9a284`。上游修复包括损坏压缩包异常与连续符号链接的路径校验问题；保留应用自身的路径、体积、CRC 与符号链接检查。
- 补齐 4.x 壁纸、恢复、监控及存档界面缺少的各语言本地化条目，保留警告含义与格式占位符；交付前继续要求本地化检查通过。
- 关于页的开源链接改为校验 HTTPS URL，无效链接显示普通文字，避免强制解包。移除未使用的 `GestaltManager` 状态订阅（PR #25）。
- 更正文档的恢复范围与入口说明：备份页全局恢复不覆盖锁屏文字、通知文本或铃声；当前「系统设置」界面尚无独立 Restore/Revert（还原）按钮，存在底层恢复方法不等于已有可点击入口。
- 草稿发布显式指向实际编译的源码提交，避免标签意外落到旧默认分支；手动选择其他 ref 时，构建记录也使用真实检出的 SHA。

### 变更

- 整合 PR #20–#24 的治理及 4.x 文档、CI 改动，保留 4.x 应用源码并纳入旧 `main` 历史。退役旧 `main` 独有的 30 个一次性补丁工作流，其余共享维护工作流仍待逐项审核。
- 普通构建、测试、lint 与许可检查采用仓库最小只读权限。移除自动创建或覆盖 Release 附件的行为；手动流程创建草稿，并拒绝覆盖已存在的发布或版本标签。
- 继续使用免费的标准 `xcode-27`、`ubuntu-latest` 环境。SwiftLint 改用 `xcode-27`，固定并校验 0.65.1 可执行文件，不关闭检查规则。
- 每份 IPA 附带 SHA-256 文件与构建 manifest，记录源码、版本、工具链及依赖锁定信息。IPA 产物保留 14 天，快照产物保留 7 天。
- 同步中、英、日三语的当前源码、下载与构建说明；保留历史发布证据，区分最新上游核查与实际引入的代码。

### 验证与限制

- 本次整合版本必须在同一源码版本上通过 IPA 构建、Swift 测试、SwiftLint 和许可检查。4.2.0 或单个旧 PR 的通过记录不能替代 4.2.1 验收。
- 本版尚未测量真机安装、eSIM、Apple Intelligence、恢复行为及性能；不声称升级无风险或已有实测性能提升。
- 本维护更新不加入 Erosion-CN v1.0.7 的去广告路径，也不加入配对或声音捕获；保留原有写入/恢复守卫及历史功能决定。

## [4.2.0] - 2026-11-19

导航归类重构（Stage 14）。基于 4.1.0 正式版（分支 `feature/lilashift-4.0-quality-upgrade`，提交 `4dbc674`）加 Stage 14 归类重构批构建。应用内版本 `4.2.0`，构建号 `42000001`；IPA 文件 `LilaShift_4.2.0.ipa`（bundle `com.huami.gestultx`，最低 iOS `26.0`）。

### 变更（相对 4.1.0）
- 首页四张卡（一键解锁、仅开启 AI、仅 Siri AI 模式、eSIM 与地区）现在各进各的专属页，不再全部打开同一个长长的一键解锁页。
- 工具 Tab 不再内联一键解锁族的卡片，只保留分类网格、诊断摘要与操作区。
- 归类统一到工具页的 7 组；FeatureCatalog 目的地映射与 ToolGroup 映射现已一致（同一张映射表，有测试覆盖）。
- 首页标题改为读真实 bundle 版本，不再是写死的“LilaShift 3.0”。

### 注意
- 预设与目录条目没有增减（46 预设 / 59 目录项）。两个新页面（Siri AI 模式、eSIM 与地区）从首页常用功能磁贴与目录进入，不占首页 section——首页仍为 8 个 section。
- 首页、一键解锁页、工具页的快照基线已删除，待 CI 重录；三个新目的地快照在首次运行时录制。

## [4.1.0] - 2026-11-18

正式版。基于分支 `feature/lilashift-4.0-quality-upgrade` 的 4.0.0 基线提交 `6c8c4aba` 加 Stage 13 功能批构建。应用内版本 `4.1.0`，构建号 `41000001`；IPA 文件 `LilaShift_4.1.0.ipa`（bundle `com.huami.gestultx`，最低 iOS `26.0`）。

### 新增（相对 4.0.0）
- App Audio Library：用自定义音频替换通知音，按上游 GestaltX v1.1.1 1:1 移植（GPL-3.0，已署名）。覆盖已在容器内露出通知音的 App；捕获指引（用于声音在 App 包内的应用）需要配对与设备连接，推迟到后续阶段——见 Stage 13 实施记录。
- 锁屏文字（目录集成）：系统设置页本身已在 4.0.0 中（按上游 GestaltX v1.0.6 1:1 移植）；Stage 13 新增目录指针条目（可在搜索与目录中发现）与版本哨兵门控（被封堵的版本显示停留/降级指引而非误导性错误）。备份页全局恢复不覆盖锁屏文字、通知文本或铃声；当前「系统设置」界面尚无独立 Restore/Revert（还原）按钮，存储层和模型中的恢复方法尚未接入可点击的还原入口。
- 上游 v1.1.1 全量对照中其余可移植项（对照表见 Stage 13 实施记录）。
- 日文 README（README_JA.md），由英文 README 翻译并适配至 4.1.0——包含 App Audio Library、锁屏文本条目与 iOS 27.3 beta 2 提示。初版翻译，待母语者校对。

### 注意
- 新功能适用于 iOS 27.0–27.3 beta 1。苹果已在 iOS 27.3 beta 2 中封堵底层机制，如需使用这些功能请勿升级超过 27.3 beta 1。

## [4.0.0] - 2026-11-18

正式版。基于分支 `feature/lilashift-4.0-quality-upgrade` 的提交 `7c6df01` 构建（代码基线；同分支随后还有一次仅改文档的版本一致性修复）。应用内版本 `4.0.0`，构建号 `40000001`；IPA 文件 `LilaShift_4.0.0.ipa`（bundle `com.huami.gestultx`，最低 iOS `26.0`）。

### 新增（相对 3.0.0）
- MG 实时监控与键值库（77 条种子键、版本哨兵、兼容性模型）。
- 高级备份与差异恢复（BackupEngine/RestoreEngine）。
- 智能诊断中心（DiagnosticsEngine，含修复建议与性能区）。
- 应用存档与缓存分析（沙盒合规 ZIP 存档；不做第三方应用备份）。
- 壁纸与个性化中心（WallpaperLibrary；无公开 API 可设系统壁纸或他人 App 启动图，「应用」指导出到相册加指引）。
- 性能优化（拨号盘导入/缩放、MG 键表搜索防抖、诊断缓存、PreviewImageCache、PerformanceMonitor；不编造指标，基线只写测量方法）。

### 已验证
- Run Swift Tests #429：744 执行、3 跳过、0 失败；Build IPA #431 绿；SwiftLint #178 绿；均在提交 `7c6df01` 上。

## [3.0.0-rc.1] - 预发布（非稳定版）

由 `feature/lilashift-3.0-dashboard` 分支构建，提交 `37c4a36`
（`37c4a368c73ec80654c8b395387abea9a24915f6`，包含 fix4 提交 `7020964`）。App 内版本号 `3.0.0`，build
`30000002`；IPA 文件 `LilaShift_3.0.0.ipa`（包名 `com.huami.gestultx`，
最低 iOS `26.0`）。`rc.1` 是发布/标签层面的命名；Xcode 工程里的
marketing version 仍为 `3.0.0`。

### 新增（相对 2.0 / 1.0.7）
- LilaShift 3.0 首页：轻量首页（真实设备读取与待应用更改状态）；53 项 11 分类的功能目录（40 个预设项 + 13 个页面项，版本化 JSON + SHA-256 sidecar 排序）；8 状态统一兼容性模型（`nativeSupported`、`modifiable`、`enabled`、`staged`、`needsRestart`、`unverified`、`unsupported`、`readFailed`）；带二次确认的历史恢复视图；诊断缓存（`HomeDiagnosticsCache`，11 张诊断卡移至二级页、`LazyVStack`、移除 iOS 26+ 阴影）。
- 本预发布文档：`README.md` / `README_ZH-CN.md` 重写为 3.0.0-rc.1 产品主页，`docs/` 下新增简体中文安装 / 使用 / 兼容性 / 备份还原 / 故障排查 / 功能 / FAQ 一步一步教程，以及 `COMMUNITY.md`、`SECURITY.md`、`CONTRIBUTING.md`。各安装方式的验证状态见 `docs/INSTALL_ZH-CN.md`。
- 开源审计（2026-11-14）：逐项来源记录 `docs/OPEN_SOURCE_REFERENCES.md`（16 个项目）与逐功能来源映射 `docs/FEATURE_ORIGIN_MATRIX.md`；关于页重建为开源贡献者中心；20 个文件完成版权头规范化；新增 `scripts/check-licenses.py` 与 Check Licenses 工作流。

### 修复
- AboutView 标题栏：3 处 `Section(L(...))` + `footer:` 写法没有对应的 SwiftUI 重载，现已改用显式 `header:` / `footer:` 视图（提交 `7020964`）。
- HomeDiagnosticsCache / 并发测试修复（提交 `7020964`）：测试夹具改用真实的 `GestaltKeys.*` 键，不再用字面 `"regionCode"` / `"productType"` 字符串；`LilaRecommendation` 相等比较忽略 `id` / `createdAt`，`DeviceFingerprint` 相等比较忽略 `recordedAt`（与摘要规则一致）；新增回归测试 `tests/DiagnosticsEquatableTests.swift`。
- `HomeDiagnosticsCache.swift` 已补 `import Combine`，`ObservableObject` / `@Published` 可在 CI 中解析（此前修复见 `0a429e9`）。

### 移除
- NeoSpring/Ketamine WebKit 注销实现已移除（删除 `GestaltX/NeoSpringView.swift`，2026-11-14）：NeoSpring 在任何地方均未声明许可证，因此不再随本版分发。改为手动重启设备提示，绝不假装自行重启 SpringBoard。

### 本 HEAD 已知缺口（2026-11-15，提交 `37c4a36`）
- **本版无真机验证。** 安装、eSIM 开通、Apple Intelligence 开通与还原均未在真机上为 3.0.0-rc.1 测试过。`docs/INSTALL_ZH-CN.md` 中无法从仓库核实的安装步骤均已标为待验证。
- **本提交的 CI 状态尚未在本日志中确认。** fix4 提交（`7020964`）落在上次记录的测试运行之后；发布前请先看 `README.md` 里的 workflow 徽章确认最新运行结果。此前记录：Tests #129 在整合前 HEAD（`096330e`）通过；Tests #137 与 IPA #138 在整合后 HEAD（`86e32b4`）失败（缺 `import Combine`，已修）。
- 8 张快照基线待 CI 渲染新图后重录（阴影移除与新增排序/隐藏 UI）；10 张新增 Phase H 快照参考在首次 CI 运行时录制，须在后续提交中提交。
- `Package.resolved` 只锁定了 ZIPFoundation，工程同时要求 SnapshotTesting 1.19.7——须在 Xcode 环境中运行 `xcodebuild -resolvePackageDependencies` 解决。
- 尚无真实 3.0.0-rc.1 构建的截图；此处不声称有。
- 写本文档时 `v3.0.0-rc.1` 标签与 GitHub Release 尚不存在，随预发布发布时创建。

## [Unreleased]

## [3.0.0] - 开发预览版（未正式发布）

> 已被上方的 [3.0.0-rc.1] 取代（针对当前 HEAD）。以下条目保留为 3.0 开发预览版的历史记录。

### 新增
- 全新 3.0 轻量首页：展示真实设备读取状态和待应用更改数量，避免首次打开即渲染所有复杂诊断卡。
- 将解锁、诊断、备份恢复、预设个性化分成独立的导航页面；旧版工具页仍可从「全部工具」进入，确保功能可回退。
- 首页快捷入口支持系统原生重新排序，设置保存在本机；自动修复旧版或异常排序数据。
- 新增首页排序单元测试，3.0 分支构建 IPA 和 XCTest 可通过 GitHub Actions 自动触发。
- 3.0 整合（C–I 阶段）：8 分区首页、53 项 11 分类的功能目录（统一排序规则，版本化 JSON + SHA-256 sidecar）、8 状态统一兼容性模型、带二次确认的历史恢复视图、诊断缓存（`HomeDiagnosticsCache`，11 张诊断卡移至二级页、`LazyVStack`、移除 iOS 26+ 阴影），Swift 测试函数共 356 个。
- 构建号 30000001 → 30000002；版本号保持 3.0.0。

### 新增（开源审计，2026-11-14）
- 开源审计：逐项来源记录见 `docs/OPEN_SOURCE_REFERENCES.md`（16 个项目），逐功能来源映射见 `docs/FEATURE_ORIGIN_MATRIX.md`。
- 关于页重建为开源贡献者中心：每个实际使用或参考的项目各为一条，含作者、使用关系、关键技术、许可证与源码链接；第三方许可证均来自 App 内置的真实文本；附完整源码链接与免责声明。
- 20 个实际使用或改编第三方代码的文件完成版权头规范化（SPDX + 原始来源 + 修改说明）；GestaltEdit 许可证由 PolyForm Noncommercial 1.0.0 更正为 GPL-3.0-or-later；ZIPFoundation MIT 文本更新为 2017-2026（与上游逐字节相同）。
- 新增许可证合规检查脚本 `scripts/check-licenses.py`（每次 IPA 构建时由 check-licenses 工作流运行）与 `tests/ThirdPartyNoticesTests.py` 中的许可证一致性测试。

### 移除（Respring 授权，2026-11-14）
- 移除 NeoSpring/Ketamine WebKit 注销实现（删除 `GestaltX/NeoSpringView.swift`；用户决定方案 c）。该技术无可验证授权：NeoSpring（rooootdev/neospring）在任何地方均未声明许可证。本构建不再包含任何注销代码。注销操作改为手动重启设备提示，绝不假装自行重启 SpringBoard。见 `docs/OPEN_SOURCE_REFERENCES.md` §3–§4。

### 待验证
- 整合后 3.0 分支的 GitHub Actions 构建：Tests #129 已在整合前 HEAD（096330e）通过；整合后 HEAD（86e32b4）的 Tests #137 与 IPA #138 因 `HomeDiagnosticsCache.swift` 缺少 `import Combine` 而失败（修复进行中）。真机性能尚未验证。
- 8 张快照基线待 CI 渲染新图后重录（阴影移除与新增排序/隐藏 UI）；10 张新增 Phase H 快照参考在首次 CI 运行时录制，须在后续提交中提交。
- NeoSpring 注销：已于 2026-11-14 决定并处理（用户选方案 c，移除/替换）；实现已删除，关于页将 Ketamine 与 NeoSpring 标记为已暂停。重新集成须先找到来源清楚、许可兼容的实现，并经独立审计与测试；见 `docs/OPEN_SOURCE_REFERENCES.md` §4。
- `Package.resolved` 只锁定了 ZIPFoundation，工程同时要求 SnapshotTesting 1.19.7——须在 Xcode 环境中运行 `xcodebuild -resolvePackageDependencies` 解决。



### 新增

- 新增 SnapshotTesting UI 回归测试，覆盖关键 SwiftUI 卡片（预设目录、智能故障诊断、个性化中心、系统健康评分——未读取与已填充两种状态，固定 390×844 布局、浅色特征），以及诊断卡片的确定性输入数据文本快照（电池未知/已知、连接未读取/已读取、固定目录的缓存条目）。诊断扩展卡片本身特意没有图片快照：其缓存区显示的是实时容器大小，会随测试执行顺序变化。快照参考在首次 CI 运行时录制（`record: .missing`），存入 `tests/__Snapshots__/ViewSnapshotTests/`，须在后续提交中提交；详见 `docs/SNAPSHOT_TESTING.md`。
- 新增 SwiftLint，采用最小规则集（`.swiftlint.yml`，仅启用当前代码已通过的规则），并新增 SwiftLint CI 工作流，在每个指向 `main` 的 PR 上运行。
- 新增发布系统：`GestaltX/ReleaseNotes.swift`（版本解析/校验与 Markdown 渲染）、`scripts/prepare-release.py`（校验并可选提升 Xcode 工程中的版本号、根据 PR 列表生成发布说明、验证 IPA 并记录其 SHA-256），以及仅可手动触发的 Prepare Draft Release 工作流（构建 IPA 并创建 DRAFT GitHub Release，绝不自动发布，标签已存在时大声失败）。

## [1.0.7] - 2026-11-13 - LilaShift 2.0

构建号 `11130112`。完整源码的 LilaShift 2.0 项目（本仓库），基于上游 GestaltX v1.0.7 加 PR #126。

### 新增

- 新增「国行一键解锁」，为兼容的国行 eSIM 机型一次配置：eSIM 缓存标记、美国地区代码（`LL`，销售地区不动）与 6 项 Apple 智能预设（Apple 智能、音频智能、个人翻译、照片消除、手写合成、常听 Hey Siri），共 9 项暂存更改，查看后统一应用。若无法验证 eSIM 缓存布局，整组暂存会停止并显示原因；地区代码与 AI 仍可通过各自预设单独设置。一键还原可将 9 项恢复为已记录的原值。
- 重新设计工具首页、预设分组页与更改确认页为 Liquid Glass 风格：新增共用玻璃组件（`GlassBackground`、`GlassCard`、玻璃按钮样式、`GlassFeatureRow`、`GlassCategoryTile`、`GlassStatusBadge`、`GlassBottomBar`），基于 iOS 26 原生 `glassEffect` / `GlassEffectContainer`，带 Material 回退，支持降低透明度、减少动态效果、大字号与深浅模式；国行一键解锁状态卡实时显示 eSIM、地区代码与 Apple 智能状态；预设按分组展示，每项显示状态与待应用更改数量；更改确认页汇总国行一键解锁项目的前后对比值与技术详情。底部标签栏仍使用 iOS 26 原生玻璃标签栏。
- 将 Liquid Glass 主题改为浅紫色（页面背景 #F6F3FF、玻璃 #EAE1FF、主紫 #8652DC）：浅紫玻璃解锁卡与分类卡片、紫色渐变主按钮、浅紫玻璃标签栏；深色模式保持可读的深紫玻璃主题。新增作者徽章、由真实读取状态驱动的读取进度卡（不定式——上游读取路径不输出数字进度，因此不编造百分比）与应用进度卡（备份 → 写入 → 校验 → 完成，由会话日志中的真实写入流程驱动）。
- 「关于」页新增「开源与鸣谢」区域：原项目 GestaltX（作者 huamidev）、增强版维护者 @steam8871、GNU GPL v3.0 许可证与原项目地址，并提供应用内许可证文本与源码链接；原项目其他贡献者鸣谢保持不变。
- 借鉴 Erosion-CN 加固写入路径（未照抄代码）：原地写入（`F_FULLFSYNC`、完整写回校验、失败原地回滚）、运行时动态解析 eSIM 缓存布局、应用前 Diff 预览、双金库备份（卸载重装后还在的出厂金库）、地区二选一（只改地区码，或完整美国 `LL` + `LL/A`）、四要素 Apple 智能体检与槽位级冲突防呆。
- 应用更名为 LilaShift（中文：紫序），猫照片做应用图标。

### 变更

- 保留 1.0.7 的 iOS 27.3 容器发现修复与诊断日志，包括「分享日志」入口。

### 修复

- 修复 iOS 27.3 无法定位设备容器的问题，壁纸与「App 启动图」恢复可用。

## [1.0.6] - 2026-11-12

构建号 `11122300`。

### 新增

- 新增「系统设置」，支持自定义锁屏底部文字，即时生效，无需重启设备。
- 新增「壁纸设置」，支持导入、添加和移除壁纸包，可通过分享扩展导入 `.tendies`、`.zip` 文件。
- 新增「应用启动图」，支持自选照片、将当前启动图以原尺寸保存到相册、自动备份和还原。
- 新增日语，基于 [@kagithu](https://github.com/kagithu) 提供的翻译补齐缺失文案（[#124](https://github.com/huamidev/GestaltX/issues/124)）。
- 补充 iPhone Air 灵动岛布局（[#105](https://github.com/huamidev/GestaltX/pull/105)）。

### 调整

- 为「放弃更改」补充图标；没有待处理更改时，「应用更改」和「放弃更改」统一置灰。

### 修复

- 保留设备原有的端侧 Siri 能力值，避免统一覆盖后导致 Apple Intelligence Siri 退回旧版界面（[#102](https://github.com/huamidev/GestaltX/pull/102)、[#98](https://github.com/huamidev/GestaltX/issues/98)）。
- 完善分享导入的取消处理与临时文件清理。

**完整变更**：[v1.0.5...v1.0.6](https://github.com/huamidev/GestaltX/compare/v1.0.5...v1.0.6)

## [1.0.5] - 2026-11-11

构建号 `11111140`。

### 新增

- 新增西班牙语，应用现支持 9 种语言与地区设置（[#97](https://github.com/huamidev/GestaltX/pull/97)）。
- 新增 iPhone Air 机型预设（[#92](https://github.com/huamidev/GestaltX/pull/92)）和日文 README（[#83](https://github.com/huamidev/GestaltX/pull/83)）。

### 调整

- 关于页面的支持系统改为 iOS / iPadOS 27.x。仍可在 26.x 上安装，
  但会提示不支持本机 MobileGestalt 访问。
- 更新韩语翻译（[#84](https://github.com/huamidev/GestaltX/pull/84)），修复繁体中文等语言中混入其他语言的问题（[#61](https://github.com/huamidev/GestaltX/pull/61)）。
- 中文的 Photos Clean Up 预设统一改为“照片消除”。
- 修正 Internal Build 名称，开启该系统全局标记前增加确认（[#60](https://github.com/huamidev/GestaltX/pull/60)）。

### 修复

- 访问设备时保留 App Group 原有缓存，避免影响共享同一组的其他应用（[#55](https://github.com/huamidev/GestaltX/pull/55)）。
- 还原灵动岛时同时恢复布局和功能标记，并保留其他已暂存的外观修改（[#58](https://github.com/huamidev/GestaltX/pull/58)）。
- 恢复原值时校验系统缓存代次和布局，区分无法取得的原值与原本不存在的字段，
  避免反复读取旧备份历史（[#65](https://github.com/huamidev/GestaltX/pull/65)、[#66](https://github.com/huamidev/GestaltX/pull/66)）。
- 恢复未发生变化的备份时不再重复写入设备（[#69](https://github.com/huamidev/GestaltX/pull/69)）；备份删除失败后可重试（[#70](https://github.com/huamidev/GestaltX/pull/70)），
  本地备份替换后清除继承的设备归属状态（[#64](https://github.com/huamidev/GestaltX/pull/64)）。
- 已核验的设备备份在导出时携带本机校验凭证（[#59](https://github.com/huamidev/GestaltX/pull/59)）；
  分享完成或取消后清理临时导出文件（[#62](https://github.com/huamidev/GestaltX/pull/62)）。
- 直接打开的文件会先保存再等待导入确认（[#63](https://github.com/huamidev/GestaltX/pull/63)），文件协调读取移至后台（[#75](https://github.com/huamidev/GestaltX/pull/75)）。
  临时访问失败（[#74](https://github.com/huamidev/GestaltX/pull/74)）或单个 App Group 无法访问（[#71](https://github.com/huamidev/GestaltX/pull/71)）时，不再阻塞其他排队文件。
- 加强共享导入的容器边界和符号链接检查，限制文件名元数据大小，
  清理遗留文件时避开正在写入的内容（[#72](https://github.com/huamidev/GestaltX/pull/72)、[#73](https://github.com/huamidev/GestaltX/pull/73)、[#76](https://github.com/huamidev/GestaltX/pull/76)）。
- 写入系统前拒绝设备身份字段变更（[#67](https://github.com/huamidev/GestaltX/pull/67)），校验重复的缓存描述项（[#56](https://github.com/huamidev/GestaltX/pull/56)），
  修复未修改的 NaN 值被误判为发生变化的问题（[#68](https://github.com/huamidev/GestaltX/pull/68)）。

### 下载与签名

- 部分用户反馈，iOS 27 上使用 Safari 下载的文件可能不完整。
  如果提示 IPA 损坏或无法解压，可重新下载几次；仍有问题时换用其他浏览器。
  目前尚未确认是否由 Safari 或 iOS 本身导致。
- 重签所用证书与描述文件须包含至少一个可用 App Group。
  请保留分享扩展，并为主应用和扩展配置同一个 App Group。

**完整变更**：[v1.0.4...v1.0.5](https://github.com/huamidev/GestaltX/compare/v1.0.4...v1.0.5)

## [1.0.4] - 2026-11-10

构建号 `11101436`。

### 新增

- **设备 → 预设**新增 WAPI 预设：可关闭 WAPI 监管标志，或恢复已记录的原值。
  缓存中的布尔值从设备自身的 MobileGestalt 镜像解析，而不是硬编码槽位（#30）。
- 为 WAPI 标志记录每台设备的原值。该值在编辑、App 重启、日志迁移后仍然保留，
  并与其他缓存选项一起恢复（#30）。
- 新增显示预设：高亮度始终显示、AOD 翻页组件及其条目数量、HDR 照片显示、
  壁纸视差控制，以及实验性的 PWM 和 DisplayPort 能力标记。
- 新增设备预设：车祸检测 SOS、音频混音、FaceTime 空间音频。
- 新增智能预设：端侧 Siri、音频智能、个人翻译、照片 Clean Up、手写合成、
  常听 Hey Siri。这些仍然只是能力标记，实际是否运行仍取决于硬件和地区。
- 新增韩语本地化，应用现支持 8 种语言（#24）。
- CI 现在会自动构建 ad-hoc 签名 IPA 并上传为 artifact；
  tag 和 Release 运行还会附加到对应 Release。

### 变更

- 附加选项和 WAPI 行现在直接显示在 **设备 → 预设** 中。
  已移除 About 版本号上的 10 连点隐藏解锁。
- 当前文档存在暂存修改时，打开和恢复操作会被禁用。请先保存或放弃修改，
  避免静默丢失更改（#37）。
- 版本号更新为 1.0.4（`CURRENT_PROJECT_VERSION` 11101436）。
  README 版本徽章和构建日期已同步更新。
- 所有新增的用户可见字符串均已本地化为 8 种语言
  （英语、简体中文、繁体中文（台湾）、繁体中文（香港）、越南语、俄语、
  波斯语、韩语）（#30、#38）。

### 修复

- 设备访问现在会在所有已签名的 App Group 之间回退，而不是只信任第一个。
  修复了使用包含多个 App Group 的证书签名时出现的
  `MobileGestalt access was denied` 错误（#47）。
- 字段编辑会保留完整的 64 位整数，包括大于 `Int64.max` 的无符号值。
  回读比较不再把 `UInt64.max` 与 `-1` 混为一谈（#31）。
- 打开字段但不修改直接应用时，不再重新解析显示文本，从而保留亚毫秒级
  `Date` 精度，以及数组和字典中的嵌套值（#34）。
- 应用机型名称或灵动岛布局预设时，畸形的 `ArtworkTraits` 值不再被替换或丢失。
  UI 会提示需要先在 MG Control 中修复该字段（#38）。
- 设备备份恢复会在任何写入前拒绝不同的 `CacheUUID`、`CacheVersion` 或
  `CacheData` 长度，不再恢复不兼容的缓存布局（#32）。
- 保存的备份在复用前会校验记录的大小和 SHA-256 摘要。
  没有摘要的旧备份仍然可以读取（#33）。
- 共享 plist 导入会拒绝 FIFO、socket、目录和符号链接，不再阻塞在特殊文件上，
  同时仍然接受普通文件（#35）。
- File Provider 导入会协调读取，占位文件会被物化，并发修改不会破坏读取结果
  （#39）。
- 取消分享扩展时会恢复卡住的 provider continuation，并取消底层 `Progress`，
  不再让扩展挂起（#36）。
- 拒绝或确认一个共享 plist 后，后续排队导入不再等待下一次前台事件。
  无效条目会被跳过，队列按顺序继续（#40）。
- 备份恢复会在创建恢复备份或日志记录前校验保存的布局，
  被拒绝的恢复不会产生副作用（#32）。

### 安全

- 备份完整性使用持久化的 SHA-256 摘要。同尺寸替换为另一个有效 plist 会被检测到
  （#33）。
- 收件箱扫描和导入使用 `O_NOFOLLOW` 打开文件，并要求是普通文件描述符，
  防止命名管道和符号链接攻击（#35）。

**完整变更**：[v1.0.3...v1.0.4](https://github.com/huamidev/GestaltX/compare/v1.0.3...v1.0.4)

[1.0.6]: https://github.com/huamidev/GestaltX/releases/tag/v1.0.6
[1.0.5]: https://github.com/huamidev/GestaltX/releases/tag/v1.0.5
[1.0.4]: https://github.com/huamidev/GestaltX/releases/tag/v1.0.4
