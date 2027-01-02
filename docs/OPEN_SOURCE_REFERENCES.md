# LilaShift 4.x — 开源来源清单（Open Source References）

> 本次来源与依赖复核：2026-11-27；历史来源记录始于 2026-11-14。许可证以各仓库 `LICENSE` 文件与 GitHub 标注为准；
> 源码使用关系以本仓库实际源码、Git 历史与 `THIRD_PARTY_NOTICES.md` 为准。
> 本文件与 `THIRD_PARTY_NOTICES.md`（随 App 分发）同步维护；两者不一致时以
> `THIRD_PARTY_NOTICES.md` 为准并在此记录差异原因。
>
> 使用关系定义：
> - **原始代码基础**：整个 App 构建于其上。
> - **直接集成**：第三方代码原样（或接近原样）包含在 App 内。
> - **改编**：第三方代码/设计被改写后使用，保留原作者归属。
> - **复用数据**：仅数值/映射表被转录，代码重新实现。
> - **设计参考**：只参考设计思路，未复制代码。
> - **研究参考**：只对照键名与工作流程，未复制代码或数据。
> - **尚未核实**：关系或许可证无法从公开来源确认。

---

## 2026-11-27 更新范围

| 项目 | 本次核实的上游 | 4.2.1 处理 |
|---|---|---|
| GestaltX | [main `311f789`](https://github.com/huami1314/GestaltX/commit/311f78999d9f5f062f7e3b4c6374684782be5382)，最新发布 [v1.1.1](https://github.com/huami1314/GestaltX/releases/tag/v1.1.1)；访问层基线已于 6.4.13 全量审核轮对齐至 v1.2.4（build 12230121） | 保留已移植的修复与铃声库；配对、通知捕获、土耳其语完整本地化仍未并入；不将分叉提交数当作缺失功能数 |
| ZIPFoundation | [0.9.21](https://github.com/weichsel/ZIPFoundation/releases/tag/0.9.21)，`e7048f0569f0ba37df26f8357f560b9d25e9a284` | 从 0.9.20 升级并精确固定版本与提交；保留应用自身的路径、符号链接、体积、CRC 与取消检查 |
| Erosion-CN | [v1.0.7](https://github.com/Kianuni/Erosion-CN/releases/tag/v1.0.7)，[main `094df45`](https://github.com/Kianuni/Erosion-CN/commit/094df45ddaedb044385ada4a4bf0f22e6a6252cb) | 已对照；近期广告缓存路径、白名单与旧机型电池开关属于本应用尚未集成的功能；既有只读诊断与键表来源未出现新的对应文件修改 |
| MGKeys | [master `db9cf77`](https://github.com/PoomSmart/MGKeys/commit/db9cf77fa9d5330070b3dcb73fc1fd6a271fc421) | 与当前 77 个已用键的名称/版本数据来源一致；修正“仅研究、未复用数据”的旧描述并补齐随包 MIT 全文 |
| SnapshotTesting | [1.19.7](https://github.com/pointfreeco/swift-snapshot-testing/releases/tag/1.19.7) | 已为最新版本；补齐 CI 已解析使用的三项传递依赖固定记录 |
| worse_query | [main `d1540e2`](https://github.com/forcequitOS/worse_query/commit/d1540e20cd82b974d891e0551ced6d6aeb570ac2) | 未发现比既有分支更新的源码；系统版本门控保持原有支持范围 |

“已核实上游”表示本次检查的来源版本，不等于完整移植该项目。ZIPFoundation 0.9.21 的上游发布说明列明畸形压缩包、内存生命周期和符号链接约束等修复；本应用另外用自包含 ZIP 用例验证正常解压、目录穿越、符号链接、名称冲突与 CRC 错误清理，具体通过状态以对应提交的 CI 为准。

## 1. GestaltX — 原始代码基础

| 项目 | 内容 |
|---|---|
| 作者 / 组织 | huamidev |
| GitHub | https://github.com/huami1314/GestaltX |
| 使用的版本 / 提交 | 原始基线 v1.0.7（`dfd4a7e`）及 main `c60519c`；4.x 已选择移植 v1.1.1（`f34d5a7271c14e540edb58e328dc9c06f8f3368f`）的修复与 App Audio Library；不是整体覆盖或完整 rebase |
| 许可证 | **GPL-3.0**（仓库 `LICENSE` + GitHub 标注一致；`GNU GENERAL PUBLIC LICENSE / Version 3, 29 June 2007`） |
| 证据来源 | https://github.com/huami1314/GestaltX/blob/main/LICENSE |
| LilaShift 对应功能 | 整个 App：MobileGestalt 编辑器、预设、备份、事务、暂存模型、界面 |
| 对应源码文件 | 全部上游来源文件（见 `THIRD_PARTY_NOTICES.md` §1）；LilaShift 在此基线上新增的文件见 `docs/FEATURE_ORIGIN_MATRIX.md` |
| 使用关系 | **原始代码基础** |
| 主要修改 | 国行一键解锁、浅紫 Liquid Glass 界面、AI 体检、安全写入加固、双金库备份、预设目录、个性化中心、3.0 首页/目录/兼容性模型（均在 `FEATURE_ORIGIN_MATRIX.md` 中逐项列出） |
| 是否打包进入 IPA | 是（整个 App 即基于此基线构建） |
| 版权与许可证义务 | 保留 huamidev 署名与 GPL v3 全文（`GestaltX/Licenses/GestaltX-GPL-3.0.txt`，与仓库根 `LICENSE` 逐字节相同）；衍生作品同样以 GPL-3.0 发布；App 内「关于」页与 `THIRD_PARTY_NOTICES.md` 均保留原始作者信息 |
| 仍需人工确认 | 否 |

## 2. worse_query — 直接集成

| 项目 | 内容 |
|---|---|
| 作者 / 组织 | Taj C（forcequit / forcequitOS） |
| GitHub | https://github.com/forcequitOS/worse_query |
| 使用的版本 / 提交 | 2026-11-09 原样引入；上游 main 最后推送 2026-11-08。引入时的上游确切提交**尚未核实**（低优先级：文件自带完整 GPL 声明与作者信息） |
| 许可证 | **GPL-3.0-or-later**（仓库 `LICENSE` 为 GPL v3 文本；源码头明确写明 "either version 3 of the License, or (at your option) any later version"，以源码头为准） |
| 证据来源 | https://github.com/forcequitOS/worse_query/blob/main/LICENSE；本地 `GestaltX/worse_query.h`、`.m` 头部 |
| LilaShift 对应功能 | 沙盒逃逸（MobileGestalt 缓存读写的前提）、容器身份发现（forcequitOS 的 fsgetpath 研究，`GXCustomizationAccess.m`） |
| 对应源码文件 | `GestaltX/worse_query.m`、`GestaltX/worse_query.h`（原样引入，头部已补 SPDX `GPL-3.0-or-later` 与来源 URL） |
| 使用关系 | **直接集成**（原样引入） |
| 主要修改 | 无修改；仅在文件头补充 SPDX 与来源 URL（不改动上游声明本身） |
| 是否打包进入 IPA | 是 |
| 版权与许可证义务 | 保留 Taj C（forcequit）版权声明与 GPL 声明；衍生作品同样 GPL（LilaShift 已是 GPL-3.0，兼容；注意本文件是 `-or-later`，不是仓库其余文件的 `GPL-3.0-only`） |
| 仍需人工确认 | 建议确认引入时的上游确切提交（低优先级） |

## 3. Ketamine — 改编

| 项目 | 内容 |
|---|---|
| 作者 / 组织 | Nouvborne |
| GitHub | https://github.com/Nouvborne/Ketamine |
| 使用的版本 / 提交 | 默认分支 `master`，最后推送 2026-09-21。改编依据的确切提交**尚未核实**（低优先级） |
| 许可证 | **GPL-3.0**（仓库 `LICENSE`；README："Ketamine is licensed under the **GNU General Public License v3.0**"） |
| 证据来源 | https://github.com/Nouvborne/Ketamine/blob/master/LICENSE |
| LilaShift 对应功能 | Respring（已暂停移除，2026-11-14；见下） |
| 对应源码文件 | `GestaltX/NeoSpringView.swift`（已删除，2026-11-14；原为上游 GestaltX 的改编实现） |
| 使用关系 | **已暂停（改编已移除，2026-11-14）**：原为**改编**（经上游 GestaltX 改编；原始 WebKit 技术来自 neonmodder123，Swift 实现来自 skadz108）。因同一技术链路的 NeoSpring 无许可证声明，改编实现为单一混合文件、无法分割出可干净授权的部分，故整段实现已全部移除 |
| 主要修改 | 上游 GestaltX 2026-11-09 的修改：修正 raw-string 关闭标签转义与 Web Crypto 请求长度；增加超时、取消、非持久 WebKit 数据存储与模拟器排除（已随文件删除而移除） |
| 是否打包进入 IPA | **否（2026-11-14 起不再打包）** |
| 版权与许可证义务 | 保留 GPL-3.0；保留 Ketamine / neonmodder123 / skadz108 的来源说明（见 `THIRD_PARTY_NOTICES.md` §3）。Ketamine 本身为 GPL-3.0，但其 Respring 实现致谢了无许可证的 NeoSpring，改编链路因此缺乏可验证授权 |
| 仍需人工确认 | 建议确认改编依据的上游确切提交（低优先级）。重新集成须满足来源清楚、许可兼容、可证明有权再许可，并经独立审计与测试 |

## 4. NeoSpring — 改编（⚠️ 无许可证声明，需人工决定）

| 项目 | 内容 |
|---|---|
| 作者 / 组织 | rooootdev |
| GitHub | https://github.com/rooootdev/neospring |
| 使用的版本 / 提交 | 默认分支 `main`，最后推送 2026-06-13 |
| 许可证 | **无许可证声明**（2026-11-14 核实：GitHub API `/license` 返回 404；递归文件树确认仓库内无任何 `LICENSE` 文件；`neospring/neospring.swift` 与 `neospring/respring.swift` 只有 Xcode 文件头，无许可证头） |
| 证据来源 | https://github.com/rooootdev/neospring（仓库内容 + 递归文件树）；README 仅致谢："skadz … Ported neon's respring method to swift / neon … Came up with the respring method" |
| LilaShift 对应功能 | Respring（已暂停移除，2026-11-14；与 Ketamine 同一技术链路） |
| 对应源码文件 | `GestaltX/NeoSpringView.swift`（已删除，2026-11-14；原头部曾注明 NeoSpring 项目链接，未声明其许可证，因为它没有声明许可证） |
| 使用关系 | **已暂停（改编已移除，2026-11-14，用户决定方案 c）**：原为**改编**（技术来源）——注意：无许可证即默认保留所有权利，改编的法律依据不足，故整段实现移除 |
| 主要修改 | 同 Ketamine 条目（上游 GestaltX 的改编；已随文件删除而移除） |
| 是否打包进入 IPA | **否（2026-11-14 起不再打包）** |
| 版权与许可证义务 | **已处理（移除）**：无许可证可遵循，不得虚构一个许可证。2026-11-14 用户决定方案 (c)，改编实现已全部移除，不再随 IPA 分发。`THIRD_PARTY_NOTICES.md` §3 与本条记录暂停原因与版权链；重新集成须先获得有效授权并经独立审计与测试 |
| 仍需人工确认 | **已决定（2026-11-14，用户选方案 c：移除/替换）**。实现已移除；`NeoSpringView.swift` 已删除，Respring 操作改为手动重启提示。版权链（已核实，见下）：neonmodder123（发明 WebKit 注销方法；无可定位的带许可证公开实现，仅下游项目致谢）→ skadz108（移植为 Swift；无可定位的带许可证公开实现，仅下游项目致谢）→ rooootdev/neospring（无许可证声明）→ Nouvborne/Ketamine（GPL-3.0，其 `Ketamine/Views/NeoSpringView.swift` 与 `Ketamine/Models/RespringHelper.swift` 实现同一技术，README 致谢 rooootdev/NeoSpring）→ huamidev/GestaltX 改编（`GestaltX/NeoSpringView.swift`，2026-11-09）→ LilaShift 继承。无许可证环节（NeoSpring）使整条改编链路缺乏可验证授权 |

## 5. LCSign — 设计参考

| 项目 | 内容 |
|---|---|
| 作者 / 组织 | huamidev（与 GestaltX 同一作者） |
| 网址 | https://sign.lc（网站，非 GitHub 仓库） |
| 使用的版本 / 提交 | 不适用（网站服务；参考的是其 `LCEntitlementsReader` 的实现思路） |
| 许可证 | **无公开的开源许可证声明**（2026-11-14 核实：sign.lc 为 Next.js 网站；其 `/agreement`（2026-04-25）§5 称应用的标识、界面设计、原创代码著作权归开发者本人所有，未经书面授权不得复制、修改、转载或用于商业用途；第三方开源组件遵循各自协议，完整列表载于应用内"关于 → 开源许可证"。即 LCSign 本身为专有条款，无代码许可授予） |
| 证据来源 | https://sign.lc；https://sign.lc/agreement §5 |
| LilaShift 对应功能 | 运行时授权读取（App Group 容器解析）、签名权限检测 |
| 对应源码文件 | `GestaltX/GXEntitlementsReader.h`、`.m`（重新实现；头部已注明来源 URL 与"无公开许可证、不作断言"） |
| 使用关系 | **设计参考**（思路借鉴，代码重新实现；未打包 LCSign 代码） |
| 主要修改 | GestaltX 增加严格的 Mach-O 边界检查与有效的 SecTask 查找 |
| 是否打包进入 IPA | 否（仅设计思路；实现代码是 GestaltX 自己的） |
| 版权与许可证义务 | 不复制 LCSign 代码；注明来源；不为其断言任何许可证。GPL 标签仅覆盖 GestaltX 自己的重新实现（同一作者 huamidev），这一点已在文件头写明 |
| 仍需人工确认 | 否 |

## 6. Erosion-CN — 设计参考 + 复用数据

| 项目 | 内容 |
|---|---|
| 作者 / 组织 | Kianuni |
| GitHub | https://github.com/Kianuni/Erosion-CN |
| 使用的版本 / 提交 | 六项改进于 2026-11-13 前后对照当时版本重新实现，数据表沿用当时转录内容；2026-11-27 另行核查最新 v1.0.7 / main `094df45ddaedb044385ada4a4bf0f22e6a6252cb`，不声称整包升级到该版本 |
| 许可证 | **GPL-3.0**（仓库 `LICENSE` + GitHub 标注一致） |
| 证据来源 | https://github.com/Kianuni/Erosion-CN/blob/main/LICENSE |
| LilaShift 对应功能 | Apple Intelligence 体检、安全写入、CacheUUID 发现、监管机型映射、原生 AI 设备清单、音频智能/个人翻译插槽基线 |
| 对应源码文件 | `GestaltX/AIReadinessCheckup.swift`（设计参考：`AppleIntelligenceCheckupCard` 思路）、`GestaltX/DevicePlistWriter.swift`（设计参考：`writeFileAtomically` 思路——仅名字；本实现为原位 pwrite，不作原子性声明）、`GestaltX/GXMobileGestaltImage.m`（设计参考：`MGImageReader` 的 `__cfstring` 遍历）、`GestaltX/USRegulatoryModelMapping.swift`（复用数据：`usRegulatoryModelNumber` 的 A-number 对照表，逐值转录）、`GestaltX/DeviceAIEligibility.swift`（复用数据：`isAppleIntellHD` 的原生 AI 设备清单 + iPhone 18 Pro Max / iPhone 15 Pro Max iOS 27 真机探针的插槽基线） |
| 使用关系 | **设计参考 + 复用数据**（未逐字复制代码；六项改进为重新实现：写入加固、运行时动态偏移解析、Diff 预览、双金库备份、地区模式、AI 四要素体检） |
| 主要修改 | 写入改为原位 pwrite + `F_FULLFSYNC` + 全量回读 + 原位回滚（不作原子性声明）；地区模式收敛为一键解锁只改 10 项（不采用 Erosion-CN 的完整美版模式）；Full US 保留为明确的可选模式（遵循其关于国行双实体卡 + eSIM 硬件冲突的警告） |
| 是否打包进入 IPA | 否（代码未打包；转录的数据表随 App 分发） |
| 版权与许可证义务 | GPL-3.0（LilaShift 本身即 GPL-3.0，同许可证下复用）；保留 Kianuni 署名与来源说明（文件头 + `THIRD_PARTY_NOTICES.md` §5） |
| 仍需人工确认 | 否 |

## 7. Erosion — 设计参考

| 项目 | 内容 |
|---|---|
| 作者 / 组织 | lunginspector / jailbreak.party 及贡献者 |
| GitHub | https://github.com/jailbreakdotparty/Erosion |
| 使用的版本 / 提交 | 默认分支 `main`，最后推送 2026-11-14 |
| 许可证 | **GPL-3.0**（仓库 `LICENSE`） |
| 证据来源 | https://github.com/jailbreakdotparty/Erosion/blob/main/LICENSE |
| LilaShift 对应功能 | 壁纸描述符布局与 PosterBoard 目标（`.tendies` 描述符） |
| 对应源码文件 | `GestaltX/CustomizationThemes.swift`、`GestaltX/GXCustomizationAccess.m`（仅遵循描述符约定；头部已补 URL） |
| 使用关系 | **设计参考**（未复制代码；GestaltX 自有原生界面、有界压缩包校验、运行时容器身份检查、隔离的壁纸归属记录、已验证写入与原始文件恢复） |
| 主要修改 | 无代码移植；仅参考描述符布局与目标命名 |
| 是否打包进入 IPA | 否 |
| 版权与许可证义务 | GPL-3.0；保留来源说明 |
| 仍需人工确认 | 否 |

## 8. Gester — 设计参考

| 项目 | 内容 |
|---|---|
| 作者 / 组织 | sasobhabha；版权 (c) 2026 KAMUI contributors |
| GitHub | https://github.com/sasobhabha/Gester |
| 使用的版本 / 提交 | 默认分支 `main`，最后推送 2026-11-09 |
| 许可证 | **MIT**（仓库 `LICENSE`；"MIT License / Copyright (c) 2026 KAMUI contributors"；随 App 分发的 `Gester-MIT.txt` 与上游逐字节相同） |
| 证据来源 | https://github.com/sasobhabha/Gester/blob/main/LICENSE |
| LilaShift 对应功能 | PosterBoard 描述符提供者、标识符再生、PosterBoard 刷新标志（`PBF_RESET_FILE_PROTECTIONS`） |
| 对应源码文件 | `GestaltX/CustomizationStore.swift`（刷新标志）、`GestaltX/CustomizationThemes.swift`、`GestaltX/GXCustomizationAccess.m`（仅遵循键名与描述符约定；头部已补 URL） |
| 使用关系 | **设计参考**（未复制代码；仅参考键名与描述符约定） |
| 主要修改 | 无代码移植。另注意：Gester 的 class-2 无 App Group 回退（27.2 路径）**默认关闭**，不得作为默认路径启用（其 README 明确说明该路径可能导致应用被终止）；其 class 7 symlink 策略（27.2 可用路径）仅作为未来研究候选，未并入写路径 |
| 是否打包进入 IPA | 否 |
| 版权与许可证义务 | MIT（保留版权声明即可；全文随 App 分发于 `Gester-MIT.txt`） |
| 仍需人工确认 | 否 |

## 9. ZIPFoundation — 直接集成（库）

| 项目 | 内容 |
|---|---|
| 作者 / 组织 | Thomas Zoechling |
| GitHub | https://github.com/weichsel/ZIPFoundation |
| 使用的版本 / 提交 | **0.9.21**（精确版本；`project.pbxproj` 的 `requirement = {kind = exactVersion; version = 0.9.21; }` 与 `Package.resolved` 一致，revision `e7048f0569f0ba37df26f8357f560b9d25e9a284`） |
| 许可证 | **MIT**（仓库 `LICENSE`，默认分支 `development`；"MIT License / Copyright (c) 2017-2026 Thomas Zoechling"） |
| 证据来源 | https://github.com/weichsel/ZIPFoundation/blob/0.9.21/LICENSE |
| LilaShift 对应功能 | ZIP 压缩包读取与解压（壁纸包导入） |
| 对应源码文件 | `GestaltX/CustomizationFiles.swift`（`import ZIPFoundation`；头部已注明版本与 MIT）；Swift Package 依赖 |
| 使用关系 | **直接集成**（Swift Package 链接的库） |
| 主要修改 | 无修改 |
| 是否打包进入 IPA | 是（链接进 App） |
| 版权与许可证义务 | MIT（保留版权声明；全文随 App 分发于 `ZIPFoundation-MIT.txt`，2026-11-14 已更新版权年份 2017-2025 → 2017-2026，现与上游逐字节相同） |
| 仍需人工确认 | 否 |

## 10. Primer Octicons — 直接集成（资源）

| 项目 | 内容 |
|---|---|
| 作者 / 组织 | GitHub Inc. |
| GitHub | https://github.com/primer/octicons |
| 使用的版本 / 提交 | 默认分支 `main`，最后推送 2026-11-06；使用 `icons/mark-github-16.svg` |
| 许可证 | **MIT**（仓库 `LICENSE`；"MIT License / Copyright (c) 2026 GitHub Inc."；README §License："Code License: MIT / Applies to all other files"） |
| 证据来源 | https://github.com/primer/octicons/blob/main/LICENSE |
| LilaShift 对应功能 | 关于页的 GitHub 图标 |
| 对应源码文件 | `GestaltX/Assets.xcassets/GitHubMark.imageset/GitHubMark.svg`（随 App 打包的资源） |
| 使用关系 | **直接集成**（资源文件） |
| 主要修改 | 无修改 |
| 是否打包进入 IPA | 是（图片资源） |
| 版权与许可证义务 | MIT（全文随 App 分发于 `Primer-Octicons-MIT.txt`，与上游逐字节相同）；**商标另计**：GitHub 名称与标志仍为 GitHub 商标，使用须遵循 GitHub logo 指南；`THIRD_PARTY_NOTICES.md` 已载明该商标声明。未修改的 UI 归属用途无需额外动作 |
| 仍需人工确认 | 否（未修改的 UI 归属用途；若未来改变标志用法须重新确认 logo 指南） |

## 11. MGKeys — 研究参考与复用元数据

| 项目 | 内容 |
|---|---|
| 作者 / 组织 | PoomSmart |
| GitHub | https://github.com/PoomSmart/MGKeys |
| 使用的版本 / 提交 | `db9cf77fa9d5330070b3dcb73fc1fd6a271fc421`，iOS 27.2 数据基线；2026-11-27 核查仍为最新 master |
| 许可证 | **MIT**（仓库 `LICENSE`；"MIT License / Copyright (c) 2020 - 2026 PoomSmart"） |
| 证据来源 | https://github.com/PoomSmart/MGKeys/blob/master/LICENSE |
| LilaShift 对应功能 | MobileGestalt 公开键映射对照（预设目录与能力表的键名核对） |
| 对应源码文件 | `GestaltX/Capabilities.swift`、`GestaltX/PresetCatalog.swift` 的键名核对；`GestaltX/MGDatabaseSeed.swift` 中 77 个已用键的 readableName / introduced / reintroduced 元数据 |
| 使用关系 | **研究参考 + 复用数据**；名称与版本范围逐项转录，应用实现与策略自行开发；上游 Python 脚本不进入 App |
| 主要修改 | 仅纳入 77 个已用键；不打包上游完整表；没有上游探针证据的值仍明确标为未验证 |
| 是否打包进入 IPA | 是（上述元数据子集） |
| 版权与许可证义务 | 保留 PoomSmart 版权和 MIT 全文；已纳入 `THIRD_PARTY_NOTICES.md` 及随包 `ThirdPartyNotices.txt`，关于页可直接查看 |
| 仍需人工确认 | 否 |

## 12. Nugget — 研究参考（AGPL-3.0，禁止移植）

| 项目 | 内容 |
|---|---|
| 作者 / 组织 | leminlimez |
| GitHub | https://github.com/leminlimez/Nugget |
| 使用的版本 / 提交 | 默认分支 `main`，最后推送 2026-09-24 |
| 许可证 | **AGPL-3.0**（仓库 `LICENSE`） |
| 证据来源 | https://github.com/leminlimez/Nugget/blob/main/LICENSE；README 警告（第 10–11 行）："DO NOT USE THIS ON iOS 27! It will most likely result in data loss. Apple has patched the partial restore method that Nugget uses." |
| LilaShift 对应功能 | 功能组织方式与交互设计参考（分类、搜索、筛选；"改什么、改成什么、有什么风险"的呈现） |
| 对应源码文件 | `GestaltX/Capabilities.swift`、`GestaltX/PresetCatalog.swift`（仅在注释/证据文本中引用对照关系） |
| 使用关系 | **研究参考**（仅设计参考；**未移植任何代码**——已用代码标识符检索验证：除归属注释与测试断言外，无 Nugget 代码标识符） |
| 主要修改 | 无。特别注意：**不得移植其恢复代码**——其备份恢复法在 iOS 27 上已失效（README 警告可能导致数据丢失），且 AGPL-3.0 移植会触发整体 AGPL 义务（网络服务也要开源），与现有 GPL-3.0 授权体系冲突。LilaShift 的恢复是文件级（原位写 + 备份 + 回读验证 + 原位回滚），与 Nugget 的方法不同 |
| 是否打包进入 IPA | 否 |
| 版权与许可证义务 | AGPL-3.0：仅作设计参考时无义务；**一旦移植代码即触发 AGPL 义务**。注明来源不等于获得使用许可 |
| 仍需人工确认 | 否（只要坚持不移植） |

## 13. mond — 研究参考（AGPL-3.0，禁止移植）

| 项目 | 内容 |
|---|---|
| 作者 / 组织 | rooootdev |
| GitHub | https://github.com/rooootdev/mond |
| 使用的版本 / 提交 | 默认分支 `main`，最后推送 2026-11-11 |
| 许可证 | **AGPL-3.0**（仓库 `LICENSE`） |
| 证据来源 | https://github.com/rooootdev/mond/blob/main/LICENSE；README 版本支持表：iOS 27.0 dev beta 1–4 支持，dev beta ≥ 5 与 public beta ≥ 3 不支持（注意 README 标题行 "Edit MobileGestalt on iOS 26.0 - 26.7.2 / 27.2!" 与其版本表矛盾，以版本表为准） |
| LilaShift 对应功能 | MobileGestalt 键映射对照 |
| 对应源码文件 | `GestaltX/Capabilities.swift`、`GestaltX/PresetCatalog.swift`（仅在注释/证据文本中引用对照关系） |
| 使用关系 | **研究参考**（仅键名对照；**未移植任何代码**——已用代码标识符检索验证） |
| 主要修改 | 无 |
| 是否打包进入 IPA | 否 |
| 版权与许可证义务 | AGPL-3.0：仅作参考时无义务；**一旦移植代码即触发 AGPL 义务**。注明来源不等于获得使用许可 |
| 仍需人工确认 | 否（只要坚持不移植） |

## 14. GestaltEdit — 研究参考（许可证已更正）

| 项目 | 内容 |
|---|---|
| 作者 / 组织 | frs0n |
| GitHub | https://github.com/frs0n/GestaltEdit |
| 使用的版本 / 提交 | 默认分支 `main`，最后推送 2026-11-13 |
| 许可证 | **GPL-3.0-or-later**（当前；仓库 `LICENSE` 为 GPL v3 文本；README §License："[GNU General Public License v3.0 or later](LICENSE)"，徽章 `GPL-3.0-or-later`）。**许可证历史（已逐提交核实）**：MIT（2026-08-11 首次公开，`9d73f4a`）→ PolyForm Noncommercial 1.0.0（2026-08-20，`bca57fd`，"Relicense under PolyForm Noncommercial 1.0.0; trim READMEs"）→ GPL v3（2026-11-09，`ed8192e`，"Replace bad_query with worse_query"，该提交同时改动 `LICENSE`；与采用 GPL 许可的 worse_query 一致，属作者主动重新许可） |
| 证据来源 | https://github.com/frs0n/GestaltEdit/blob/main/LICENSE；`raw.githubusercontent.com/frs0n/GestaltEdit/<sha>/LICENSE`（逐提交核实）；`api.github.com/repos/frs0n/GestaltEdit/commits?path=LICENSE` |
| LilaShift 对应功能 | 工作流程参考（MobileGestalt 编辑流程） |
| 对应源码文件 | 无（仅在 `GestaltX/AboutView.swift` 的致谢列表中引用） |
| 使用关系 | **研究参考**（仅工作流程参考；未包含任何代码） |
| 主要修改 | 无。**更正说明**：本仓库此前的声明（PolyForm Noncommercial 1.0.0）仅在 2026-08-20 至 2026-11-09 期间为真，现已过时；2026-11-14 已更正为 GPL-3.0-or-later 并记录历史。非商业限制已不再适用 |
| 是否打包进入 IPA | 否 |
| 版权与许可证义务 | GPL-3.0-or-later：仅作参考时无义务 |
| 仍需人工确认 | 否（许可证已核实；若未来要移植其代码，须按 GPL-3.0-or-later 处理） |

## 15. SnapshotTesting — 测试工具（不随 IPA 分发）

| 项目 | 内容 |
|---|---|
| 作者 / 组织 | Point-Free, Inc.（pointfreeco） |
| GitHub | https://github.com/pointfreeco/swift-snapshot-testing |
| 使用的版本 / 提交 | **1.19.7**（精确版本；`project.pbxproj` 的 `requirement = {kind = exactVersion; version = 1.19.7; }`；测试 target 专用） |
| 许可证 | **MIT**（仓库 `LICENSE`；"MIT License / Copyright (c) 2019 Point-Free, Inc."） |
| 证据来源 | https://github.com/pointfreeco/swift-snapshot-testing/blob/main/LICENSE |
| LilaShift 对应功能 | SwiftUI 关键卡片的快照回归测试（预设目录、智能故障诊断、个性化中心、系统健康评分） |
| 对应源码文件 | `tests/ViewSnapshotTests.swift` 等（测试 target；`GestaltXTests/__Snapshots__/` 参考图随代码入库） |
| 使用关系 | **测试工具**（SPM 依赖，仅测试 target；不增加 App 体积） |
| 主要修改 | 无。快照参考图须在与 CI 相同的模拟器/Xcode 上录制；UI 改动须有意更新参考图 |
| 是否打包进入 IPA | 否 |
| 版权与许可证义务 | MIT（保留版权声明即可）；测试工具不随 App 分发，许可证文本不打包进 App（上游链接见上） |
| 仍需人工确认 | 否——构建清单问题已在 Stage 0（P0 LICENSE SYNC）修复：`Package.resolved` 现固定 SnapshotTesting **1.19.7**（revision `1488390b0735e726564b948bf08b384398bdab5c`，`git ls-remote` 核实上游 tag `1.19.7`，轻量 tag、无 `^{}` 解引用，2026-11-17）。`originHash` 未随手改重算，下次 Xcode 解析依赖时会重新生成；仍建议在有 Xcode 的环境跑一次 `xcodebuild -resolvePackageDependencies` 复核 |

## 16. SwiftLint — 构建工具（不随 IPA 分发）

| 项目 | 内容 |
|---|---|
| 作者 / 组织 | Realm Inc. / The SwiftLint Contributors |
| GitHub | https://github.com/realm/SwiftLint |
| 使用的版本 / 提交 | CI 经 Homebrew 安装（`.github/workflows/swiftlint.yml`）；规则集为仓库根 `.swiftlint.yml`（最小规则集，仅启用当前代码已通过的规则） |
| 许可证 | **MIT**（仓库 `LICENSE`；"The MIT License (MIT) / Copyright (c) 2025 The SwiftLint Contributors"） |
| 证据来源 | https://github.com/realm/SwiftLint/blob/main/LICENSE |
| LilaShift 对应功能 | Swift 代码风格与静态检查（CI 非阻塞先行） |
| 对应源码文件 | `.swiftlint.yml`（配置）；`.github/workflows/swiftlint.yml`（CI） |
| 使用关系 | **构建工具**（不进入 App） |
| 主要修改 | 无。规则收紧须逐步进行，不得为通过检查而一次性重构代码 |
| 是否打包进入 IPA | 否 |
| 版权与许可证义务 | MIT；工具不随 App 分发 |
| 仍需人工确认 | 否 |

---

## 17. WQFiles — 研究参考

| 项目 | 内容 |
|---|---|
| 作者 / 组织 | kolbicz |
| GitHub | https://github.com/kolbicz/WQFiles |
| 使用的版本 / 提交 | 未记录（NOT RECORDED）：仓库内此前除 URL 外无任何版本/commit 记录；Stage 1 如需对照须补记 |
| 许可证 | **GPL-3.0**（2026-11-17 核实：GitHub 仓库页标注 "GNU General Public License v3.0 (GPL-3.0)"，仓库含 `LICENSE` 文件；此前 `docs/APP_APPEARANCE_RESEARCH_ZH.md` 的 GPL-3.0 说法经此次核实确认） |
| 证据来源 | https://github.com/kolbicz/WQFiles（仓库页许可证标注与 `LICENSE` 文件） |
| LilaShift 对应功能 | LaunchServices 数据库发现：通过 LaunchServices 数据库定位已安装 App 的容器（App 数据、App Group、扩展数据） |
| 对应源码文件 | `GestaltX/GXLaunchServicesDatabase.m:3`（头注释引用；独立实现） |
| 使用关系 | **研究参考**（reference only; independently implemented）：仅研究了其数据库发现思路，**未复制任何代码** |
| 主要修改 | 无（无代码引入） |
| 是否打包进入 IPA | 否 |
| 版权与许可证义务 | GPL-3.0；仅作研究参考且无代码再分发，无分发义务；署名与来源已记入 `THIRD_PARTY_NOTICES.md` §10 与 About 页 |
| 仍需人工确认 | 否（许可证已核实；版本/commit 补记属 Stage 1 研究任务） |

---

## 18. AirCard — 改编

| 字段 | 内容 |
|---|---|
| 作者 / 组织 | Mak5er |
| GitHub | https://github.com/Mak5er/AirCard-iOS |
| 使用的版本 / 提交 | v1.3.2 |
| 许可证 | **MIT**（Copyright (c) 2026 Johnny Franks） |
| 证据来源 | https://github.com/Mak5er/AirCard-iOS（仓库页许可证标注与 `LICENSE` 文件）；`audit/audit-aircard-worstgestalt-idevicepair.md` |
| LilaShift 对应功能 | 钱包卡面预览、锁屏密码键盘主题预览、配对文件结构校验（仅预览与导出，不写入 Wallet / 锁屏） |
| 对应源码文件 | `GestaltX/W10AirCard.swift`、`GestaltX/W10AirCardViews.swift` |
| 使用关系 | **改编**（adapted code）：机制用 LilaShift 自有 Swift 重写，数据表（卡面尺寸与文件名、AID → 发卡网络前缀、键盘几何与拉丁/俄/乌下标表、.passthm 条目命名）逐值转录核对 |
| 主要修改 | 未移植 RespringHelper（NeoSpring，无许可证）、预编译 AirliftFFI、LocalDevVPN、实时卡片发现与全部写入路径 |
| 是否打包进入 IPA | 是（预览功能随 App 分发；MIT 全文见 `GestaltX/Licenses/AirCard-MIT.txt`） |
| 版权与许可证义务 | MIT；署名与来源已记入 `THIRD_PARTY_NOTICES.md` §13 与 About 页 |
| 仍需人工确认 | 否（许可证已核实；版本 v1.3.2 已记录） |

---

## LilaShift 5.0.0 Wave 1 — 新增来源（2026-11-28）

Wave 1 新增六项诊断/审计功能（W1 设备诊断、W2 结构化日志、W3 IPA 安全审计、
W4 MG 键值表、W5 网络探针、W6 文件浏览）。审计记录见 `audit/`；以下来源均未逐行
复制源码——机制用 LilaShift 自有 Swift 重写，数据表由自有生成器重新生成或逐值转录。
完整声明见 `THIRD_PARTY_NOTICES.md` §12。

| 来源 | 许可证 | 移植范围 |
|---|---|---|
| devicekit/DeviceKit 5.10.0 | MIT | 机型映射与屏幕参数转录（`DeviceDiagnostics.swift`）；无代码复制，无新增依赖 |
| Kianuni/WQGuard v1.3.6 | MIT | Mach-O / CSBlob / IPA 扫描 / 威胁库 / CVE 雷达设计重写；13 项 CVE 分数已按 NVD 重核，上游分数未入库 |
| GoldensHQ/worstgestalt | GPL-3.0（**不是 AGPL**） | 仅键值表数据，自有生成器从 The Apple Wiki 重新生成，943 键逐项核对一致 |
| The Apple Wiki《List of MobileGestalt keys》 | CC BY-SA 4.0 | 943 键可读名 + 671 条英文描述；再分发须保留署名与相同方式共享 |
| ahmadrezaei/ip-tools | MIT | NetCore 设计重写（ICMP 编解码、无特权 socket、ping/tracer、RIPEstat 端点）；无文件逐字复制 |
| gewill/PingKit | MIT | 仅设计参考（发送失败计入丢包、局域网提示）；无代码复制 |
| RIPEstat Data API | 数据源（无代码） | 出口 ASN 查询；仅发送公网出口 IP，私网地址事前拒绝 |
| Kianuni/Erosion-CN v1.0.8（开屏路径 v1.0.6/v1.0.7） | GPL-3.0 | W6 文件浏览多选/导入/开屏路径表；开屏路径全部“待核实”，未移植批量删除、广告锁定与跨应用清理 |
| kolbicz/WQFiles | GPL-3.0 | W6 只读跨应用浏览与缓存统计；未移植任何清理 |

## LilaShift 5.0.0 Wave 2 — 新增来源（2026-11-29）

Wave 2 W9 Camlo 创作子集（9 项）。审计记录见 `audit/`；以下来源未逐行复制源码——
机制用 LilaShift 自有 Swift 重写，参数范围按上游文档复现。完整声明见
`THIRD_PARTY_NOTICES.md`（Camlo 条目）。

| 来源 | 许可证 | 移植范围 |
|---|---|---|
| Kianuni/Camlo v1.3.4（`be573b39`） | GPL-3.0 | 上滑变身 6 曲线、视差深度 25%–100%、AI 抠图（端侧 Vision）、8 款粒子、视频 12/18/24 FPS 与 150 帧预算、昼夜双生 appearanceAware 清单、120Hz 试穿预览（仅预览，不宣称帧率）、已装锁屏管理、.tendies X-Ray 检查；只导出静态 PNG 与清单 JSON 到照片/文件，不直写 PosterBoard；未移植 `wallpapers/` 内容与 Duo 双屏引擎 |

**暂缓（未进 5.0.0）**：GoldenNugget-mobile（AGPL，5 组须三项评审）、`bad_query` 后端
（须 iOS 26.x 真机验证）、airlift 第二漏洞链（须产品决策）、idevice_pair 结构校验
（仅 airlift 后有意义）。

## LilaShift 5.0.0 Wave 2 — 新增来源（2026-11-29）

Wave 2 W10 新增三项预览功能（钱包卡面、锁屏密码键盘主题、配对文件检查）。
审计记录见 `audit/audit-aircard-worstgestalt-idevicepair.md`；以下来源均未逐行
复制源码——机制用 LilaShift 自有 Swift 重写，数据表逐值转录核对。完整声明见
`THIRD_PARTY_NOTICES.md` §13。

| 来源 | 许可证 | 移植范围 |
|---|---|---|
| Mak5er/AirCard-iOS v1.3.2 | MIT（Copyright (c) 2026 Johnny Franks） | 卡面尺寸与文件名、AID → 发卡网络前缀、键盘几何与拉丁/俄/乌下标表、.passthm 条目命名、配对文件来源；未移植 RespringHelper（NeoSpring，无许可证）、预编译 AirliftFFI、LocalDevVPN、实时卡片发现与全部写入路径 |
| jkcoxson/idevice_pair | 许可证不明（无 LICENSE 文件） | 不可用；配对文件结构校验为 LilaShift 独立实现，仅解析 plist，不用其代码 |

**仍暂缓（未进 5.0.0）**：airlift 第二漏洞链（须产品决策）、idevice_pair 的
USB/Wi-Fi 配对创建（iOS 沙盒内不可行）。

## LilaShift 5.0.0 Reloc — 虚拟定位移植（2026-11-29；MFi 路线已于 5.1.2 第二阶段退役）

虚拟定位功能移植自 Reukix/Reloc v1.0.6（tag `v1.0.6`，提交 `8946413`），
许可证 **AGPL-3.0-only**，原作者 Reukix。完整归属见
`GestaltX/LocationShared/NOTICE.md` 与 `THIRD_PARTY_NOTICES.md` §14；AGPL-3.0
全文随 App 分发（`GestaltX/Licenses/Reloc-AGPL-3.0.txt`，与上游 LICENSE
逐字节一致）。

**退役（5.1.2 第二阶段）**：MFi 外设路线彻底退出产品——iAP2 传输 / MFi
签名 10 个 ObjC 文件、凭据库、Reloc 视图模型与 8 个 SwiftUI 视图、NMEA
逐点引擎、路线引擎、摇杆、反弹回规则与 `Reloc JSON` 备份格式全部删除；
DVT 开发者模拟是唯一虚拟定位入口。仅保留 DVT 页复用的无传输件，移入
`GestaltX/LocationShared/`：`GPXCodec`（GPX 导入导出）、
`NominatimSearchClient`（地点搜索）、`RoutePoint` / `RouteWaypoint` /
`RouteGeometry`（纯测地几何）、`TargetLocation`、收藏夹存储
（`FavoriteLocationStore`，`reloc.favorites` 键保留以兼容旧收藏）。

| 来源 | 许可证 | 移植范围 |
|---|---|---|
| Reukix/Reloc v1.0.6 | AGPL-3.0-only | 5.0.0 时：10 个 ObjC 文件逐字原样（ASN.1 DER、iAP2 线路、MFi 签名、流 socket、虚拟外设传输）+ 12 个 Swift 适配 + 凭据库 + 8 个 SwiftUI 视图适配移植（仅 MapKit、LilaShift 主题、reloc. 前缀文案）+ 12 个核心测试；移植文件均为 AGPL-3.0-only；RLTheme / RLVirtualLocationPage / RLCredentialImportView 为 LilaShift 自写（GPL-3.0-only）。5.1.2 第二阶段后仅剩上文所列 5 组无传输件（仍为 AGPL-3.0-only），其余全部删除；核心测试仅剩 GPX 3 项（`tests/LocationSharedCoreTests.swift`） |

**未移植（凭据）**：上游不带任何 MFi 凭据，本移植也不打包任何凭据——
仓库内无 `.p7b` / `.pk8` 文件、无打包签名器，上游 `loadBundledMFiSigner`
的 Bundle 路径已删除而非搬入。退役后用户也不再需要自备 MFi-v3 凭据。

**品牌**：面向用户的文案已由 Reloc 改为 LilaShift；`Reloc JSON` 备份
格式随退役一并删除，不再保留。

## LilaShift 5.1.0 DVT — 开发者模拟虚拟定位（2026-11-30）

DVT 是唯一虚拟定位路线（Reloc MFi 外设路线已于 5.1.2 第二阶段退役，见
`GestaltX/DVTPort/DVT-NOTICE.md` 与 `THIRD_PARTY_NOTICES.md` §15）。

| 来源 | 许可证 | 移植范围 |
|---|---|---|
| jkcoxson/idevice v0.1.68（commit `c8fff6d7`） | MIT | DVT 引擎基线：Rust 库不进仓，构建时按 pin 克隆并组装 `IDevice.xcframework`；仅 `FFI/IDeviceFFI.h`（手写 reviewed subset）签入；Swift 引擎为 LilaShift 自写 |
| GeoPortApp/geoport-desktop v5.0.3 | GPL-3.0 | 只借流程顺序（发现 → 开发者模式门禁 → 隧道探测 → DVT set → 保持 → clear）；DVT 调用已过期，未抄代码 |
| doronz88/pymobiledevice3 | GPL-3.0 | 只借协议逻辑（RSD 握手、DTX 握手、set/clear selector），用 Swift/Rust-FFI 重写，未抄代码 |
| jkcoxson/LocalDevVPN | StosVPN License | 未打包、未复用代码：只通过 `localdevvpn://enable?scheme=gestaltx` 打开外部 App 连接回环隧道，返回后由本 App 双层探测（utun `10.7.x.x` + TCP `10.7.0.1:49152`）作门禁 |

**未移植 / 未打包**：无共享 MFi 凭据；DVT 不需要 MFi 凭据，只需
开发者模式 + 配对 + LocalDevVPN（外部 App）。配对身份只存本机
Keychain（device-only），不落盘、不分享。模拟位置是开发者模拟
（`isSimulatedBySoftware = true`），自带位置校验的 App（如
Pokémon GO、钉钉增强检测）会拒绝，属预期行为、无解；DVT 页文案
明示，不承诺“所有 App 都跟随”。

## 已调研、未集成（仅作记录，防止未来误认）

| 项目 | 许可证 | 状态 |
|---|---|---|
| WorkPlot（gievano/WorkPlot） | GPL-3.0 | 设计参考：Preset Lab、Session Log、字段编辑器的十六进制查看。**写实现仅在 iOS 27 beta 1–4 验证，正式版未验证，不得移植** |
| idevice（jkcoxson/idevice） | MIT | **已集成（5.1.0 DVT 引擎基线）**：见上文 DVT 章节；此前仅为上游 GestaltX v1.1.1 的设备配对/通知捕获依赖 |
| libimobiledevice | LGPL-2.1-or-later | Tier 2 研究：桌面端设备通信（动态链接）；不编进iOS App |
| pymobiledevice3（doronz88/pymobiledevice3） | GPL-3.0 | **已借协议逻辑（5.1.0 DVT）**：见上文 DVT 章节；代码本身不进 App |
| SideStore / AltStore / LiveContainer | AGPL-3.0 | 仅参考设计，**不得移植代码** |
| Feather / zsign | GPL-3.0 / MIT | 签名/安装研究（属 LilaShift 2.0 另一项目线）；不在本 App 树内 |
| Leaflet / gcoord | — | 不在本树内（属 WLOC 网页工具）；不在此列出 |

---

## 已知问题（需人工跟进）

1. **NeoSpring 无许可证**（见 §4）：**已决定并处理（2026-11-14，用户选方案 c：移除/替换）**。改编的法律依据不足，`GestaltX/NeoSpringView.swift` 已删除，Respring 操作改为手动重启提示，不再随 IPA 分发。重新集成须先获得有效授权并经独立审计与测试。决定前不得新增对该技术的依赖。
2. **依赖图固定记录**：ZIPFoundation 0.9.21、SnapshotTesting 1.19.7 及 CI 已使用的 swift-custom-dump 1.7.3、swift-issue-reporting 2.1.2、swift-syntax 604.0.0 均写入 `Package.resolved`。所有 tag 的提交 SHA 已用上游 Git refs 核实；Xcode 首次解析可刷新 `originHash` 元数据，但不得漂移固定版本或提交。
3. **worse_query 与 Ketamine 的引入提交尚未核实**（见 §2、§3）：低优先级，不影响许可证结论（文件自带完整声明）。
4. **fa 语言的 32 个新增本地化键未经母语审校**（3.0 集成遗留）；本次新增的 21 个关于页键的 8 语种翻译同样未经母语审校，测试只校验格式与脚本，不校验翻译质量。
5. **Wave 1（5.0.0）新增的 281 个本地化键的 8 语种翻译未经母语审校**（见 `records/localization-wave1.md`）；`tests/LocalizationTests.py` 只校验格式、占位符与脚本，不校验翻译质量。简体中文（主界面语言）由人工逐条审校，其余语种如发现不准确欢迎提 issue 修正。
6. **Reloc 移植（5.0.0）新增的 371 个本地化键的 8 语种翻译未经母语审校**（见 `records/reloc-port-2026-11-29.md`）；5.1.2 第二阶段退役时已删 363 个 `reloc.*` 键，仅剩 GPX 错误与收藏 starter 共 8 个键；`tests/LocalizationTests.py` 只校验格式、占位符（以英文值为基准）与脚本，不校验翻译质量。简体中文与英文由人工逐条审校，其余语种如发现不准确欢迎提 issue 修正。
7. **DVT 开发者模拟（5.1.0）未验证**：iOS 27.0.1 / iPhone Air 上是否生效无上游证据；GeoPort 桌面版有 iOS 27“显示成功、地图不动”的公开报告（issue #195）；`dtservicehub` 在 27.0.1 上无 DDI 是否存在无直接证据。验收标准是地图蓝点实际移动，不是 DVT 返回成功。另：Rust `mdns-sd` 组播在 iOS 沙盒内是否可用未验证（U-A，后备 NetService 未实现）；27.0.1 重置窗口未证实，保活取最保守 5 秒（U-B）；每次重配对生成全新身份，须重走设置全流程（G-1）；握手 UUID 只记进 Keychain 备用，无 FFI 绑定（G-2）。新增的 `dvt.*` 本地化键待入库（`scripts/generate_localization.py` 两次运行幂等核实），8 语种翻译未经母语审校。

## Network Hub

Yams 6.2.2 and its LibYAML code implement bounded subscription parsing (MIT). The exact revision and full notices are recorded in [Third-party notices](../THIRD_PARTY_NOTICES.md).

## LilaShift 6.1.0 — 新增来源（2026-12-26）

- **HermesEnabler**（复用数据，MIT）：https://github.com/pookjw/HermesEnabler —— 作者 Jinwoo Kim（pookjw）。watchOS Gestalt 键与构建布局事实据其研究改编，无代码复制；完整声明见 `THIRD_PARTY_NOTICES.md` 与 `GestaltX/Licenses/HermesEnabler-MIT.txt`。
- **IPA Watch**（设计参考，MIT）：https://github.com/ahalotaibi/IPA-Watch —— 侧载应用更新跟踪的设计参考（对照上游 v1.3.8，2026-12-26 核对）；渠道过滤、版本比较、徽标与通知状态机均以原创 Swift 重新实现，无上游代码打包；完整声明（含上游 MIT 全文）见 `THIRD_PARTY_NOTICES.md`。

## LilaShift 实验内核通道 — 新增来源（2027-01-01）

- **Terminus**（打包代码，GPL v3）：https://github.com/Revealer-team/Terminus —— iOS 27.0–27.2.1 内核读写后端与 SpringBoard 远程调用引擎，自上游提交 ab98ffe 经 Facet 的 vendored 副本整树引入（`KernelChannel/Vendor/`，逐文件清单见同目录 `VENDORED-MANIFEST.md`）；通道胶水层、画像门控、undo journal 与实验页为紫序自有代码。树内第三方组件 libgrabkernel2（alfiecg24，MIT）与 partial（dhinakg，MIT）各自许可证随树与许可页保留。完整声明见 `THIRD_PARTY_NOTICES.md` 第 18 条。
- **Cyanide**（改编配方，AGPL-3.0）：https://github.com/kolbicz/Cyanide —— 内核通道首载荷（关闭背光渐变）对唤醒动画设置对象与 `_backlightFadeDuration` 的定位配方改编自其 Home 移植研究；实现以第 18 条的远程调用 API 自行编写，无 Cyanide 代码打包。完整声明见 `THIRD_PARTY_NOTICES.md` 第 19 条。
