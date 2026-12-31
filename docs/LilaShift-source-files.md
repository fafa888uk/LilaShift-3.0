# 紫序 · LilaShift 源文件名对照

用 Xcode 打开 [LilaShift.xcworkspace](../LilaShift.xcworkspace)。部分自有界面源码已迁入 [LilaShift](../LilaShift/)。

部分历史文档和开源致谢沿用当时的源码文件名。可在下表找到对应的现行文件。

Historical documents and attribution records use the source filenames from their respective revisions. The links below open the current files.

| 历史文件名 / Historical filename | 现行文件 / Current file |
| --- | --- |
| `AuroraClassicPageHost.swift` | [LilaShiftClassicPageHost.swift](../GestaltX/LilaShiftClassicPageHost.swift) |
| `AuroraDesignSystem.swift` | [LilaShiftDesignSystem.swift](../GestaltX/LilaShiftDesignSystem.swift) |
| `AuroraDestination.swift` | [LilaShiftDestination.swift](../GestaltX/LilaShiftDestination.swift) |
| `AuroraDocumentIntake.swift` | [LilaShiftDocumentIntake.swift](../GestaltX/LilaShiftDocumentIntake.swift) |
| `AuroraFeatureRegistry.swift` | [LilaShiftFeatureRegistry.swift](../GestaltX/LilaShiftFeatureRegistry.swift) |
| `AuroraHomeView.swift` | [LilaShiftHomeView.swift](../GestaltX/LilaShiftHomeView.swift) |
| `AuroraIntegrationAdapters.swift` | [LilaShiftIntegrationAdapters.swift](../GestaltX/LilaShiftIntegrationAdapters.swift) |
| `AuroraProductNavigation.swift` | [LilaShiftProductNavigation.swift](../GestaltX/LilaShiftProductNavigation.swift) |
| `AuroraRootView.swift` | [LilaShiftRootView.swift](../GestaltX/LilaShiftRootView.swift) |
| `AuroraToolDirectory.swift` | [LilaShiftToolDirectory.swift](../GestaltX/LilaShiftToolDirectory.swift) |
| `CamloStudio.swift` | [LilaShiftWallpaperStudio.swift](../GestaltX/LilaShiftWallpaperStudio.swift) |
| `CamloStudioCreationView.swift` | [LilaShiftWallpaperStudioCreationView.swift](../GestaltX/LilaShiftWallpaperStudioCreationView.swift) |
| `CamloStudioLibraryView.swift` | [LilaShiftWallpaperStudioLibraryView.swift](../GestaltX/LilaShiftWallpaperStudioLibraryView.swift) |
| `CamloStudioView.swift` | [LilaShiftWallpaperStudioView.swift](../GestaltX/LilaShiftWallpaperStudioView.swift) |
| `CamloTendiesInspector.swift` | [LilaShiftWallpaperPackInspector.swift](../GestaltX/LilaShiftWallpaperPackInspector.swift) |
| `CamloVideoWallpaper.swift` | [LilaShiftVideoWallpaper.swift](../GestaltX/LilaShiftVideoWallpaper.swift) |
| `GestaltXApp.swift` | [LilaShiftApp.swift](../GestaltX/LilaShiftApp.swift) |
| `LilaImageService.swift` | [LilaShiftImageService.swift](../LilaShift/ImagePipeline/LilaShiftImageService.swift) |
| `LilaBrandUI.swift` | [LilaShiftBrandUI.swift](../LilaShift/LilaShiftBrandUI.swift) |
| `LilaIntelligence.swift` | [LilaShiftIntelligence.swift](../GestaltX/LilaShiftIntelligence.swift) |
| `LilaIntelligenceCore.swift` | [LilaShiftIntelligenceCore.swift](../LilaShift/LilaShiftIntelligenceCore.swift) |
| `LilaIntelligenceViews.swift` | [LilaShiftIntelligenceViews.swift](../LilaShift/LilaShiftIntelligenceViews.swift) |
| `LilaMotion.swift` | [LilaShiftMotion.swift](../GestaltX/LilaShiftMotion.swift) |
| `LilaPreferencesBackup.swift` | [LilaShiftPreferencesBackup.swift](../GestaltX/LilaShiftPreferencesBackup.swift) |
| `LilaPreferencesBackupView.swift` | [LilaShiftPreferencesBackupView.swift](../GestaltX/LilaShiftPreferencesBackupView.swift) |
| `LilaSystemEffects.swift` | [LilaShiftSystemEffects.swift](../GestaltX/LilaShiftSystemEffects.swift) |
| `LilaUnifiedStyles.swift` | [LilaShiftUnifiedStyles.swift](../LilaShift/LilaShiftUnifiedStyles.swift) |
| `W10AirCard.swift` | [LilaShiftCardPreview.swift](../GestaltX/LilaShiftCardPreview.swift) |
| `W10AirCardViews.swift` | [LilaShiftCardPreviewViews.swift](../GestaltX/LilaShiftCardPreviewViews.swift) |
| `AuroraNavigationUITests.swift` | [LilaShiftNavigationUITests.swift](../UITests/LilaShiftNavigationUITests.swift) |
| `AuroraDesignSystemTests.swift` | [LilaShiftDesignSystemTests.swift](../tests/LilaShiftDesignSystemTests.swift) |
| `CamloStudioTests.swift` | [LilaShiftWallpaperStudioTests.swift](../tests/LilaShiftWallpaperStudioTests.swift) |
| `LilaIntelligenceTests.swift` | [LilaShiftIntelligenceTests.swift](../tests/LilaShiftIntelligenceTests.swift) |
| `W10AirCardTests.swift` | [LilaShiftCardPreviewTests.swift](../tests/LilaShiftCardPreviewTests.swift) |

旧版回归检查直接读取 `GestaltX/AuroraClassicPageHost.swift`。此路径保留与现行文件相同的源码，应用目标只编译 `LilaShiftClassicPageHost.swift`。修改此文件时请同步兼容副本，工作区测试会检查两者内容一致。
