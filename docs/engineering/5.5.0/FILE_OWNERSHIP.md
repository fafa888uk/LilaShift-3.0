# 5.5.0 文件归属

规则：同一文件同一时间只允许一方修改；改共享文件前先在此登记，完成后在 INTEGRATION.md 交接记录中注明提交号。

## Muse 归属（产品/UI/发布）

- Aurora 展示组件与页面呈现：LilaShift/LilaShiftHomeView.swift、LilaShiftRootView.swift 的视觉层、LilaShiftDesignSystem.swift、Aurora.xcstrings（词条文案）。
- 个性化、壁纸视觉工具、OTA 更新中心界面、设置与各中心页面的展示层组件。
- 工程与发布：codemagic.yaml、版本号与构建号、发布脚本、README、docs/engineering/5.5.0/。

## Codex 归属（架构/路由/性能/数据）

- 路由与注册表：LilaShift/LilaShiftFeatureRegistry.swift、LilaShiftClassicPageHost.swift 的路由逻辑、ContentView 路由分发。
- 网络服务、缓存与状态：NetworkHub*、HomeDiagnosticsCache.swift、SearchDebouncer.swift、W5NetworkProbe.swift、WallpaperPreviewSession.swift 等服务层文件（以 PR #36/#37 实际改动为准）。

## 共享文件（须先协调）

- LilaShift/LilaShiftHomeView.swift、LilaShift/LilaShiftRootView.swift、LilaShift/LilaShiftFeatureRegistry.swift：Codex 负责路由/数据接线，Muse 负责视觉呈现；同一时段只一方提交，另一方以独立组件文件开发后由 Muse 集成时合并。
- project.pbxproj、版本号文件：仅 Muse 在集成与发布阶段修改。
