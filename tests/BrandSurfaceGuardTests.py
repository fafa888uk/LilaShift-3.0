# SPDX-License-Identifier: GPL-3.0-only
r"""Full-surface brand guard over App source string literals.

Why this file exists (ROUND-R2 follow-up): the older guards each
covered one channel only -- LocalizationTests checked xcstrings
values (names: GestaltX + hotd0g) and two bilingual-literal files
plus the front-page docs (B4), AppGlassWiringTests checks one
glass file, AccessRouteLogDisplayWiringTests pins the session-log
display mapping. Log strings, diagnostic values, AppIntent
descriptions and settings copy scattered through Swift/ObjC
literals in GestaltX/ had no single net, and the name lists were
not unified. This test is that net: it scans every .swift/.m/.h
file under GestaltX/, extracts string literals (comments stripped
first), and asserts no banned upstream name appears in any
literal except the individually allowlisted internal/legal
entries below and the separately registered known-visible leaks.

Standalone file rather than another LocalizationTests method:
the scanner is a self-contained tokenizer with its own unit
tests, and LocalizationTests is already catalog-focused.

Scanner method:
- a single left-to-right pass; // line comments and /* */ block
  comments (Swift-nested) are skipped before any literal is
  recognised, so names mentioned in comments never count;
- literal forms: Swift "..." and triple-quoted strings, raw strings
  #"..."# and raw triple-quoted forms (any hash count), ObjC @"...";
- interpolation \(...) (or \#(...) in raw strings): only the
  static parts are joined and checked; string literals nested
  inside an interpolation are extracted and checked separately;
- C/ObjC character literals ('x', '\'', '"') are skipped so a
  quote inside one cannot open a phantom string;
- literal content is compared in raw source form (escapes are
  not decoded), which is what the allowlist below records.

Allowlist discipline: every entry is one (file, literal) pair
with its own reason -- no whole-file exemptions. A stale entry
(an allowlisted literal that no longer exists) fails the suite,
so the list cannot silently rot. Literals judged user-visible
are NOT allowlisted; they live in KNOWN_VISIBLE_LEAKS, asserted
as an exact set so fixing one (or adding one) turns this suite
red until the registry is updated.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

BANNED_NAMES = (
    "hotd0g", "GestaltX", "NeoSpring", "splork", "worse_query",
    "Erosion", "huamidev", "steam8871", "LCSign", "Ketamine",
    "Nugget", "Gester",
)

import re

def extract_literals(text):
    # Yield (offset, static_content) for every string literal in
    # Swift/ObjC source, skipping // and /* */ (nested) comments.
    # Handles "...", """...""", raw #"..."# / #"""..."""#, ObjC
    # @"...", and interpolation: the static parts of an interpolated
    # literal are joined, and literals nested inside an interpolation
    # are yielded separately. Content is kept in raw source form
    # (escape sequences are not decoded).
    results = []
    i, n = 0, len(text)
    char_lit = re.compile(r"'(?:\\.|[^'\\\n])'")
    while i < n:
        if text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j < 0 else j + 1
            continue
        if text.startswith("/*", i):
            depth, i = 1, i + 2
            while i < n and depth:
                if text.startswith("/*", i):
                    depth += 1; i += 2
                elif text.startswith("*/", i):
                    depth -= 1; i += 2
                else:
                    i += 1
            continue
        start = i
        hashes = 0
        triple = False
        is_string = False
        m = re.match(r"(#+)\"\"\"|(#+)\"", text[i:]) if text[i] == "#" else None
        if m:
            hashes = len(m.group(1) or m.group(2))
            triple = bool(m.group(1))
            i += len(m.group(0)); is_string = True
        elif text.startswith('"""', i):
            triple = True; i += 3; is_string = True
        elif text[i] == '"' or (text[i] == "@" and i + 1 < n and text[i + 1] == '"'):
            if text[i] == "@":
                if text.startswith('"""', i + 1):
                    triple = True; i += 4
                else:
                    i += 2
            else:
                i += 1
            is_string = True
        elif text[i] == "'":
            m2 = char_lit.match(text, i)
            if m2:
                i = m2.end(); continue
            i += 1; continue
        else:
            i += 1; continue
        # collect one literal starting at `start`
        buf = []
        while i < n:
            if triple:
                end = '"""' + "#" * hashes
                if text.startswith(end, i):
                    i += len(end); break
            elif hashes:
                end = '"' + "#" * hashes
                if text.startswith(end, i):
                    i += len(end); break
            else:
                if text[i] == '"':
                    i += 1; break
                if text[i] == "\n":
                    break
            esc = "\\" + "#" * hashes + "(" if hashes else "\\("
            if text.startswith(esc, i):
                # interpolation: skip balanced parens, yield inner literals
                i += len(esc); depth = 1
                while i < n and depth:
                    if text[i] == "(":
                        depth += 1; i += 1
                    elif text[i] == ")":
                        depth -= 1; i += 1
                    elif text[i] == '"':
                        j = i + 1; inner = []
                        while j < n and text[j] != '"':
                            if text[j] == "\\" and j + 1 < n:
                                inner.append(text[j:j + 2]); j += 2
                            else:
                                inner.append(text[j]); j += 1
                        results.append((i, "".join(inner)))
                        i = j + 1
                    elif text.startswith("//", i):
                        j = text.find("\n", i); i = n if j < 0 else j
                    else:
                        i += 1
                continue
            if not hashes and text[i] == "\\" and i + 1 < n:
                buf.append(text[i:i + 2]); i += 2; continue
            if hashes and text[i] == "\\" and text.startswith("\\" + "#" * hashes, i):
                # raw-string escape (not interpolation): keep raw
                buf.append(text[i]); i += 1; continue
            buf.append(text[i]); i += 1
        results.append((start, "".join(buf)))
    return results


