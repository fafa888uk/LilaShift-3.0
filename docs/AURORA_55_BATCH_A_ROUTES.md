# Aurora 5.5.0 A 批：路由与文档会话

基线：5.4.0 RC `8762b8d`；5.5.0 在途基线 `f3d3fd7`。仅 A 批，不包含性能 B 批，也不修改备份引擎、网络认证逻辑或经典目录路由规则。

## 路由清单

62 个历史 ID；6.4.7 兼容映射为 57 个规范入口、5 个别名（实时曲线合并到资源监控）。别名不出现在分类或搜索结果里，其旧名称／关键字仍可找到规范入口。旧收藏和最近记录读取时按规范 ID 去重，写回时迁移。

| 原入口 ID | 规范入口 ID | 预期目的地 |
| --- | --- | --- |
| `page.lilaIntelligence` | `page.lilaIntelligence` | LilaIntelligenceCard |
| `page.safePatch` | `page.safePatch` | SafePatchCard |
| `page.healthScore` | `page.healthScore` | SystemHealthScoreCard |
| `page.dependencyAnalyzer` | `page.dependencyAnalyzer` | DependencyAnalyzerCard |
| `page.deviceFingerprint` | `page.deviceFingerprint` | DeviceFingerprintCard |
| `page.acceptance` | `page.acceptance` | PostModificationAcceptanceCard |
| `page.faultDiagnosis` | `page.faultDiagnosis` | SmartFaultDiagnosisCard |
| `page.diagnosticsExpansion` | `page.diagnosticsExpansion` | DiagnosticsExpansionCard |
| `page.deviceDiagnostics` | `page.deviceDiagnostics` | DeviceDiagnosticsCard |
| `page.structuredLog` | `page.structuredLog` | StructuredLogView |
| `page.ipaAudit` | `page.ipaAudit` | IPAAuditView（独立页面） |
| `page.networkProbe` | `page.networkProbe` | NetworkProbeCard |
| `page.reportLens` | `page.reportLens` | W7AppleLensCard · 透明报告解码 |
| `page.faultTranslator` | `page.faultTranslator` | W7AppleLensCard · 故障翻译 |
| `page.egressProbe` | `page.egressProbe` | W7AppleLensCard · 出口与 QUIC/TLS |
| `page.restoreIntelligence` | `page.restoreIntelligence` | RestoreIntelligenceCard |
| `page.backups` | `page.backups` | BackupsView |
| `page.modifiedValues` | `page.modifiedValues` | ModifiedValuesCard |
| `page.personalization` | `page.personalization` | PersonalizationCenterCard |
| `page.launchArtwork` | `page.launchArtwork` | LaunchArtworkApplicationsView |
| `page.fileBrowser` | `page.fileBrowser` | W6FileBrowserHomeView |
| `page.brightnessWrite` | `page.brightnessWrite` | BrightnessWriteView |
| `page.intelligenceReport` | `page.intelligenceReport` | W7IntelligenceReportView |
| `page.resourceMonitor` | `page.resourceMonitor` | W8ResourceMonitorView |
| `page.liveCharts` | `page.resourceMonitor` | W8ResourceMonitorView（实时曲线） |
| `page.networkCheck` | `page.networkCheck` | NetworkCheckView |
| `page.wallpaperStudio` | `page.wallpaperStudio` | W9WallpaperStudioView |
| `page.camloMorph` | `page.camloMorph` | CamloMorphView |
| `page.camloParallax` | `page.camloParallax` | CamloParallaxView |
| `page.camloCutout` | `page.camloCutout` | CamloCutoutView |
| `page.camloParticles` | `page.camloParticles` | CamloParticlesView |
| `page.camloVideo` | `page.camloVideo` | CamloVideoView |
| `page.camloDayNight` | `page.camloDayNight` | CamloDayNightView |
| `page.camloPreview` | `page.camloPreview` | CamloPreviewView |
| `page.camloInstalled` | `page.camloInstalled` | CamloInstalledView |
| `page.camloXray` | `page.camloXray` | CamloXRayView |
| `page.plistWorkspace` | `page.plistWorkspace` | LocalPlistWorkspaceView |
| `page.sessionLog` | `page.sessionLog` | UnifiedOperationLogView |
| `page.walletCardSkin` | `page.walletCardSkin` | W10WalletCardView |
| `page.passcodeTheme` | `page.passcodeTheme` | W10PasscodeThemeView |
| `page.pairingFile` | `page.pairingFile` | W10PairingFileView |
| `page.appearance` | `page.appearance` | AuroraSettingsView |
| `page.devicePairingGuide` | `page.devicePairingGuide` | 设备配对指引（W12 pairing） |
| `page.notificationSoundCaptureGuide` | `page.notificationSoundCaptureGuide` | 通知声音捕获指引（W12 capture） |
| `page.dvtLocation` | `page.dvtLocation` | DVTLocationPage |
| `dash.unlock` | `dash.unlock` | 总览 · 一键解锁总览 |
| `dash.aiOnly` | `dash.aiOnly` | 总览 · 仅 AI 总览 |
| `dash.siriAIMode` | `dash.siriAIMode` | 总览 · Siri AI 模式 |
| `dash.esimRegion` | `dash.esimRegion` | 总览 · eSIM 与地区 |
| `dash.diagnostics` | `dash.diagnostics` | 总览 · 诊断总览 |
| `dash.restore` | `dash.restore` | 总览 · 恢复总览 |
| `dash.presets` | `dash.presets` | 总览 · 预设总览 |
| `dash.advanced` | `dash.advanced` | 高级与诊断工具（ToolGroupView） |
| `dash.officialTools` | `dash.officialTools` | 总览 · 官方 API 工具总览 |
| `dash.dvtLocation` | `page.dvtLocation` | 别名 · DVTLocationPage |
| `classic.fields` | `classic.fields` | FieldsView |
| `classic.backups` | `page.backups` | 别名 · BackupsView |
| `classic.about` | `classic.about` | AboutView |
| `extra.networkHub` | `extra.networkHub` | NetworkHubProtectedRoot（已配置锁时先认证） |
| `extra.nodeSubscription` | `extra.networkHub` | 别名 · NetworkHubProtectedRoot（已配置锁时先认证） |
| `extra.otaUpdateCenter` | `extra.otaUpdateCenter` | OTAUpdateView |
| `extra.studio` | `page.wallpaperStudio` | 别名 · W9WallpaperStudioView |

## 页面验收

- 分类、搜索、快捷方式、收藏、最近、长按详情和 Aurora 预设目录：打开功能后用 `aurora-destination.<identifier>` 核对目的地，而不是只检查标题。
- 首页齿轮、我的「设置」、搜索「应用外观」：打到同一个设置页。切回经典仅由用户主动关闭 Aurora，普通打开不切换界面。
- 节点订阅只在网络中心内提供；旧订阅别名打开同一个受保护的网络入口。真机测未配置锁、认证前后、取消认证、从订阅子页切后台后回前台。
- 备份与 MG 控制使用同一个 Aurora 文档会话。用可回滚测试数据验证无文档、已加载、已暂存三种状态；检查进入／返回不会重读替换文档、暂存修改不丢，以及备份创建、恢复和读回结果。
- 报告解码、故障翻译、出口探针在 Aurora 各自打开单一工具；经典诊断仍显示原来的三合一卡片。
- 测试归档须注明设备、iOS、构建 SHA 和结果。Windows 静态检查不等同于 Xcode 构建、XCTest 或真机通过。
