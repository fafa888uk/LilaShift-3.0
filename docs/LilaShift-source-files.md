# 紫序 · LilaShift 源文件名对照

用 Xcode 打开 [LilaShift.xcworkspace](../LilaShift.xcworkspace)。工作区使用 [LilaShift.xcodeproj](../LilaShift.xcodeproj/)，主应用源码位于 [LilaShift](../LilaShift/)。

部分历史文档和开源致谢沿用当时的源码文件名。可在下表找到对应的现行文件。

Historical documents and attribution records use the source filenames from their respective revisions. The links below open the current files.

| 历史文件名 / Historical filename | 现行文件 / Current file |
| --- | --- |
| `AuroraClassicPageHost.swift` | [LilaShiftClassicPageHost.swift](../LilaShift/LilaShiftClassicPageHost.swift) |
| `AuroraDesignSystem.swift` | [LilaShiftDesignSystem.swift](../LilaShift/LilaShiftDesignSystem.swift) |
| `AuroraDestination.swift` | [LilaShiftDestination.swift](../LilaShift/LilaShiftDestination.swift) |
| `AuroraDocumentIntake.swift` | [LilaShiftDocumentIntake.swift](../LilaShift/LilaShiftDocumentIntake.swift) |
| `AuroraFeatureRegistry.swift` | [LilaShiftFeatureRegistry.swift](../LilaShift/LilaShiftFeatureRegistry.swift) |
| `AuroraHomeView.swift` | [LilaShiftHomeView.swift](../LilaShift/LilaShiftHomeView.swift) |
| `AuroraIntegrationAdapters.swift` | [LilaShiftIntegrationAdapters.swift](../LilaShift/LilaShiftIntegrationAdapters.swift) |
| `AuroraProductNavigation.swift` | [LilaShiftProductNavigation.swift](../LilaShift/LilaShiftProductNavigation.swift) |
| `AuroraRootView.swift` | [LilaShiftRootView.swift](../LilaShift/LilaShiftRootView.swift) |
| `AuroraToolDirectory.swift` | [LilaShiftToolDirectory.swift](../LilaShift/LilaShiftToolDirectory.swift) |
| `CamloStudio.swift` | [LilaShiftWallpaperStudio.swift](../LilaShift/LilaShiftWallpaperStudio.swift) |
| `CamloStudioCreationView.swift` | [LilaShiftWallpaperStudioCreationView.swift](../LilaShift/LilaShiftWallpaperStudioCreationView.swift) |
| `CamloStudioLibraryView.swift` | [LilaShiftWallpaperStudioLibraryView.swift](../LilaShift/LilaShiftWallpaperStudioLibraryView.swift) |
| `CamloStudioView.swift` | [LilaShiftWallpaperStudioView.swift](../LilaShift/LilaShiftWallpaperStudioView.swift) |
| `CamloTendiesInspector.swift` | [LilaShiftWallpaperPackInspector.swift](../LilaShift/LilaShiftWallpaperPackInspector.swift) |
| `CamloVideoWallpaper.swift` | [LilaShiftVideoWallpaper.swift](../LilaShift/LilaShiftVideoWallpaper.swift) |
| `GestaltXApp.swift` | [LilaShiftApp.swift](../LilaShift/LilaShiftApp.swift) |
| `LilaImageService.swift` | [LilaShiftImageService.swift](../LilaShift/ImagePipeline/LilaShiftImageService.swift) |
| `LilaBrandUI.swift` | [LilaShiftBrandUI.swift](../LilaShift/LilaShiftBrandUI.swift) |
| `LilaIntelligence.swift` | [LilaShiftIntelligence.swift](../LilaShift/LilaShiftIntelligence.swift) |
| `LilaIntelligenceCore.swift` | [LilaShiftIntelligenceCore.swift](../LilaShift/LilaShiftIntelligenceCore.swift) |
| `LilaIntelligenceViews.swift` | [LilaShiftIntelligenceViews.swift](../LilaShift/LilaShiftIntelligenceViews.swift) |
| `LilaMotion.swift` | [LilaShiftMotion.swift](../LilaShift/LilaShiftMotion.swift) |
| `LilaPreferencesBackup.swift` | [LilaShiftPreferencesBackup.swift](../LilaShift/LilaShiftPreferencesBackup.swift) |
| `LilaPreferencesBackupView.swift` | [LilaShiftPreferencesBackupView.swift](../LilaShift/LilaShiftPreferencesBackupView.swift) |
| `LilaSystemEffects.swift` | [LilaShiftSystemEffects.swift](../LilaShift/LilaShiftSystemEffects.swift) |
| `LilaUnifiedStyles.swift` | [LilaShiftUnifiedStyles.swift](../LilaShift/LilaShiftUnifiedStyles.swift) |
| `W10AirCard.swift` | [LilaShiftCardPreview.swift](../LilaShift/LilaShiftCardPreview.swift) |
| `W10AirCardViews.swift` | [LilaShiftCardPreviewViews.swift](../LilaShift/LilaShiftCardPreviewViews.swift) |
| `AuroraNavigationUITests.swift` | [LilaShiftNavigationUITests.swift](../UITests/LilaShiftNavigationUITests.swift) |
| `AuroraDesignSystemTests.swift` | [LilaShiftDesignSystemTests.swift](../tests/LilaShiftDesignSystemTests.swift) |
| `CamloStudioTests.swift` | [LilaShiftWallpaperStudioTests.swift](../tests/LilaShiftWallpaperStudioTests.swift) |
| `LilaIntelligenceTests.swift` | [LilaShiftIntelligenceTests.swift](../tests/LilaShiftIntelligenceTests.swift) |
| `W10AirCardTests.swift` | [LilaShiftCardPreviewTests.swift](../tests/LilaShiftCardPreviewTests.swift) |

旧版回归检查直接读取 `LilaShift/AuroraClassicPageHost.swift`。此路径保留与现行文件相同的源码，应用目标只编译 `LilaShiftClassicPageHost.swift`。修改此文件时请同步兼容副本，工作区测试会检查两者内容一致。