ALLOWLIST = (
    ('GestaltX/AboutView.swift',
     'Erosion-GPL-3.0',
     '法律底线：关于页许可全文入口的许可文件资源名，非品牌宣传文案'),
    ('GestaltX/AboutView.swift',
     'GestaltX-GPL-3.0',
     '法律底线：关于页许可全文入口的许可文件资源名，非品牌宣传文案'),
    ('GestaltX/AboutView.swift',
     'Gester-MIT',
     '法律底线：关于页许可全文入口的许可文件资源名，非品牌宣传文案'),
    ('GestaltX/AboutView.swift',
     'hotd0g-GPL-3.0',
     '法律底线：关于页许可全文入口的许可文件资源名，非品牌宣传文案'),
    ('GestaltX/AccessProbeView.swift',
     'hotd0g',
     '诊断页内部检查 id 与诊断值映射的源串；页面标题走本地化文案，诊断值显示时经 displayName 中性映射'),
    ('GestaltX/AccessProbeView.swift',
     'splork',
     '诊断页内部检查 id 与诊断值映射的源串；页面标题走本地化文案，诊断值显示时经 displayName 中性映射'),
    ('GestaltX/AccessProbeView.swift',
     'splork+legacy',
     '诊断页内部检查 id 与诊断值映射的源串；页面标题走本地化文案，诊断值显示时经 displayName 中性映射'),
    ('GestaltX/AccessProbeView.swift',
     'worse_query',
     '诊断页内部检查 id 与诊断值映射的源串；页面标题走本地化文案，诊断值显示时经 displayName 中性映射'),
    ('GestaltX/AccessRouteState.swift',
     'NeoSpring',
     '访问路线内部 rawValue/证据串字面与显示层替换源串；会话日志显示时经 logDisplayText 中性映射，原文不直接展示'),
    ('GestaltX/AccessRouteState.swift',
     'hotd0g',
     '访问路线内部 rawValue/证据串字面与显示层替换源串；会话日志显示时经 logDisplayText 中性映射，原文不直接展示'),
    ('GestaltX/AccessRouteState.swift',
     'route=worse_query',
     '访问路线内部 rawValue/证据串字面与显示层替换源串；会话日志显示时经 logDisplayText 中性映射，原文不直接展示'),
    ('GestaltX/AccessRouteState.swift',
     'splork',
     '访问路线内部 rawValue/证据串字面与显示层替换源串；会话日志显示时经 logDisplayText 中性映射，原文不直接展示'),
    ('GestaltX/AccessRouteState.swift',
     'splork+legacy',
     '访问路线内部 rawValue/证据串字面与显示层替换源串；会话日志显示时经 logDisplayText 中性映射，原文不直接展示'),
    ('GestaltX/AccessRouteState.swift',
     'worse_query',
     '访问路线内部 rawValue/证据串字面与显示层替换源串；会话日志显示时经 logDisplayText 中性映射，原文不直接展示'),
    ('GestaltX/AppArchiveEngine.swift',
     'GestaltX.installationID',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/AppArchiveEngine.swift',
     'GestaltX/ShareInbox',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/AppDirectories.swift',
     'GestaltX/AppAppearance/Drafts',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/AppDirectories.swift',
     'GestaltX/AppArchives',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/AppDirectories.swift',
     'GestaltX/Audio',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/AppDirectories.swift',
     'GestaltX/Audio/Captured',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/AppDirectories.swift',
     'GestaltX/Customization',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/AppDirectories.swift',
     'GestaltX/LaunchImages',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/AppDirectories.swift',
     'GestaltX/LaunchImages/Catalog',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/AppDirectories.swift',
     'GestaltX/NotificationSoundCatalog-v2',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/AppDirectories.swift',
     'GestaltX/Resolution',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/AppDirectories.swift',
     'GestaltX/WallpaperLibrary',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/AppSoundFiles.swift',
     '.GestaltX-',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/AppSoundStore.swift',
     'GestaltX.worse_query.log',
     'GX 层内部日志文件名，写入磁盘日志文件，不作界面文案渲染'),
    ('GestaltX/AppSoundViews.swift',
     'GestaltX.audioLibrary.existing.',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/AppSoundViews.swift',
     'GestaltX.audioLibrary.scanned.',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/AuroraDocumentIntake.swift',
     'GestaltX.acceptedWelcome.v1',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/AuroraDocumentIntake.swift',
     'GestaltX.sharedImportNotice.v1',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/BrandSplashView.swift',
     'GestaltX.acceptedWelcome.v1',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/Capabilities.swift',
     'GestaltX.chinaUnlockIncludesUSModel',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/Capabilities.swift',
     'GestaltX.chinaUnlockRegionCodeID',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/Capabilities.swift',
     'GestaltX.chinaUnlockRegionMode',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/CapabilityGate.swift',
     'GestaltX/Facet/App/StatusBarTool.swift',
     '能力硬线表的内部溯源/说明字段；运行时仅 featureIDs 与 id 被程序消费，statement/source 不渲染'),
    ('GestaltX/CapabilityGate.swift',
     'GestaltX/Facet/Core/FacetFontEngine.swift',
     '能力硬线表的内部溯源/说明字段；运行时仅 featureIDs 与 id 被程序消费，statement/source 不渲染'),
    ('GestaltX/CapabilityGate.swift',
     'GestaltX/MGMonitor.swift (VersionSentinel)',
     '能力硬线表的内部溯源/说明字段；运行时仅 featureIDs 与 id 被程序消费，statement/source 不渲染'),
    ('GestaltX/CapabilityGate.swift',
     'GestaltX/MGMonitor.swift (VersionSentinel.blockedFromBuild)',
     '能力硬线表的内部溯源/说明字段；运行时仅 featureIDs 与 id 被程序消费，statement/source 不渲染'),
    ('GestaltX/CapabilityGate.swift',
     'GestaltX/GestaltManager.swift (mgCacheRouteRequired); GestaltX/Splork/GXMGTokenAccess.m (GXMGNeedsRace)',
     '能力硬线表的内部溯源/说明字段；运行时仅 featureIDs 与 id 被程序消费，statement/source 不渲染'),
    ('GestaltX/CapabilityGate.swift',
     'The hotd0g / worse_query file channel holds through about iOS 27.3 beta 1 builds.',
     '能力硬线表的内部溯源/说明字段；运行时仅 featureIDs 与 id 被程序消费，statement/source 不渲染'),
    ('GestaltX/ContainerOriginals.swift',
     '.GestaltX-',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/ContainerOriginals.swift',
     'com.huami.GestaltX.original',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/CustomizationFiles.swift',
     'GestaltX.worse_query.log',
     'GX 层内部日志文件名，写入磁盘日志文件，不作界面文案渲染'),
    ('GestaltX/CustomizationStore.swift',
     '.GestaltX-stage-',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/CustomizationStore.swift',
     'GestaltX.worse_query.log',
     'GX 层内部日志文件名，写入磁盘日志文件，不作界面文案渲染'),
    ('GestaltX/DeviceBoundPlist.swift',
     'GestaltXDeviceProof',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/DeviceConsolePaths.swift',
     'GestaltX/CapturedSounds',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/DeviceConsolePaths.swift',
     'GestaltX/Pairing',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/DialerSkin.swift',
     '.GestaltX-',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/DialerSkin.swift',
     'GestaltX.worse_query.log',
     'GX 层内部日志文件名，写入磁盘日志文件，不作界面文案渲染'),
    ('GestaltX/Facet/App/NeoSpringView.swift',
     '\n    <!DOCTYPE html>\n    <html>\n      <head><meta name="viewport" content="width=device-width,initial-scale=1"><style>html,body{margin:0;width:100%;height:100%;overflow:hidden;background:#000}iframe{position:fixed;inset:0;width:100%;height:100%;border:0}</style></head>\n      <body>\n        <iframe id="frame" srcdoc="" sandbox="allow-forms allow-modals allow-orientation-lock allow-pointer-lock allow-popups allow-presentation allow-scripts"></iframe>\n        <script>\n          const frame = document.getElementById(\'frame\');\n          const payload = `\n            <html>\n              <body>\n                <script>\n                  const container = document.createElement(\'div\');\n                  container.style.cssText = \'perspective: 1px; perspective-origin: 9999999% 9999999%;\';\n                  document.body.appendChild(container);\n\n                  for (let i = 0; i < 500; i++) {\n                    const layer = document.createElement(\'div\');\n                    layer.style.cssText = \'position: absolute; width: 100vw; height: 100vh; backdrop-filter: blur(100px); -webkit-backdrop-filter: blur(100px); transform: translate3d(100000px, 100000px, \' + i + \'px) rotateY(90deg);\';\n                    container.appendChild(layer);\n                  }\n\n                  setInterval(() => {\n                    try {\n                      if (typeof navigator.share === \'function\') {\n                        navigator.share({ title: \'R\', text: \'R\'.repeat(100000) }).catch(() => {});\n                      }\n                    } catch (_) {}\n                    const bytes = new Uint8Array(1024 * 1024 * 10);\n                    crypto.getRandomValues(bytes.subarray(0, 65536));\n                  }, 0);\n                <\\/script>\n              </body>\n            </html>\n          `;\n          let started = false;\n          let generation = 0;\n          window.startNeoSpring = () => {\n            if (started) return false;\n            started = true;\n            const run = ++generation;\n            requestAnimationFrame(() => requestAnimationFrame(() => {\n              if (started && generation === run) frame.srcdoc = payload;\n            }));\n            return true;\n          };\n          window.stopNeoSpring = () => {\n            started = false;\n            generation++;\n            frame.srcdoc = \'\';\n          };\n        </script>\n      </body>\n    </html>\n    ',
     'JS 桥接函数名/内嵌页脚本内的桥接标识，与 WebView 注入脚本的调用约定，不是界面文案'),
    ('GestaltX/Facet/App/NeoSpringView.swift',
     'window.startNeoSpring()',
     'JS 桥接函数名/内嵌页脚本内的桥接标识，与 WebView 注入脚本的调用约定，不是界面文案'),
    ('GestaltX/Facet/App/NeoSpringView.swift',
     'window.stopNeoSpring && window.stopNeoSpring()',
     'JS 桥接函数名/内嵌页脚本内的桥接标识，与 WebView 注入脚本的调用约定，不是界面文案'),
    ('GestaltX/Facet/AppGlass/Upstream/ZBGlassCompat.m',
     '../../../worse_query.h',
     '构建期头文件包含路径，内部文件名，不进入运行文案'),
    ('GestaltX/Facet/Core/Hotd0g.swift',
     'com.fafa.lilashift.aurora.hotd0g',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/Facet/Core/Hotd0g.swift',
     'lila.hotd0g.circuitBreakerTripped',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/Facet/Duo/DuoAdaptationEngine.swift',
     'GestaltX.launch.database',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/FeatureCatalogViews.swift',
     'GestaltX-GPL-3.0',
     '法律底线：关于页许可全文入口的许可文件资源名，非品牌宣传文案'),
    ('GestaltX/GXCacheDirectory.m',
     '.GestaltX-Caches-',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/GXCacheDirectory.m',
     '.GestaltX-Caches-%@.backup',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/GXCustomizationAccess.m',
     'GestaltX.customization.container.',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/GXCustomizationAccess.m',
     'GestaltX.launch.container.',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/GXCustomizationAccess.m',
     'GestaltX.worse_query.log',
     'GX 层内部日志文件名，写入磁盘日志文件，不作界面文案渲染'),
    ('GestaltX/GXCustomizationAccess.m',
     'worse_query.h',
     '构建期头文件包含路径，内部文件名，不进入运行文案'),
    ('GestaltX/GXEntitlementsReader.m',
     'GestaltX.worse_query.log',
     'GX 层内部日志文件名，写入磁盘日志文件，不作界面文案渲染'),
    ('GestaltX/GXLaunchServicesDatabase.m',
     'GestaltX.launch.database',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/GXLaunchServicesDatabase.m',
     'worse_query.h',
     '构建期头文件包含路径，内部文件名，不进入运行文案'),
    ('GestaltX/GestaltDocument.swift',
     'GestaltX.installationID',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/GestaltDocument.swift',
     'GestaltX/Backups',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/GestaltManager.swift',
     'GestaltX.installationID',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/GestaltManager.swift',
     'GestaltX/Backups',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/GestaltManager.swift',
     'route=mgcache, via=fallback after worse_query, coverage=gx token-path verified',
     '访问路线证据串字面（recordAcquireRoute 记录用）；日志显示层按中性口径映射，不按原文展示'),
    ('GestaltX/GestaltManager.swift',
     'route=none granted, worse_query leases failed coverage verification for groups: , mgcache fallback also failed',
     '访问路线证据串字面（recordAcquireRoute 记录用）；日志显示层按中性口径映射，不按原文展示'),
    ('GestaltX/GestaltManager.swift',
     'route=worse_query, group=, coverage=trial-read FAILED, lease released as fake success',
     '访问路线证据串字面（recordAcquireRoute 记录用）；日志显示层按中性口径映射，不按原文展示'),
    ('GestaltX/GestaltManager.swift',
     'route=worse_query, group=, coverage=trial-read plist verified',
     '访问路线证据串字面（recordAcquireRoute 记录用）；日志显示层按中性口径映射，不按原文展示'),
    ('GestaltX/GestaltX-Bridging-Header.h',
     'worse_query.h',
     '构建期头文件包含路径，内部文件名，不进入运行文案'),
    ('GestaltX/HomeTokenCertStatus.swift',
     'GestaltXShare.appex',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/IPAAuditCVE.swift',
     "No CVE number exists, so there is no NVD record to check. The 8.8 score and the iOS 27.3 fix version are unverified claims, not checked against NVD or an Apple advisory. The 27.3 beta 2 boundary used for exposure comes from LilaShift's own worse_query version sentinel, not from a CVE record.",
     'CVE 条目内部元数据（title/verificationNote）；视图与导出仅渲染 entryID 与 fixedVersionNote，此二字段不渲染'),
    ('GestaltX/IPAAuditCVE.swift',
     'containermanagerd cross-sandbox token escape (worse_query / bad_query)',
     'CVE 条目内部元数据（title/verificationNote）；视图与导出仅渲染 entryID 与 fixedVersionNote，此二字段不渲染'),
    ('GestaltX/LaunchArtworkFiles.swift',
     '.GestaltX-',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/LaunchArtworkFiles.swift',
     '.GestaltX-legacy',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/LaunchArtworkStore.swift',
     'GestaltX.worse_query.log',
     'GX 层内部日志文件名，写入磁盘日志文件，不作界面文案渲染'),
    ('GestaltX/LilaIntelligence.swift',
     'PlugIns/GestaltXShare.appex',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN GestaltHelpers.swift:1027-1044, live probe iPhone19,7 + iPhone16,2, iOS 27',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:26 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:27 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:28 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:31 (GPL-3.0-only); LilaShift capability 'audioMix'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:32 (GPL-3.0-only); LilaShift capability 'spatialAudioRecording'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:33 (GPL-3.0-only); LilaShift capability 'spatialFaceTimeAudio'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:34 (GPL-3.0-only); LilaShift capability 'responsiveShutter'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:35 (GPL-3.0-only); LilaShift capability 'hypertensionNotifications'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:38 (GPL-3.0-only); LilaShift capability 'ai'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:39 (GPL-3.0-only); LilaShift capability 'photosCleanUp'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:40 (GPL-3.0-only); LilaShift capability 'handwritingSynthesis'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:41 (GPL-3.0-only); LilaShift capability 'audioIntelligence'; key cross-checked against MGKeys mapping-gestalt.h (MIT); native baseline: Erosion-CN GestaltHelpers.swift:1027-1044, live probe iPhone19,7 + iPhone16,2, iOS 27",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:42 (GPL-3.0-only); LilaShift capability 'personalTranslator'; key cross-checked against MGKeys mapping-gestalt.h (MIT); native baseline: Erosion-CN GestaltHelpers.swift:1027-1044, live probe iPhone19,7 + iPhone16,2, iOS 27",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:45 (GPL-3.0-only); LilaShift capability 'dynamicIsland'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:46 (GPL-3.0-only); LilaShift capability 'aod'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:47 (GPL-3.0-only); LilaShift capability 'aod'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:48 (GPL-3.0-only); LilaShift capability 'aodVibrancy'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:49 (GPL-3.0-only); LilaShift capability 'liquidGlass'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:50 (GPL-3.0-only); LilaShift capability 'chargeLimit'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:51 (GPL-3.0-only); LilaShift capability 'bootChime'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:52 (GPL-3.0-only); LilaShift capability 'collisionSOS'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:53 (GPL-3.0-only); LilaShift capability 'pwm'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:54 (GPL-3.0-only); LilaShift capability 'pencil'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:55 (GPL-3.0-only); LilaShift capability 'cameraControl'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:56 (GPL-3.0-only); LilaShift capability 'actionButton'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:57 (GPL-3.0-only); LilaShift capability 'tapToWake'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:58 (GPL-3.0-only); LilaShift capability 'stageManager'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:61 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:62 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:63 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:64 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:65 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:66 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:67 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:68 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:69 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:70 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:71 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:72 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:73 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:74 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:75 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:76 (GPL-3.0-only); LilaShift capability 'aodHighLuminance'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     "Erosion-CN MGCacheLayout.swift:77 (GPL-3.0-only); LilaShift capability 'aodFlipbook'; key cross-checked against MGKeys mapping-gestalt.h (MIT)",
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:78 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:79 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:80 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:81 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:82 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:83 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:84 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:85 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:86 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:87 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:88 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/MGDatabaseSeed.swift',
     'Erosion-CN MGCacheLayout.swift:89 (GPL-3.0-only)',
     '内部溯源字段 upstreamSource 的取值；全仓无任何视图消费该字段，不渲染'),
    ('GestaltX/RestoreIntelligence.swift',
     'GestaltX.installationID',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/RestoreIntelligence.swift',
     'GestaltX/Backups',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/RestoreIntelligence.swift',
     'GestaltX/History',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/SessionLogView.swift',
     'GestaltX-session-.log',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/SharedApplicationInventory.swift',
     'GestaltX.applicationInventory.installation',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/SharedApplicationInventory.swift',
     'GestaltX/Applications/Inventory.plist',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/Splork/CacheTokenAccess.m',
     'splork+legacy',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/Splork/CacheTokenAccess.m',
     'unified cache (GestaltX backend): os=%@ route=%@ mode=%@ groups=%@',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/Splork/GXHotd0gAccess.m',
     'GestaltX.access.route.v2',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/Splork/GXHotd0gAccess.m',
     'GestaltX.worse_query.log',
     'GX 层内部日志文件名，写入磁盘日志文件，不作界面文案渲染'),
    ('GestaltX/Splork/GXHotd0gAccess.m',
     '[splork] ',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/Splork/GXHotd0gAccess.m',
     '[splork] %@',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/Splork/GXHotd0gAccess.m',
     'splork',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/Splork/GXHotd0gAccess.m',
     'splork is unavailable on this build',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/Splork/GXHotd0gAccess.m',
     'unknown splork failure',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/Splork/GXHotd0gAccess.m',
     'worse_query',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/Splork/GXMGTokenAccess.m',
     '.GestaltX-Caches-',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/Splork/GXMGTokenAccess.m',
     'GestaltX',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/Splork/GXMGTokenAccess.m',
     'GestaltX.worse_query.log',
     'GX 层内部日志文件名，写入磁盘日志文件，不作界面文案渲染'),
    ('GestaltX/Splork/GXMGTokenAccess.m',
     'acquire path=%@ os=%@ route=splork (parent grant + legacy App Group query) groups=%@',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/Splork/GXMGTokenAccess.m',
     'acquire path=%@ os=%@ selected=%@ method=worse_query mode=legacy groups=%@',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/Splork/GXMGTokenAccess.m',
     'legacy App Group query (selected route=splork)',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/Splork/GXMGTokenAccess.m',
     'splork',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/Splork/GXMGTokenAccess.m',
     'splork could not grant the App Group parent',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/Splork/GXMGTokenAccess.m',
     'splork parent grant did not open the App Group parent; trying legacy App Group query',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/Splork/GXMGTokenAccess.m',
     'splork+legacy',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/Splork/GXMGTokenAccess.m',
     'worse_query',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/Splork/GXMGTokenAccess.m',
     'worse_query.h',
     '构建期头文件包含路径，内部文件名，不进入运行文案'),
    ('GestaltX/Splork/GXSandboxToken.m',
     'GestaltX.helperToken.v1',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/Splork/GXSandboxToken.m',
     'GestaltX.worse_query.log',
     'GX 层内部日志文件名，写入磁盘日志文件，不作界面文案渲染'),
    ('GestaltX/Splork/GXSandboxToken.m',
     'worse_query.h',
     '构建期头文件包含路径，内部文件名，不进入运行文案'),
    ('GestaltX/Splork/GXSystemGroupAccess.m',
     'GestaltX.worse_query.log',
     'GX 层内部日志文件名，写入磁盘日志文件，不作界面文案渲染'),
    ('GestaltX/SystemSettingsView.swift',
     'GestaltX.installationID',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/SystemSettingsView.swift',
     'GestaltX/SystemSettings',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/TemporaryExport.swift',
     'GestaltXExports',
     '内部标识符：存储键/磁盘路径/文件名前缀/产物名/钥匙串或通知标识，不作界面文案渲染'),
    ('GestaltX/worse_query.m',
     'GestaltX.worse_query.log',
     'GX 层内部日志文件名，写入磁盘日志文件，不作界面文案渲染'),
    ('GestaltX/worse_query.m',
     '[worse_query] %@',
     'GX/访问层内部标识：路线 rawValue、日志行、日志标签、存储键或磁盘目录/文件名，只进内部日志文件与磁盘结构，不作界面文案渲染（会话日志显示层另有中性映射）'),
    ('GestaltX/worse_query.m',
     'worse_query.h',
     '构建期头文件包含路径，内部文件名，不进入运行文案'),
)


