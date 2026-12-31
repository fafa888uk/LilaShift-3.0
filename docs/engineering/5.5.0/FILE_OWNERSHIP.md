# 紫序 5.5.0 · 文件分工

[工程记录](README.md) · [开发范围](TASKS.md) · [集成顺序](INTEGRATION.md)

下面是当时的文件分工。共享文件一次只由一方提交，改动前登记范围，集成时记录提交号。

## 页面和发布配置

- `LilaShift/AuroraHomeView.swift`、`AuroraRootView.swift` 的视觉层，`AuroraDesignSystem.swift` 的样式与 `Aurora.xcstrings` 的界面文案。
- 个性化、壁纸视觉工具、OTA 更新中心、设置与各中心页面的展示组件。
- `codemagic.yaml`、版本号、构建号、发布脚本、README 和本目录的工程记录。

## 架构、性能和数据

- `LilaShift/AuroraFeatureRegistry.swift`、`AuroraClassicPageHost.swift` 的路由逻辑，以及 `ContentView` 的路由分发。
- `NetworkHub*`、`HomeDiagnosticsCache.swift`、`SearchDebouncer.swift`、`W5NetworkProbe.swift`、`WallpaperPreviewSession.swift` 等服务、缓存与状态管理文件。范围以 PR #36、#37 的差异为准。

## 共用的文件

`AuroraHomeView.swift`、`AuroraRootView.swift` 和 `AuroraFeatureRegistry.swift` 同时涉及数据与界面。当时由 Codex 处理路由和数据连接，Muse 维护视觉组件，并在集成时合并独立的组件文件。`project.pbxproj` 和版本号由 Muse 在集成与发布阶段统一处理。
