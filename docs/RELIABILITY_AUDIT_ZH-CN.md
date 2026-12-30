# 紫序 · 可靠性修复交付记录

**状态：本地代码候选，未打包、未真机验收。** 基于 [6.4.3 / 60000040](https://github.com/fafa888uk/LilaShift-3.0/releases/tag/v6.4.3-60000040) 的 dfb8a1316eb4176c8a5bef8ade7220c6d8273d54。分支 fix/vpn-recovery；未升版本、不覆盖正式包。没有使用历史构建结果替本次提交背书。

## 一、影响用户的修复和剩余风险

| 优先级 | 代码路径 | 本轮改变 | 仍需证据 |
|---|---|---|---|
| P0 | NetworkHubPacketTunnel / TunnelRecovery | 将系统唤醒、路径变化、探活、销毁按同一顺序处理。健康唤醒不重置；实际换网去抖；用代理下行字节判断恢复。检测服务异常、链路失败、核心无响应分开处理，过期回调失效。 | 系统挂起、切网、进程被回收、上游故障、弱网和并发压测；核心无响应超时不是硬件级证据。 |
| P0 | NetworkHubTunnelView | 常用配置与回环分离；保留系统开关依赖的大配置；记录本次连接意图，系统确认后才显示按需开启；保存失败最多尝试三次，手动停止先撤销意图。 | 3 次指保存系统配置，不是每断开 3 次连接。系统是否实际拉起需在目标签名下测。断开后保存的资料仍含节点参数；换节点失败后的系统配置回滚还需验证。 |
| P0 | IPAAuditMachO / SigningArchive | 报告采样上限和文件结构校验分开，区分零填充、真实越界，检查宽格式多架构切片。导入逐架构保留结构与加密检查，不建立无用的符号/字符串报告。已分类的审计错误不再只显示错误码。 | 用真实更新包、损坏样本和大 IPA 分别核验内存、错误定位与安装；未改变旧导入器或 OTA 包型策略。 |
| P0 | SigningWorker / SigningCenter / SigningEngine | 采用本地审计副本中经筛选的签名改动，不合并其他分支。实际组件清单驱动旧包续签；补齐新包小组件提示、描述文件/设备覆盖诊断、配对状态、重命名确认、更新摘要检查与缓存失败提示。 | 从已有安装签名续期、给其他自有应用签名、完整安装回读是三条不同路径，均需实机；首屏确认和大字布局需视觉复核。 |
| P1 | DeviceDiagnostics / GestaltManager | 同窗口 15 秒内先展示标明来源的读数，立即实读；慢调用合并，读数并行，旋转/跨窗口和取消隔离，诊断卡显示本次实测毫秒。没有更换原有访问层。 | 测量数字为诊断页任务耗时，不等同于冷启动、核心设备文件读取或系统响应；超时上限保留。 |
| P1 | NetworkHubImportView / RuleConfigImport | 节点文件只读一次，按相同数据判别与导入。支持 UTF-8、含 BOM 的 UTF-16，后台解析和生成配置。规则有预览、跳过原因、替换确认和一次撤销；总配置不超 4 MiB。 | 原生 WireGuard .conf、SIP008 未支持。用户态 WireGuard 端点已放行受限形状，仍属部分支持，实际隧道需验。 |
| P1 | DVTPort / 回环 | Full 内置回环复用单独配置，日常隧道或其按需开启时不抢占；等待系统状态后复探。Free 明示缺扩展。保留原有用户选择。 | 系统回环状态不代表设备配对成功，也不代表定位已生效；逐项验状态回读。 |
| P1 | CloudBackup | 防止钥匙串暂时不可用时覆盖旧密钥；验证路径、种类、摘要、总解压预算、可选数据预检；区分写入、已匹配、待处理日志。绑定端点与有效期未改。 | 本地偏好与备份库不是跨存储原子事务。布局只有索引，不等于布局本体恢复；云端绑定、断网、恢复与解绑未经联测。 |
| P1 | NetworkEnvironmentCheck | 不把 VPN 接口本身计作风险、去掉伪纯净百分比，部分检查失败时展示缺项，未给出完整分值。 | 核对 IPv4/IPv6、无 DNS 应答、地区资料缺失和时区；本地评分不是安全认证。 |
| P2 | Aurora / SharedDashboardDestination | 诊断主页使用共享详情，去掉重复观察；下架缺少实现的手表设置，保留手表配对。Siri 仅保留 HTTPS 中转模型列表检查，去掉手动勾选即成功，未打通问答。 | 旧中转密钥未自动提交给未绑定的地址；需重新确认地址和输入密钥。字体与玻璃生效通路未扩展。 |

## 二、源码核对

- [GestaltX v1.2.4](https://github.com/huami1314/GestaltX/releases/tag/v1.2.4)、[Facet v0.4.6](https://github.com/huami1314/Facet/releases/tag/v0.4.6)、[Erosion-CN v1.0.19](https://github.com/Kianuni/Erosion-CN/releases/tag/v1.0.19) 仅作选定差异与发行记录参考，不把上游版本号当成紫序具备对应能力的证据。未全量并入第三方代码，许可与版权页保留。
- [固定版本核心的网络重置](https://github.com/SagerNet/sing-box/blob/v1.14.11/route/network.go#L456-L481) 包含关闭现有连接的路径；对健康连接调用它可能自造中断。[端点格式](https://github.com/SagerNet/sing-box/blob/v1.14.11/option/wireguard.go#L7-L29) 的保活间隔为整数。系统 [按需连接规则](https://developer.apple.com/documentation/networkextension/neondemandruleconnect) 不是无条件永久在线。[文件保护级别](https://support.apple.com/guide/security/data-protection-classes-secb010e978a/web) 决定锁屏重启时能否读取共享文件。大配置锁屏选项默认关闭、仅用户显式选择后在下次连接启用。
- 注册表、目录、手工入口与附件的统计口径不同。源码去重后的目录如下；它描述路由覆盖，不是功能通过数。保留 4 个历史别名，不复制第二套功能。仅移除无实现的手表设置，相关源文件仍在。
- 仍待跟进的静态线索包括其他系统文件选择器、多个目录回退、非本轮 UI 的等待调用及磁盘限额错误。扫描命中不等同于缺陷。没有凭版本号强制禁用功能，没有用令牌解释设备访问失败。4097 的签名包名不匹配已有独立提示，仍需用真实样本区分原因。

## 三、复核与交付

Windows 本地：Python 1,028 项通过（包含源码契约与合成测试），Node 21 项通过。Go 队列 4 项重复 20 轮通过。产品目标、开源许可与候选身份脚本通过。离线完整 Go 核心缺少依赖缓存，在编译前停止。新增 SwiftPM、XCTest、UI 和 Go 端点测试均待 M4 跑；未运行 Xcode、未生成 IPA、未上线。

1. 在干净工作区核对分支、远端提交与 source-commit.txt 完整哈希。保持 codemagic.yaml 原配置、Mac mini M4、并发 1，网页手动启动。未推送或哈希不同，先停止。没有自动触发器。
2. 先跑 lilashift-ios。对照同一次构建的 network-tunnel-tests.log、network-hub-core-tests.log、repository-tests.log、repository-node-tests.log、xctest-summary.json、xctest-tests.json、xcodebuild-test.log 和失败附件。分类记录测试通过/具体失败用例/基础设施问题/仅最终签名导出失败；缺失报告不算通过。快照发生差异先看图片，不自动录入或放宽阈值。
3. 测试证据完整后同一提交再运行 lilashift-ios-package。检查 ipa/full 中的重签载体和 build-manifest.json，核对源提交、版本、构建号、文件摘要及主程序、分享、小组件、隧道四组件。Full 重签载体不等于可直接安装的已授权成品。签名材料不放进 CI。未授权发布、替换 OTA、升级版本或改服务器。
4. 真机矩阵：新 Full、Free、无小组件的老 Full/Free；分别覆盖首次安装、升级、重装、错包型、过期/错设备描述文件、错误/取消/重试。导入后读回版本与组件；对云备份比较恢复前后数据并验证错误密钥零落盘。Free 不以系统隧道可用为通过条件。
5. 设备读数按冷开、热开、手动刷新、旋转、快速切页分组，各记录至少 30 轮首屏和真实采集耗时 P50/P95、最大值、超时数。VPN 检查手动开关、从设置启动、锁屏 30 分钟与 8 小时、反复切换 Wi-Fi/蜂窝、断网再恢复、停服、切节点、回环互斥；记录恢复时长、失败率、内存峰值、队列丢弃、系统写入失败及独立端到端丢包。零丢包和不卡顿均非已测结论。

## 四、当前目录索引（源码提取）

13 个目录组，121 个唯一入口。

- system（28）：`dash.aiOnly`、`dash.esimRegion`、`page.esimWizard`、`page.carrier5G`、`dash.unlock`、`page.systemAdjust`、`page.globalRefresh`、`page.customResolution`、`page.duoAdaptation`、`page.stageManager`、`dash.siriAIMode`、`page.lilaIntelligence`、`dash.presets`、`page.systemTweaks`、`page.funSpringBoard`、`page.facetRespring`、`page.brightnessWrite`、`classic.fields`、`page.profilesTool`、`page.otaBlock`、`page.screenTime`、`page.airDrop`、`page.watchPairing`、`page.keyCatalog`、`page.keyCatalogSettingsPhone`、`page.uiKitKeys`、`page.systemApps`、`page.xInAppGlass`
- backup（6）：`page.backups`、`page.facetBackups`、`page.oneClickRestore`、`page.modifiedValues`、`page.restoreIntelligence`、`dash.restore`
- signing（6）：`page.appSourceStore`、`home.signing`、`page.signingHealth`、`page.pluginInject`、`page.ipaAudit`、`page.sideloadUpdates`
- network（5）：`page.networkProbe`、`extra.networkHub`、`page.networkCheck`、`page.egressProbe`、`page.dvtLocation`
- device（8）：`page.deviceDiagnostics`、`page.healthCenter`、`page.batteryPower`、`page.healthScore`、`page.deviceFingerprint`、`page.resourceMonitor`、`page.liveCharts`、`page.intelligenceReport`
- automation（3）：`page.autoRestore`、`page.shortcutsActions`、`page.siriLLM`
- apps（5）：`page.appGlass`、`page.wechatLab`、`page.adLock`、`page.funCallTone`、`page.funRingtone`
- personalization（15）：`page.beautify`、`page.liquidGlassCustom`、`page.facetStatusBar`、`page.facetIconTheme`、`page.facetBadges`、`page.facetWalletCard`、`page.passcodeTheme`、`page.dialerTheme`、`page.homePreset`、`page.iconThemeRepo`、`page.funHomeLayout`、`page.funFontInstaller`、`page.homeOrganizer`、`page.appSounds`、`page.controlCenterLayout`
- creative（15）：`page.wallpaperStudio`、`page.wallpaperCatalog`、`page.launchArtwork`、`page.carPlayWallpaper`、`page.camloMorph`、`page.camloParallax`、`page.camloCutout`、`page.camloParticles`、`page.camloVideo`、`page.camloDayNight`、`page.camloPreview`、`page.camloInstalled`、`page.camloXray`、`page.posterBoard`、`page.installedWallpapers`
- files（8）：`page.fileBrowser`、`page.funCacheClean`、`page.funContainers`、`page.funDuplicates`、`page.funDataMigration`、`page.funWiFiShare`、`page.systemOverwrite`、`page.plistWorkspace`
- diagnostics（11）：`dash.diagnostics`、`page.faultDiagnosis`、`page.faultTranslator`、`page.diagnosticsExpansion`、`page.accessProbe`、`page.reportLens`、`page.dependencyAnalyzer`、`page.acceptance`、`page.safePatch`、`page.structuredLog`、`page.sessionLog`
- experimental（5）：`page.funCameraPro`、`page.funMetalHUD`、`page.funClockFreeze`、`page.probeMode`、`page.siriAISpoof`
- more（6）：`page.personalization`、`page.appearance`、`extra.otaUpdateCenter`、`classic.about`、`dash.officialTools`、`dash.advanced`
