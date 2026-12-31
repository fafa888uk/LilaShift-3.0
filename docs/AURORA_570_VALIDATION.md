# 紫序 LilaShift 5.7.0 开发验证记录

基线为 [5.6.0 / 56000001](https://github.com/fafa888uk/LilaShift-3.0/commit/1249d897a905e83f38f88dfdd37078b8eed657ba)。产品分支 `codex/5.7.0-aurora` 从该提交创建。未向主线、发布标签、GitHub Release、OTA 或官网写入。5.6.0 仍是分发源引用的正式版。

**本记录区分代码实现、自动化测试和设备验收。** 本轮没有连接可操作的 iPhone 或 iPad，真机记录为 0，保留[逐项验收单](AURORA_570_DEVICE_ACCEPTANCE.md)。本记录中的编译错误来自构建机。任何待真机复测的项目都没有据此标记为被阻塞。

## 已交付的未签名候选包

[下载构建产物](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/49125842560/artifacts/16691412312) · [整包检查与回读日志](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/49125842560/job/151190489000)

| 项目 | 核对结果 |
| --- | --- |
| 版本与构建号 | 5.7.0 / 57000001，开发候选 |
| 文件 | `LilaShift_Aurora_5.7.0_57000001_unsigned.ipa`，需签名后安装 |
| 解压后的 IPA 长度 | 26,368,558 字节 |
| 解压后的 IPA SHA-256 | `d7016ca09cfca0d1c4c6dc5557dfd16c0cf3b73327d51db4878d1eca1e52a834` |
| 主程序 | `com.fafa.lilashift.aurora` |
| 扩展标识后缀 | `.ShareExtension` 和 `.PacketTunnel` |
| 核验 | 工程与配置、文件名、3 份 Info.plist、构建清单一致，三个程序均为 arm64 未签名 |
| 对照 | 5.5.1 的 45 项、5.6.0 的 49 项资源保留，主程序引擎标志和 3 份授权源文件检查通过 |
| 上传后核对 | 重新下载产物，逐字节比较 IPA、2 份对照清单、SHA256SUMS 及 build-manifest.json，重新检查 ZIP、版本和摘要 |
| 外层 ZIP | 26,238,521 字节，GitHub 标注的 SHA-256 为 `15c523e36d2676848b8ca3e08cf3b4784025fa23ecf68681891262fd350f9500` |
| 临时下载 | GitHub Actions 标示的到期时间为北京时间 2026-12-28 03:05，下载可能需登录 GitHub |

此次构建未授权任何正式发布。下一个对外候选构建号须大于 57000001。D-30 在本包交付后由独立分支处理。

## 5.7.0 / 57000001 构建检查

本轮验证提交为 [1c20f6e](https://github.com/fafa888uk/LilaShift-3.0/commit/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9)。[构建记录](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/49125842560)按实际测试集合分列，各集合可能覆盖相同用例，不累加。

| 检查 | 通过数 / 总数 | 证据 |
| --- | --- | --- |
| 签名逻辑 | 9/9 | [另行编译 iPhoneOS 签名库成功](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/49125842560/job/151117287172) |
| 仓库与本地化 | Python 70/70，Node 20/20 | [8 个词条目录、26,848 条译文](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/49125842560/job/151117286910) |
| NetworkHubCore | 56/56 | [网络核心测试](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/49125842560/job/151117286910) |
| iOS 26.5 界面 | iPhone 244/244，iPad 1/1 | [无跳过，包含恢复预览](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/49125842560/job/151117286910) |
| iOS 26.5 兼容性 | 157/157 | [149 个功能用例和 8 个界面用例](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/49125842560/job/151117287240)，包含原生克隆及恢复、保留二进制 plist、拒绝过期写入、MG 类型差异 |
| iOS 27.2 主测试 | 1512/1512 | [复跑明细](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/49125842560/job/151157996602)，通知声音原件更换并复原、缓存删除保留保护项、工具分组、心跳成功与拒绝、二维码解码均实际执行 |
| iOS 27.2 导航与界面截图 | 8/8，2/2，2/2，2/2 | [复跑日志](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/49125842560/job/151157996602)，[模拟器截图](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/49125842560/artifacts/16690666328)覆盖常规及大屏、浅色与深色系统设置 |

## 阶段与核验范围

### 1　签名、安装和提醒

- **已完成并验证**　[引擎测试与 iPhoneOS 库构建](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/49116474280)在 `53efc31` 通过 9/9。覆盖不可信输入、团队和包标识、扩展权限、续期必须延长、通知时点和安装凭据等判定。早期集成版 `a39e6a0` 在 [iPhone 模拟器](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/49113373578/job/151078158607)通过主测试 1486/1486 和界面测试 8/8。不能将这批结果归到后来的候选提交。
- **已完成未验证**　实现了证书导入、描述文件校验、团队 API 申请新描述文件、授权 IPA 检查、ZSign 适配、已配对设备的本机安装和版本回读。到期前 3 天安排提醒，从前 2 天起请求后台执行，也在回到前台时检查。[系统决定具体运行时间](https://developer.apple.com/documentation/backgroundtasks/bgtaskrequest/earliestbegindate)。安装请求提交后，紫序再次运行时比对主程序和两个扩展的已安装描述文件及有效期，再通知成功。证书导入方式需要有效且能延长到期时间的新资料。团队接口需要可用的证书、已经登记的设备、相应标识和权限。
- **未完成**　普通个人 Apple ID 直接登录并申请新签名资料。团队 API 密钥与个人账号签发路径分别验收。没有实际的手机端续签、其他应用安装启动或三类通知送达记录。
- **许可**　[Feather](https://github.com/claration/feather) 采用 GPL-3.0，参考其产品流程。[ZSign](https://github.com/zhlynn/zsign) 采用 MIT，按[固定版本](https://github.com/zhlynn/zsign/tree/9299685bab7ef99827e06e5dfda93af747386590)构建。用户附带的三模块保留各文件的 AGPL-3.0-only 标记。保留 GPL 许可页和组件声明，参见[第三方说明](../THIRD_PARTY_NOTICES.md)。

### 2　用户提供的三个模块

[原件提交](https://github.com/fafa888uk/LilaShift-3.0/commit/52efcf35fb232f219dfab96bd9a1eb299f727d19)按文件名分离保存，说明、源码和测试共 6/6 逐份回读匹配。后续提交单独完成接口适配、边界修复、无材质样式和接线。原件中旧分支建议仅作历史说明。三模块[独立测试](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/49118276787)在 `2722ff7` 通过 14/14，含全部 9 个原始用例。

| 功能 | 本轮证据 | 仍需真机复测 |
| --- | --- | --- |
| 摇杆、路线、GPX | 多点导入复用原 GPX 编解码器，移动指令和心跳复用当前定位会话，心跳采用最近一次成功提交的位置。区分坐标提交、系统回读和停止后的恢复 | 对照系统地图蓝点验证开始、暂停、继续、停止，前后台和锁屏分别在 0、30、60、90、180、300 秒留证。原有约一分钟回落问题尚未证实消除 |
| 网络一键归因 | [macOS 实测](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/49116697856/job/151088487331)访问项目官网得到 HTTP 200。系统解析 36.60 ms、DoH 61.28 ms、ICMP 2.44 ms、TCP 4.60 ms、带域名的 TLS 14.35 ms、HTTP 70.40 ms。只说明该执行器当次访问结果 | 设备上的真实断网和服务异常，逐阶段对比原始错误。未验证代理连接 |
| 侧载更新追踪 | 同一轮用 5.5.1 已发布包的真实元数据对照 GitHub Releases 和 AltStore 源，两者都读到 5.6.0，下载核对通过。旧版 IPA 为 23,567,691 字节，SHA-256 为 `20164a1fba9a65f04a67f9f386b23708f3b09e10af2e160166c8cbd7b27d0386` | 真机读取已安装版本、后台通知送达，从通知进入导入和签名并打开新版本 |

### 3　审计项

| 项目 | 已实现或已核验的范围 | 仍未完成或待验证 |
| --- | --- | --- |
| 通知音 | 将选择的声音接入紫序实际系统通知。支持选择获准写入的声音原件、替换与克隆恢复 | 未验证其他应用实际通知声音改变，未完成任意应用私有通知音修改 |
| 缓存 | 检查本应用缓存、保护项和文件身份后逐项删除，分别计入实际删除字节、失败、跳过和卷可用空间差值 | 真机净释放量和其他应用缓存未验证 |
| 文件与 plist | 使用文件选择器授予的原件访问权限，保存前核对哈希，保留二进制或 XML 格式并回读 | 仅覆盖系统授权访问的文件，未实现对其他应用私有数据的任意写入 |
| APFS 保险库 | 检查目录所在文件系统，要求原生 `clonefile` 与内容校验通过，恢复后再校验。不支持同卷克隆时保留原件 | 待真机验证同卷成功、跨卷报错及恢复原哈希 |
| Wi-Fi 分享 | 使用手动输入的网络信息生成二维码，处理特殊字符、隐藏网络和开放网络 | 待另一设备扫码实际入网 |
| MG 对照 | 比较选取的两份数据，区分类型、值及增删 | 待实际样本核对 |
| 官方 AltSource | 在开发分支提供[分发源](../Distribution/AltSource.json)，仅引用已发布的 5.6.0，已通过 GitHub 及源文件实测 | 未向正式入口推送，待兼容客户端添加和下载验证 |
| 工具分组 | 32 张主卡、3 个紧凑入口和 5 个恢复快捷入口，保留原先排序与目的页 | 待真机核对收藏、排序、直达和返回 |
| 状态徽章 | 仅显示可回读结果，结果过期后恢复待核对状态 | 待改变连接和授权逐项验证 |
| 标题本地化 | 校验 45 个不同页面和 10 个语言目录，覆盖 450/450 个组合 | 待各尺寸真机检查截断和回退 |

## 主要失败与修正记录

- 侧载下载重定向的异步代理方法曾导致 Swift 编译器在生成代码时退出。改用完成回调并保留每次跳转的 HTTPS 校验，独立测试通过 14/14。
- [界面回归](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/49116474320/job/151087784941)在 `53efc31` 得到 iPhone 243/244，iPad 1/1。偏好备份的恢复预览出现 `Failed to get matching snapshots: Timed out while evaluating UI query.`。当次仓库测试 70/70，Node 20/20，网络核心 56/56，8 个目录共 26,845 条译文通过检查。
- [编译记录](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/49118276805/job/151093476215)在 `2722ff7` 报 `SelectedFileVault.swift:118:20: error: cannot convert value of type 'statfs' to closure result type 'Int32'`。改为打开保险库目录并用 `fstatfs` 读取卷类型。保留 APFS 校验和真实克隆要求。
- [首次完整构建](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/49119262555/job/151096564592)在原提交 `220fe53` 复现同一编译错误，未产生安装包。
- [修复版首次执行](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/49125842560/job/151117287161)通过主测试 1512/1512、50 轮导航所在套件 8/8、常规深色 2/2 和大屏浅色 2/2。大屏深色 1/2，`LilaShiftNavigationUITests.swift:21` 调用 `app.launch()` 报 `Application 'com.fafa.lilashift.aurora' does not have a process ID`。同台模拟器后续五标签截图测试成功。按原 SHA 重跑失败作业，未改阈值、断言或快照。
- [第一次复跑](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/49125842560/job/151152393372)排队 15 分钟后取消，未分配执行器，0 个步骤。[第二次复跑](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/49125842560/job/151157996602)使用原提交，主测试和 4 组界面测试均通过。此前的启动失败未在此次复现。

## 分项提交和文件清单

### 版本、工程、门禁与构建清单

[7885fea](https://github.com/fafa888uk/LilaShift-3.0/commit/7885fea8c66318c7dc4b28b25361742265f886d6) · [db5bb9f](https://github.com/fafa888uk/LilaShift-3.0/commit/db5bb9fd11d4b1096b34aec7f2f03c64212bec9b) · [9f1d911](https://github.com/fafa888uk/LilaShift-3.0/commit/9f1d9111adf05c238ccb19f216b421c6d1bd61a7) · [436cec4](https://github.com/fafa888uk/LilaShift-3.0/commit/436cec411612498b7b7abba16236c43bd4c9f277) · [d01b180](https://github.com/fafa888uk/LilaShift-3.0/commit/d01b1801da1c1cf3d420abf4cc173f7508db32a9) · [1bc9d04](https://github.com/fafa888uk/LilaShift-3.0/commit/1bc9d0449bd9ff4d540de59b2de1074749d617ff) · [b1cd9f5](https://github.com/fafa888uk/LilaShift-3.0/commit/b1cd9f5723b85bd201ae1e6d6b2d6e6e7d580cb1) · [53efc31](https://github.com/fafa888uk/LilaShift-3.0/commit/53efc314ce463bd910f18ec454f198ab57d654b8) · [220fe53](https://github.com/fafa888uk/LilaShift-3.0/commit/220fe53b91172be931d1b09acbcab77fc7d4c4b7)

- [.github/locks/xcode-27.2-Package.resolved](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/.github/locks/xcode-27.2-Package.resolved)
- [.github/scripts/prepare-ios-product.sh](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/.github/scripts/prepare-ios-product.sh)
- [.github/scripts/resolve-packages.sh](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/.github/scripts/resolve-packages.sh)
- [.github/workflows/aurora-evidence.yml](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/.github/workflows/aurora-evidence.yml)
- [.github/workflows/aurora-interface-checks.yml](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/.github/workflows/aurora-interface-checks.yml)
- [.github/workflows/ios-ci.yml](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/.github/workflows/ios-ci.yml)
- [.github/workflows/unsigned-aurora-ipa.yml](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/.github/workflows/unsigned-aurora-ipa.yml)
- [CHANGELOG.md](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/CHANGELOG.md)
- [CHANGELOG_ZH-CN.md](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/CHANGELOG_ZH-CN.md)
- [Configuration/AuroraCandidate.json](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/Configuration/AuroraCandidate.json)
- [GestaltX.xcodeproj/project.pbxproj](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX.xcodeproj/project.pbxproj)
- [GestaltX.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved)
- [README.md](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/README.md)
- [README_JA.md](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/README_JA.md)
- [README_ZH-CN.md](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/README_ZH-CN.md)
- [scripts/compare-aurora-ipa.py](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/scripts/compare-aurora-ipa.py)
- [scripts/verify-aurora-unsigned.py](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/scripts/verify-aurora-unsigned.py)
- [tests/PrepareReleaseTests.py](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/tests/PrepareReleaseTests.py)

### 签名、证书、团队描述文件、回环安装和通知

[6792aa5](https://github.com/fafa888uk/LilaShift-3.0/commit/6792aa5d6287e944958828a0390d4cdf4fd9e28d) · [0040bbd](https://github.com/fafa888uk/LilaShift-3.0/commit/0040bbd63c8991fe92ae44837abc90248b49c093) · [89b522d](https://github.com/fafa888uk/LilaShift-3.0/commit/89b522d6ff38c2d93d057d81eceba867edc79cec) · [13b3984](https://github.com/fafa888uk/LilaShift-3.0/commit/13b3984ee6cd0408d38b147c448c52471d9b3993) · [a39e6a0](https://github.com/fafa888uk/LilaShift-3.0/commit/a39e6a085d45766bf7bf8343a483292c1e1a8a32)

- [.github/locks/xcode-27.2-Package.resolved](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/.github/locks/xcode-27.2-Package.resolved)
- [.github/workflows/aurora-signing-checks.yml](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/.github/workflows/aurora-signing-checks.yml)
- [Configuration/App-Info.plist](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/Configuration/App-Info.plist)
- [GestaltX.xcodeproj/project.pbxproj](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX.xcodeproj/project.pbxproj)
- [GestaltX.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved)
- [GestaltX/LilaShiftRootView.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/LilaShiftRootView.swift)
- [GestaltX/LilaShiftApp.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/LilaShiftApp.swift)
- [GestaltX/Licenses/OpenSSL-Apache-2.0.txt](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/Licenses/OpenSSL-Apache-2.0.txt)
- [GestaltX/Licenses/ThirdPartyNotices.txt](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/Licenses/ThirdPartyNotices.txt)
- [GestaltX/Licenses/ZSign-MIT.txt](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/Licenses/ZSign-MIT.txt)
- [GestaltX/Signing/SigningArchive.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/Signing/SigningArchive.swift)
- [GestaltX/Signing/SigningCenter.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/Signing/SigningCenter.swift)
- [GestaltX/Signing/SigningStorage.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/Signing/SigningStorage.swift)
- [GestaltX/Signing/SigningView.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/Signing/SigningView.swift)
- [GestaltX/Signing/SigningWorker.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/Signing/SigningWorker.swift)
- [SigningEngine/.gitignore](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/SigningEngine/.gitignore)
- [SigningEngine/Package.resolved](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/SigningEngine/Package.resolved)
- [SigningEngine/Package.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/SigningEngine/Package.swift)
- [SigningEngine/Sources/SigningEngine/DeveloperProvisioning.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/SigningEngine/Sources/SigningEngine/DeveloperProvisioning.swift)
- [SigningEngine/Sources/SigningEngine/SigningEngine.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/SigningEngine/Sources/SigningEngine/SigningEngine.swift)
- [SigningEngine/Sources/ZSignBridge/Bridge.mm](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/SigningEngine/Sources/ZSignBridge/Bridge.mm)
- [SigningEngine/Sources/ZSignBridge/include/ZSignBridge.h](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/SigningEngine/Sources/ZSignBridge/include/ZSignBridge.h)
- [SigningEngine/Tests/SigningEngineTests/AccountTests.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/SigningEngine/Tests/SigningEngineTests/AccountTests.swift)
- [SigningEngine/Tests/SigningEngineTests/PolicyTests.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/SigningEngine/Tests/SigningEngineTests/PolicyTests.swift)
- [SigningEngine/prepare.py](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/SigningEngine/prepare.py)
- [THIRD_PARTY_NOTICES.md](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/THIRD_PARTY_NOTICES.md)
- [tests/SigningArchiveTests.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/tests/SigningArchiveTests.swift)

### 三模块原件、测试目标与词条

[52efcf3](https://github.com/fafa888uk/LilaShift-3.0/commit/52efcf35fb232f219dfab96bd9a1eb299f727d19) · [36a05c0](https://github.com/fafa888uk/LilaShift-3.0/commit/36a05c0ce27289ca0fcd4753467ab96123ef4d34) · [cb1c695](https://github.com/fafa888uk/LilaShift-3.0/commit/cb1c6957ad06244122bd9335775e41a3dbbd6806) · [dad6214](https://github.com/fafa888uk/LilaShift-3.0/commit/dad6214058789044a3d88051c6de2c825062fea8) · [6f6de05](https://github.com/fafa888uk/LilaShift-3.0/commit/6f6de05ccbb54915409e62c443e8e2a9a3120589) · [2722ff7](https://github.com/fafa888uk/LilaShift-3.0/commit/2722ff759317d6aff0423bd79d07ddb4fe613873)

- [.github/workflows/next-features.yml](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/.github/workflows/next-features.yml)
- [GestaltX.xcodeproj/project.pbxproj](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX.xcodeproj/project.pbxproj)
- [GestaltX/Aurora.xcstrings](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/Aurora.xcstrings)
- [GestaltX/LilaShiftRootView.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/LilaShiftRootView.swift)
- [GestaltX/DVTPort/UI/JoystickView.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/DVTPort/UI/JoystickView.swift)
- [GestaltX/DVTPort/UI/RoutePlaybackEngine.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/DVTPort/UI/RoutePlaybackEngine.swift)
- [GestaltX/Licenses/ThirdPartyNotices.txt](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/Licenses/ThirdPartyNotices.txt)
- [GestaltX/NetworkDoctor.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/NetworkDoctor.swift)
- [GestaltX/OTA/SideloadUpdateTracker.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/OTA/SideloadUpdateTracker.swift)
- [THIRD_PARTY_NOTICES.md](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/THIRD_PARTY_NOTICES.md)
- [docs/next-features/INTEGRATION.md](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/docs/next-features/INTEGRATION.md)
- [tests/NextFeaturesTests.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/tests/NextFeaturesTests.swift)

### 定位摇杆、路线和 GPX

[423c0df](https://github.com/fafa888uk/LilaShift-3.0/commit/423c0dfc1fc698852a98568efdc2ad95d885acd4)

- [GestaltX/DVTPort/Core/DVTSession.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/DVTPort/Core/DVTSession.swift)
- [GestaltX/DVTPort/UI/DVTLocationPage.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/DVTPort/UI/DVTLocationPage.swift)
- [GestaltX/DVTPort/UI/DVTLocationViewModel.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/DVTPort/UI/DVTLocationViewModel.swift)
- [GestaltX/DVTPort/UI/DVTMapView.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/DVTPort/UI/DVTMapView.swift)
- [tests/DVTPortCoreTests.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/tests/DVTPortCoreTests.swift)

### 网络归因和实际服务测试

[35be287](https://github.com/fafa888uk/LilaShift-3.0/commit/35be2870d4b7690629a8622e693d7440aee8f981) · [cdc8485](https://github.com/fafa888uk/LilaShift-3.0/commit/cdc84858e4bd9442977fecb12b0c3422d932c808)

- [.github/scripts/CheckPublicServices.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/.github/scripts/CheckPublicServices.swift)
- [.github/workflows/aurora-service-checks.yml](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/.github/workflows/aurora-service-checks.yml)
- [GestaltX/LilaShiftRootView.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/LilaShiftRootView.swift)
- [GestaltX/NetworkCheckView.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/NetworkCheckView.swift)
- [GestaltX/NetworkDoctorService.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/NetworkDoctorService.swift)
- [GestaltX/NetworkHub/NetworkHubView.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/NetworkHub/NetworkHubView.swift)

### 侧载跟踪和签名入口

[33bd70d](https://github.com/fafa888uk/LilaShift-3.0/commit/33bd70d45b3f901e01f6db680b3725e8f2f09094) · [f9780f4](https://github.com/fafa888uk/LilaShift-3.0/commit/f9780f44f9c39c19f3ef5b88b48f2dda8338f1b8) · [0c1e6ef](https://github.com/fafa888uk/LilaShift-3.0/commit/0c1e6ef52fff00ad21a695591e0ddc448de6a17a)

- [Configuration/App-Info.plist](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/Configuration/App-Info.plist)
- [GestaltX/Aurora.xcstrings](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/Aurora.xcstrings)
- [GestaltX/LilaShiftRootView.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/LilaShiftRootView.swift)
- [GestaltX/LilaShiftApp.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/LilaShiftApp.swift)
- [GestaltX/OTA/OTAUpdateView.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/OTA/OTAUpdateView.swift)
- [GestaltX/OTA/SideloadCenter.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/OTA/SideloadCenter.swift)
- [GestaltX/OTA/SideloadHTTPS.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/OTA/SideloadHTTPS.swift)
- [GestaltX/OTA/SideloadTrackingView.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/OTA/SideloadTrackingView.swift)
- [GestaltX/Signing/SigningCenter.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/Signing/SigningCenter.swift)
- [tests/NextFeaturesTests.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/tests/NextFeaturesTests.swift)

### 缓存清理和删除量

[3236792](https://github.com/fafa888uk/LilaShift-3.0/commit/32367926df01a4a293714fbd3df1d428ff99eebd)

- [GestaltX/CacheAnalysis.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/CacheAnalysis.swift)
- [GestaltX/DiagnosticsExpansionViews.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/DiagnosticsExpansionViews.swift)
- [tests/CacheAnalysisTests.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/tests/CacheAnalysisTests.swift)

### 原文件、plist、APFS 克隆与 MG 比较

[ad3448c](https://github.com/fafa888uk/LilaShift-3.0/commit/ad3448c19eceec796e4a8160fa7171ea52316f72)

- [GestaltX/LocalPlistWorkspaceView.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/LocalPlistWorkspaceView.swift)
- [GestaltX/SelectedFileVault.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/SelectedFileVault.swift)
- [GestaltX/SelectedFileViews.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/SelectedFileViews.swift)
- [tests/LocalPlistWorkspaceTests.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/tests/LocalPlistWorkspaceTests.swift)

### Wi-Fi 二维码

[0b1f56c](https://github.com/fafa888uk/LilaShift-3.0/commit/0b1f56c52154223ad87f8a7ecbb2b5e47c738851)

- [GestaltX.xcodeproj/project.pbxproj](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX.xcodeproj/project.pbxproj)
- [GestaltX/Aurora.xcstrings](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/Aurora.xcstrings)
- [GestaltX/LilaShiftRootView.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/LilaShiftRootView.swift)
- [GestaltX/NetworkHub/NetworkHubView.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/NetworkHub/NetworkHubView.swift)
- [GestaltX/WiFiSharingView.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/WiFiSharingView.swift)
- [tests/WiFiSharingTests.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/tests/WiFiSharingTests.swift)

### 通知音文件与系统通知

[41ea6f9](https://github.com/fafa888uk/LilaShift-3.0/commit/41ea6f9dfc3589a441e8e17f2a70bd614cb7f915)

- [GestaltX/LilaShiftClassicPageHost.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/LilaShiftClassicPageHost.swift)
- [GestaltX/NotificationAudio.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/NotificationAudio.swift)
- [GestaltX/NotificationAudioPage.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/NotificationAudioPage.swift)
- [GestaltX/OTA/SideloadCenter.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/OTA/SideloadCenter.swift)
- [GestaltX/SelectedFileVault.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/SelectedFileVault.swift)
- [GestaltX/Signing/SigningCenter.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/Signing/SigningCenter.swift)
- [tests/AppSoundTests.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/tests/AppSoundTests.swift)

### 已发布版本的 AltSource

[09ac4b4](https://github.com/fafa888uk/LilaShift-3.0/commit/09ac4b44d001ae3c7ae06fa69bb4e6739716c3de) · [34640e5](https://github.com/fafa888uk/LilaShift-3.0/commit/34640e59b14523e7e823a1292783fd92596e29b7) · [5d39b69](https://github.com/fafa888uk/LilaShift-3.0/commit/5d39b699322a0e1b83edffc43220f2c06a81222c)

- [Distribution/AltSource.json](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/Distribution/AltSource.json)
- [tests/AltSourceTests.py](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/tests/AltSourceTests.py)

### 工具卡、徽章、设备详情和本地化

[98cacf1](https://github.com/fafa888uk/LilaShift-3.0/commit/98cacf13bbccc7c568e97895fef18d2d03b6be44) · [00e7d64](https://github.com/fafa888uk/LilaShift-3.0/commit/00e7d643cbf547a397b0edb43201570315ff134b) · [f4f00b4](https://github.com/fafa888uk/LilaShift-3.0/commit/f4f00b465747a57bfee1f8c7a012e1f165215f9a) · [1c86cf0](https://github.com/fafa888uk/LilaShift-3.0/commit/1c86cf02bddbad1ccea6c4f8350dc6a040ab1682)

- [GestaltX/Aurora.xcstrings](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/Aurora.xcstrings)
- [GestaltX/LilaShiftDesignSystem.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/LilaShiftDesignSystem.swift)
- [GestaltX/LilaShiftRootView.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/LilaShiftRootView.swift)
- [GestaltX/LilaShiftToolDirectory.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/LilaShiftToolDirectory.swift)
- [GestaltX/DVTPort/UI/DVTLocationViewModel.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/DVTPort/UI/DVTLocationViewModel.swift)
- [GestaltX/DeviceDiagnostics.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/DeviceDiagnostics.swift)
- [GestaltX/DeviceDiagnosticsViews.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/DeviceDiagnosticsViews.swift)
- [GestaltX/DiagnosticsExpansionViews.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/DiagnosticsExpansionViews.swift)
- [GestaltX/NetworkCheckView.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/NetworkCheckView.swift)
- [GestaltX/OTA/OTAUpdateCenter.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/OTA/OTAUpdateCenter.swift)
- [GestaltX/SelectedFileViews.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/SelectedFileViews.swift)
- [tests/LilaShiftDesignSystemTests.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/tests/LilaShiftDesignSystemTests.swift)
- [tests/DeviceDiagnosticsTests.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/tests/DeviceDiagnosticsTests.swift)
- [tests/LocalizationTests.py](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/tests/LocalizationTests.py)

### 真机验收单

[d7bc52e](https://github.com/fafa888uk/LilaShift-3.0/commit/d7bc52e61e15ee0144cb363a3d44fb01973ffba7)

- [docs/AURORA_570_DEVICE_ACCEPTANCE.md](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/docs/AURORA_570_DEVICE_ACCEPTANCE.md)

### 后续修复与复测

[3f8224f](https://github.com/fafa888uk/LilaShift-3.0/commit/3f8224fd78a92d3c69e085b54b2b24abd643d946) · [2ffdfd7](https://github.com/fafa888uk/LilaShift-3.0/commit/2ffdfd74b1ca5306dae0d337a391ce02157c8e1b) · [ea6aa6f](https://github.com/fafa888uk/LilaShift-3.0/commit/ea6aa6fdd1031ee5dd98b3ee8a7f1e6596baf8aa) · [1c20f6e](https://github.com/fafa888uk/LilaShift-3.0/commit/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9)

- [.github/workflows/aurora-interface-checks.yml](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/.github/workflows/aurora-interface-checks.yml)
- [.github/workflows/aurora-signing-checks.yml](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/.github/workflows/aurora-signing-checks.yml)
- [.github/workflows/ios-ci.yml](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/.github/workflows/ios-ci.yml)
- [.github/workflows/unsigned-aurora-ipa.yml](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/.github/workflows/unsigned-aurora-ipa.yml)
- [Configuration/AuroraCandidate.json](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/Configuration/AuroraCandidate.json)
- [GestaltX/SelectedFileVault.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/SelectedFileVault.swift)
- [GestaltX/SelectedFileViews.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/GestaltX/SelectedFileViews.swift)
- [tests/WiFiSharingTests.swift](https://github.com/fafa888uk/LilaShift-3.0/blob/1c20f6e33fbb3e5217e46a2649c1dc01fbd52ee9/tests/WiFiSharingTests.swift)