KNOWN_VISIBLE_LEAKS = ()


def iter_source_files():
    base = ROOT / "GestaltX"
    for path in sorted(base.rglob("*")):
        if path.is_file() and path.suffix in (".swift", ".m", ".h"):
            yield path


def collect_hits():
    """Map (relative file, literal) -> set of banned names found."""
    hits = {}
    for path in iter_source_files():
        text = path.read_text(encoding="utf-8", errors="replace")
        if not any(name in text for name in BANNED_NAMES):
            continue
        relative = path.relative_to(ROOT).as_posix()
        for _offset, literal in extract_literals(text):
            found = {name for name in BANNED_NAMES if name in literal}
            if found:
                hits.setdefault((relative, literal), set()).update(found)
    return hits


class BrandSurfaceGuardTests(unittest.TestCase):
    def test_no_banned_name_in_literals_outside_registries(self):
        hits = collect_hits()
        allowed = {(f, lit) for f, lit, _why in ALLOWLIST}
        leaked = {(f, lit) for f, lit, _where in KNOWN_VISIBLE_LEAKS}
        offenders = sorted(set(hits) - allowed - leaked)
        self.assertEqual(
            offenders, [],
            "Banned upstream name in a GestaltX/ string literal that is "
            "neither allowlisted (internal/legal) nor registered as a "
            "known visible leak: " + "; ".join(
                f"{f}: {lit!r} {sorted(hits[(f, lit)])}" for f, lit in offenders))

    def test_registries_are_current_and_disjoint(self):
        hits = collect_hits()
        allowed = {(f, lit) for f, lit, _why in ALLOWLIST}
        leaked = {(f, lit) for f, lit, _where in KNOWN_VISIBLE_LEAKS}
        self.assertFalse(allowed & leaked, "Entry in both registries")
        self.assertEqual(len(allowed), len(ALLOWLIST), "Duplicate allowlist entry")
        self.assertEqual(len(leaked), len(KNOWN_VISIBLE_LEAKS), "Duplicate leak entry")
        stale = sorted((allowed | leaked) - set(hits))
        self.assertEqual(
            stale, [],
            "Registry entries whose literal no longer exists (fix the "
            "source change through the registry, do not leave it stale): "
            + "; ".join(f"{f}: {lit!r}" for f, lit in stale))

    def test_banned_list_covers_b4_front_doc_names(self):
        # Alignment with the B4 front-doc assertion list in
        # LocalizationTests (the overlapping subset that applies to
        # source literals).
        for name in ("GestaltX", "huamidev", "steam8871", "Erosion",
                     "NeoSpring", "worse_query", "Ketamine", "LCSign",
                     "Nugget", "Gester"):
            self.assertIn(name, BANNED_NAMES)

    # --- scanner self-tests: the guard must actually catch ---

    def test_scanner_ignores_comments(self):
        source = (
            '// "hotd0g" in a line comment\n'
            '/* "splork" /* nested "NeoSpring" */ still comment */\n'
            'let a = "clean"\n')
        self.assertEqual([lit for _o, lit in extract_literals(source)], ["clean"])

    def test_scanner_checks_interpolation_static_parts(self):
        source = 'let a = "[hotd0g] \\(message) done"\n'
        self.assertEqual([lit for _o, lit in extract_literals(source)],
                         ["[hotd0g]  done"])

    def test_scanner_checks_literals_nested_in_interpolation(self):
        source = 'let a = "x \\(flag ? "worse_query" : "ok") y"\n'
        literals = [lit for _o, lit in extract_literals(source)]
        self.assertIn("worse_query", literals)
        self.assertIn("x  y", literals)

    def test_scanner_handles_multiline_raw_and_objc_literals(self):
        source = (
            'let m = """\nline [NeoSpring]\n"""\n'
            'let r = #"a "GestaltX" b"#\n'
            'NSString *s = @"splork";\n')
        literals = [lit for _o, lit in extract_literals(source)]
        self.assertTrue(any("NeoSpring" in lit for lit in literals))
        self.assertTrue(any('a "GestaltX" b' == lit for lit in literals))
        self.assertIn("splork", literals)

    def test_scanner_char_literal_quote_does_not_open_string(self):
        source = "char q = '\"'; NSString *s = @\"Erosion\";\n"
        self.assertEqual([lit for _o, lit in extract_literals(source)], ["Erosion"])


if __name__ == "__main__":
    unittest.main()
