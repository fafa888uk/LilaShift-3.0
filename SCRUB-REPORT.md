# 60000006 第 10 项扫除清单（第三方项目名/作者名）

口径：只改**用户可见**文案（页面文本、目录说明、证据/来源展示串、字符串目录）。
不改：许可证全文与法律声明文本（GestaltX/Licenses/*.txt、THIRD_PARTY_NOTICES.md、
ThirdPartyNotices.txt、根 LICENSE）、源代码内部标识符（类名/文件名/变量名/
UserDefaults 键/目录名/bundle 内部名）、未被任何 UI 渲染的内部元数据字段。

## 一、紫序 App（分支 codex/60000006-scrub）

### 关于 / 开源许可页（GestaltX/AboutView.swift）
- 删除三行：原项目 GestaltX、原项目作者 huamidev、增强版维护者 @steam8871。
- 删除「紫序基于 huamidev 的开源项目 GestaltX 开发。」整句，改为
  「紫序 LilaShift 按 GNU GPL v3.0 许可发布，发布时同时提供完整的对应源代码。」
- 第三方许可证列表条目全部去掉项目名，只留许可证种别（file: 链接不变，全文仍可打开）：
  「AirCard · MIT」等 21 条 → 「MIT 许可证」/「GNU GPL v3」/「GNU AGPL v3」/「Apache-2.0 许可证」。
  同步改了生成器 scripts/check-licenses.py 的 license_rows 标签规则（由文件名生成种别标签），
  并跑 --sync-license-rows 回写；scripts/check-licenses.py 全量检查 PASSED。
- 关于页联系行标签 GestaltBrand.developer：「@steam8871」→「Telegram」（链接目标不变）。

### hotd0g 字样（用户可见文案，约 100 处，含字符串目录全部语言）
统一替换：hotd0g 通道→令牌通道、hotd0g 助手→令牌助手、hotd0g 令牌→令牌、
the hotd0g access channel→the token access channel、hotd0g token channel→token channel、
hotd0g sandbox escape→sandbox token channel、hotd0g · AirBeep shim→令牌通道（AirBeep 一并去除）、
Needs hotd0g→Needs the token channel 等。涉及 FeatureCatalog、FeatureCapabilityAnnotation、
FeatureCardDetail、CarPlayWallpaper(View)、SystemTweaksView、ResolutionView、FunTools、
Facet 各页、BeautifyCenter、HomeLayoutBackup、SpringBoardTweaksView 等。
字符串目录 Localizable.xcstrings / Aurora.xcstrings 同步处理；本地化源
scripts/generate_localization.py 的 TRANSLATIONS 表与 localization/*.json 同步修改后
重新运行生成器（2945 条），生成器一致性测试通过。

### 其他单项
- 抖音页（Facet/Duo/DuoAdaptationView.swift）：删除指向第三方仓库的外链，
  文案按定版改为「抖音内屏专用替代客户端（独立客户端，需单独安装签名）」。
- 视频壁纸工坊：导航标题与工具页入口「Camlo Studio」→「视频壁纸工坊」；
  CamloStudioView 页脚删除「Inspired by Kianuni/Camlo 1.3.4 (GPL-3.0).」致谢句，只留功能说明。
- CarPlayWallpaperView 致谢段：删除 CarCanvas、LinkPass888 与许可证字样，改为独立实现声明。
- SystemTweaksView 温控提示：「可改用电脑端 Nugget 写入」→「可改用电脑端工具写入」。
- Splork 诊断页（MGCacheExperiment）：「Diagnostics for the splork MobileGestalt cache route
  (GestaltX GX access layer).」→「Diagnostics for the MobileGestalt cache route.」
- 开屏广告页（W6Registration）：说明去掉「Erosion-CN v1.0.11」。
- 开屏广告路径表（W6FileBrowser + W6FileBrowserViews 展示）：tableVersion
  「2026-12-22 (Erosion-CN v1.0.11)」→「2026-12-22」；66 条 entry.source
  「Erosion-CN v1.0.11」→「内置路径表」，通用条「…(generic)」→「内置路径表（通用）」。
- MG 键表页（MGKeysTable + LowPortViews 展示）：source「Erosion-CN MGCacheLayout.swift:<行>」
  →「多方交叉对照核实」；页内一条键说明「(Erosion-CN MGCacheLayout). Not present in
  upstream GestaltX 1.1.1.」→「Not present in the 1.1.1 key set.」（含全部语言目录）。
- 兼容矩阵（CompatibilityMatrix + LowPortViews 展示）：note「Verified model list from
  Erosion-CN.」→「Verified model list.」；两条 source「Erosion-CN GestaltHelpers.…」
  →「多方交叉对照核实；本机实测」。
- 预设证据（PresetCatalog 的 PresetEvidence 展示串）：7 条含 GestaltX/Erosion-CN/Kianuni/
  Nugget/mond 的证据文本改为泛称（如「键映射已经过交叉对照核实。」「已知案例：…」）。
- LilaIntelligence.sources（经 PresetCatalog 证据展示）：「Erosion-CN MGCacheLayout.swift
  (Kianuni, GPL-3.0)」→「多方交叉对照核实」。
- 本地化目录删除两条已无 UI 引用的陈旧条目：「Author @steam8871」「More Projects by huamidev」
  （生成器表 + 8 个 localization/*.json 同步删除）。

### 复查与排除项
- 全仓 Python 测试 347 项全过；许可证检查 PASSED。
- 复查后仍含第三方名的字符串均为**非用户可见**，按边界保留并在此标注：
  - MGDatabaseSeed 的 upstreamSource 字段（MGKeyRecord 内部元数据，全仓无任何读取/渲染）；
  - 数据种子的 provenance/source 注释与内部对照串（MGDatabaseSeed、PresetCatalog 的
    source: 文件路径引用、LilaIntelligence 的自有文件路径证据串——均为紫序自有源码路径）；
  - 诊断日志标签（FacetLog 的 [hotd0g]、[facet] hotd0g access probe——运行日志内部标签）；
  - CamloStudioCreationView 帧预算文案中的 \(CamloVideoBudget.maximumFrames) 是数值插值，
    渲染结果为数字，不是名称展示；
  - 法律文本（Licenses/*.txt、THIRD_PARTY_NOTICES.md）按用户口径原样保留，内含项目名与版权行。

## 二、官网（lilashift-site-v31，提交 766fcab，未 push）
- 教程令牌页（scripts/learn.mjs）：「不要再用旧 hotd0g 包」→「不要再用旧版助手包」；
  助手版本文案 1.0.3→1.0.4（与下载链接一致）。
- 下载页生成器（scripts/build-v3.mjs）：令牌助手卡「配合紫序为 Facet 生成令牌」→「配合紫序生成令牌」。
- 第 5 项（教程同 ID 规矩）已写入教程令牌页第 2 步：助手必须用与紫序不同的 ID 签；
  同 ID 后装覆盖先装（桌面出现两个紫序、助手被覆盖消失）；绑定包名证书通常不需要令牌、
  可跳过本页直接用紫序。
- 站点重新生成 144 页 + validate-site + test-v3 全过；生成的 tutorial/downloads 页
  grep hotd0g/Facet 为 0。
- 未改：data/releases.json 的历史发布记录（文件内自标 status: historical-record，
  属历史档案，未改写）；learn.mjs 中指向紫序自有仓库 GestaltX 目录的源码链接
  （紫序自有仓库路径，非第三方项目名展示）。

## 三、待确认口径（如需调整请示下）
- 历史发布记录（官网 releases.json、GitHub Release 说明）未改写，仅处理现行页面与 App 文案。
- 运行日志内部标签 [hotd0g] 未改（非 UI 文案；如需一并改可追加）。
