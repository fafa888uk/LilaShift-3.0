# 健康中心与 Apple Watch 方案（phase2-health-watch）

## 已落地

- 首页新增「健康」分组，入口「健康中心」（`page.healthCenter`），
  目录/搜索/收藏/最近使用共用同一注册表。
- HealthKit 只读读取（不写入）：步数、步行跑步距离、活动能量、
  锻炼/站立分钟、心率、静息心率、HRV（SDNN）、血氧、呼吸频率、
  睡眠分期（近 24 小时核心/深睡/REM/清醒/卧床）、体重、血压
  （收缩/舒张）、血糖、近 7 天锻炼记录。
- 自动检测逐项打标：HealthKit 可用性、证书健康权限、后台投递
  权限、Watch 配对、读取授权状态，以及每一项的
  已读取 / 待授权 / 无数据（未授权或确实无数据，系统不区分）/
  证书无健康权限。HealthKit 读权限被拒与无数据在系统层面不可
  区分，界面如实标注，不猜测。
- 恢复趋势评分：睡眠时长（40）+ HRV 相对近 7 日基线（30）+
  静息心率相对基线（30），缺项时权重重归一；无任何输入时不
  出分。基线要求至少 3 个先前日数据。评分是趋势参考，不是
  医疗诊断，页面带免责声明。
- 数据导出备份：JSON/CSV 导出仅用户点击触发；本机自动备份
  默认关闭、用户主动开启后每次刷新写入
  `Documents/HealthBackup/health-latest.json`。数据不上传。
- 后台同步：默认关闭、用户主动开启；经 HealthKit 后台投递
  （observer query + `enableBackgroundDelivery`，hourly）唤醒
  刷新本机快照，投递频率由 iOS 决定，不保证实时。
- 手表数据：Apple Watch 写入健康 App 的心率/HRV/血氧/睡眠/
  锻炼直接经 HealthKit 读取，并按来源/设备标注
  「来源：Apple Watch」；配对状态经 WatchConnectivity 检测。

## 签名与包结构

- Free 与 Full 的主应用 entitlements 均声明
  `com.apple.developer.healthkit` 与
  `com.apple.developer.healthkit.background-delivery`；
  `Configuration/App-Info.plist` 声明
  `NSHealthShareUsageDescription`。只读不写，故不声明
  `NSHealthUpdateUsageDescription`。
- 是否生效取决于签名证书/描述文件：带 HealthKit 权限的证书
  （如用户 erlend 证书，含 healthkit / background-delivery /
  health-records）可直接用；无健康权限的证书页面标
  「证书无健康权限」并禁用授权按钮，不假装可用。
- 受限权限 `com.apple.developer.healthkit.access`
  （health-records 临床记录）**未声明**：健康中心读的是
  数量/类别/锻炼样本，不读临床 FHIR 记录；声明它会让没有
  该审批的证书签名失败。用户证书带此权限也不受影响。

## Watch / 复杂功能 / 小组件评估（签名受限，未做不假装）

| 方案 | 结论 | 原因 |
|---|---|---|
| 手表数据经 HealthKit 展示 | 已做 | 无需手表端应用 |
| 配对状态检测 | 已做 | WatchConnectivity |
| 手表端应用 | 签名受限 | 需独立 watchOS target 与 `.watchkitapp` 包名描述文件，侧载签名链（免费签/随机包名证书）无法签发，Free/Full 包结构不含手表端 |
| 表盘复杂功能 | 签名受限 | 手表端 WidgetKit 扩展，依赖手表端应用；替代：手表自带健康/体能训练复杂功能 + 本页趋势 |
| iPhone 桌面小组件 | 签名受限（待包结构决策） | 需新增 WidgetKit appex，改变 Free（仅分享扩展）/Full（分享+隧道）既定包结构且每个证书要为扩展签发描述文件；`HealthSnapshot` 已是 Codable，可经 App Group 共享，数据层已备好 |

## 来源与许可（clean-room）

功能思路参考公开项目做可行性评估：Pulso、healthkit-relay
（均为 MIT，仅参考思路，未复制代码）；StressWatch 许可证
未明，未读未抄其代码。全部实现为基于 Apple 公开 HealthKit
API 的原创代码，文件头已注明。

## 未验证

本机无 Swift 工具链，Swift 单测（`tests/HealthCenterTests.swift`）
与真机 HealthKit 授权/读取需在 CI 与真机（带健康权限证书）
验证；本分支未打包、未发布。
