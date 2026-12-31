# Aurora 5.5.0 · 界面与服务集成

集成分支 · [5.5.0 工程记录](engineering/5.5.0/README.md) · [文档目录](README.md)

## 基线与文件归属

初始基线：`17516931503376d5f4ec0271afc24dbb98bc21e3`。最终基线：`integration/5.5.0-aurora-pro @ 68817db3483f71e346e0396d84561719eb0995b9`。已含 #36、#37、#38、#40、#41，也含 Muse 已完成的快捷指令/网络分享入口与双根 `AppDocumentSession` 注入（`4106ac04`）。最终基线另外继承了 Muse 的 5.5.0 发布日志和构建 #16 的 SwiftPM macOS 13 最低版本声明。未重做这些功能。此 PR 不修改版本、发布配置、Codemagic、OTA、Xcode 工程、鉴权、备份/恢复写入或视觉样式。

| 源码检查项 | 结论 |
| --- | --- |
| 首页快捷方式、搜索、收藏、最近使用 | 入口均用注册表和既有 `AuroraFeatureLink`；在后述根补丁中统一改为值路径。62 个历史入口、58 个规范目的地、4 个别名保持不变。具体工具使用其自己的叶视图；概览和叶视图区分。进入同一页面后仅返回，不重复记录最近使用。 |
| 外部快捷指令/URL/网络分享 | 已有 intake 继续识别 UUID 请求与既有合法网络分享 URL，不开放其他 URL 或携带参数的入口。旧根使用「上次路径长度」识别栈顶，返回并打开同深度的另一工具后会错误吞掉下一次打开。独立 `AuroraProductNavigation` 收到保护入口后选网络 Tab、复用或回到已有 Hub，其他 Tab 的路径不变；实际根接线由 Muse 应用补丁。Hub 仍经过 `NetworkHubProtectedRoot`。 |
| 经典与 Aurora 文档 | 共用一份已存在的 `GestaltManager` 与诊断缓存；为已有会话加入首次备份目录加载（同一任务复用，失败可重新加载）和静默自动读取门闩。可见的「读取」继续走原来的显式入口；不会清理暂存内容、重建管理器或跨原版/独立版容器。未改变任何文件写入、安全或恢复策略。根补丁接入启动调度。 |
| 个人图库首次打开、回滚和补图 | 初次加载只读取索引。可见行及详情按 ID、原图 SHA、质量请求位图；单执行通道合并相同读取，滚走后取消等待，逐出后重新可见会按需重建。不保留整库压缩字节，缩略图缓存限 40 项/32 MiB，详情用校验过的原图生成独立高画质预览（最大 2048 px）。旧图、删除结果和已取消结果不能填回。 |
| 图库真实性与故障恢复 | 导出仍从未修改的原图读取；损坏/缺失的派生图从已校验原图修复，损坏的原图标记为不可用。删除失败不会清除首页设置或主动退出详情。转码、裁剪和预览读取不在主线程解码。只改图库技术接线，不改卡片布局。图库仍不声称设置系统壁纸。 |
| 网络、节点、日志与设备信息 | 节点投影、认证和后台重锁不改。目录映射、合法/非法外部入口、原有功能的现有测试保留。此前 D‑06 使用实际型号/硬件信息的代码保留。非注册表的全应用真机逐按钮复核未执行。 |

### 共享根视图补丁（由 Muse 集成）

PR 树中没有修改 `AuroraRootView.swift`、`ContentView.swift`、`GestaltXApp.swift`、`BackupsViews.swift`。在合入本 PR 的独立集成工作副本检查并应用：

```sh
git apply --check docs/AURORA_55_ROOT_HANDOFF.patch
git apply docs/AURORA_55_ROOT_HANDOFF.patch
# 若需撤回这个接线，不撤回服务实现：
git apply --reverse --check docs/AURORA_55_ROOT_HANDOFF.patch
git apply --reverse docs/AURORA_55_ROOT_HANDOFF.patch
```

该补丁只改变五个 Tab 的绑定路径、卡片的值导航、应用会话注入以及已有启动任务的调用方式；不改变外观、登录/解锁、诊断逻辑或分享文件格式。长按详情及其「打开功能」保留原来的视图导航，避免从详情打开工具后失去正确返回路径。若根已前进，请逐段合并，不使用强制应用或覆盖现有根。

## 测试与图库 80 张验收

常规 Swift 测试使用已有 Xcode Sources 中的 `AuroraDesignSystemTests.swift`、`DashboardV3NavigationTests.swift`、`WallpaperLibraryTests.swift`，不用修改工程。新 app 源码由现有的同步源文件组收录。鉴权、网络请求以及节点并发/取消继续走完整 `GestaltXTests` 与 `NetworkHubCore` SwiftPM。Windows 的 Swift 语法树与 Python/Node 不是 XCTest 或 iOS 编译结果。

在专用测试模拟器复用 #41 生成的 80 张图片，无需真正照片权限或用真实图库。夹具桥接只写入新的输出目录，保留 64 个正常、8 个缺失、8 个损坏的预览和原图摘要：

```sh
set -e
QA="$HOME/aurora55-qa"
python3 scripts/stage-personal-gallery-fixture.py \
  --fixtures "$QA/fixtures-v1" --output "$QA/Aurora55TestGallery"
# 先用项目 scheme 在专用已启动的模拟器安装 Debug 测试宿主。
data="$(xcrun simctl get_app_container booted com.huami.gestultx data)"
test -n "$data" && test -d "$data"
mkdir -p "$data/Documents"
test ! -e "$data/Documents/Aurora55TestGallery"
ditto "$QA/Aurora55TestGallery" "$data/Documents/Aurora55TestGallery"
xcodebuild test -project LilaShift.xcodeproj -scheme GestaltX \
  -destination 'platform=iOS Simulator,name=iPhone 17' -parallel-testing-enabled NO \
  -only-testing:GestaltXTests/Aurora55PersonalGalleryFixtureTests/testExistingAuroraFixtureRepairsAll80PreviewsAndRetainsOriginals \
  'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) AURORA55_PERF_EVIDENCE'
```

上述命令按步骤检查成功再执行下一步；不要覆盖已存在的夹具目录。专项测试在另一个临时目录实际修复派生图，确认 80 张可读、补图不超过 512 px、原图 SHA 不变，不写入应用真实图库。需要真实滚动帧时间/内存仍须按 `docs/AURORA_55_PERF_FIXTURES.md` 在同一设备和同一数据条件下测量。

## 发布前回归与阻塞

- 真机导航：快捷指令（应用未启动/已启动）、共享菜单、合法 URL、连续两次打开 Hub、返回到同深度的不同工具后再打开 Hub；检查 Tab 恢复、详情返回、后台重锁及分享不泄露。
- 真机会话：打开文档并作可撤销的暂存操作，经典 ↔ Aurora 往返；核对原数据/暂存、备份索引、显式读取失败后重试、权限拒绝时不显示成功。分别验收原版与独立版，不共享它们的数据。
- 真机图库：80 张往返滚动、缓存逐出后回滚、重复进退、快速切换详情、读坏图与导出原图、照片授权拒绝、删除错误反馈、快速切换首页背景。只在测试数据目录操作。
- 初始基线的许可证/版本一致性门禁因 CHANGELOG.md 仍为 5.4.0 而失败。此 PR 不自行改发布文件，继承了 Muse 的修复。构建 #16 的 SwiftPM 平台问题也只继承 Muse 的修复；实际重编译仍由 Muse 验证。未自行启动 Codemagic，未取得此 SHA 的实际 Swift 编译、跑分或真机数据。
