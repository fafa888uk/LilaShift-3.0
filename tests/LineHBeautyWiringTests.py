# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the line-H beauty/theme batch
(MASTER-GAP line H: S-02, S-04/S-05, Facet batch PNG import,
S-22, S-23, S-33, S-34, S-35, S-36, video wallpaper batch,
Clear Collections, backup card thumbnails).

Pins the safety invariants a merge must not silently drop:
per-icon live-icon skip switches, dual-layer theme sorting,
snapshot-before-write / readback / restore triples on every new
write set, and first-screen placement of the installed-wallpaper
gallery.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class LineHIconSkipTests(unittest.TestCase):
    def test_s02_clock_calendar_individually_skippable(self):
        repo = read("GestaltX/SamaeBeauty/SamaeIconThemeRepo.swift")
        self.assertIn("skipClockDefaultsKey", repo)
        self.assertIn("skipCalendarDefaultsKey", repo)
        self.assertIn("excludedBundleIDs(skipClock: Bool, skipCalendar: Bool)", repo)
        self.assertIn('"com.apple.mobiletimer"', repo)
        self.assertIn('"com.apple.mobilecal"', repo)
        # The apply plan must honour the persisted switches, not a
        # hard-coded exclusion set.
        self.assertIn("currentExcludedBundleIDs", repo)
        views = read("GestaltX/SamaeBeauty/SamaeBeautyViews.swift")
        self.assertIn("samae-icon-repo.skip-clock", views)
        self.assertIn("samae-icon-repo.skip-calendar", views)


class LineHDualLayerImportTests(unittest.TestCase):
    def test_s04_s05_dialer_dual_layer_and_folder(self):
        skin = read("GestaltX/DialerSkin.swift")
        self.assertIn("classifyDualLayer", skin)
        self.assertIn("func dualLayerTheme(fromZipAt", skin)
        self.assertIn("func dualLayerTheme(fromFolder", skin)
        self.assertIn("func importTheme(fromFolder", skin)
        # Single-appearance import keeps its original entry point.
        self.assertIn("static func importTheme(from zipURL: URL, dark: Bool)", skin)
        views = read("GestaltX/LowPortViews.swift")
        self.assertIn("adoptDualLayer", views)
        self.assertIn("importingFolder", views)
        self.assertIn("dualLayerTheme(fromFolder: url)", views)

    def test_s04_passcode_dual_layer(self):
        store = read("GestaltX/SamaeBeauty/SamaePasscodeThemeStore.swift")
        self.assertIn("classifyDualLayer", store)
        self.assertIn("func dualLayerDigits(fromFolder", store)
        self.assertIn("func applyDualLayer(", store)
        views = read("GestaltX/SamaeBeauty/SamaeBeautyViews.swift")
        self.assertIn("samae-passcode.folder-import", views)
        self.assertIn("dualLayerDigits(fromFolder: url)", views)


class LineHBatchIconImportTests(unittest.TestCase):
    def test_facet_batch_png_folder_import(self):
        batch = read("GestaltX/Facet/App/IconBatchImport.swift")
        self.assertIn("enum IconBatchImport", batch)
        # Reuses the repository parse/plan/apply pipeline: the
        # write set stays the existing icon writer's, with its
        # in-place layout backup and restore-all.
        self.assertIn("SamaeIconThemeRepo.icons(fromFolder:", batch)
        self.assertIn("SamaeIconThemeRepo.plan", batch)
        self.assertIn("SamaeIconThemeRepo.applyTheme", batch)
        self.assertIn("IconBatchImportSection", batch)
        tool = read("GestaltX/Facet/App/IconThemeTool.swift")
        self.assertIn("IconBatchImportSection()", tool)


class LineHControlCenterTests(unittest.TestCase):
    def test_s22_layout_editor_triple_and_registration(self):
        store = read("GestaltX/ControlCenterLayout.swift")
        self.assertIn("ControlsIconState.plist", store)
        self.assertIn("ModuleConfiguration.plist", store)
        # Snapshot-before-write, change detection, read-back
        # verification and restore are all in the store.
        for marker in ("func commit(", "ControlCenterLayoutError.changed",
                       "func writeVerified(", "func restore(_ file:",
                       "func reorderedLayout(", "func applyingModules(",
                       "static let presets"):
            self.assertIn(marker, store)
        view = read("GestaltX/ControlCenterLayoutView.swift")
        self.assertIn("onMove", view)
        self.assertIn("applyLayout", view)
        # Four-step page registration.
        self.assertIn('page(id: "page.controlCenterLayout"',
                      read("GestaltX/FeatureCatalog.swift"))
        self.assertIn("case controlCenterLayout",
                      read("GestaltX/AuroraDestination.swift"))
        host = read("GestaltX/AuroraClassicPageHost.swift")
        self.assertIn("case .controlCenterLayout:", host)
        self.assertIn("ControlCenterLayoutView()", host)
        self.assertIn('"page.controlCenterLayout"',
                      read("GestaltX/AuroraToolDirectory.swift"))
        self.assertIn('"page.controlCenterLayout"',
                      read("GestaltX/BeautifyCenter.swift"))


class LineHWebClipPostProcessTests(unittest.TestCase):
    def test_s23_shortcut_banner_and_app_clip(self):
        src = read("GestaltX/Facet/App/WebClipPostProcess.swift")
        self.assertIn('"ShortcutIdentifier"', src)
        self.assertIn('"IsAppClip"', src)
        self.assertIn("transformedInfoPlist", src)
        # Backup before rewrite + restore path present.
        self.assertIn("func restore(clipID:", src)
        self.assertIn("backupURL", src)
        tool = read("GestaltX/Facet/App/IconThemeTool.swift")
        self.assertIn("WebClipPostProcessSection()", tool)


class LineHSubjectCutoutTests(unittest.TestCase):
    def test_s33_vision_subject_cutout(self):
        svc = read("GestaltX/SubjectCutoutService.swift")
        self.assertIn("VNGenerateForegroundInstanceMaskRequest", svc)
        self.assertIn("generateScaledMaskForImage", svc)
        self.assertIn("CIBlendWithMask", svc)
        self.assertIn("aspectFillCrop", svc)
        view = read("GestaltX/W9WallpaperStudioView.swift")
        self.assertIn("cutoutForeground", view)
        self.assertIn("SubjectCutoutService.extractForegroundSubject", view)


class LineHCloudChannelsTests(unittest.TestCase):
    def test_s34_four_channels_and_custom_feed(self):
        src = read("GestaltX/WallpaperCatalogIncrement.swift")
        self.assertIn("enum WallpaperChannel", src)
        for slug in ("Kianuni/Camlo", "CAPlayground/wallpapers",
                     "SerStars/nugget-wallpapers"):
            self.assertIn(slug, src)
        for path in ("wallpapers/catalog.json", "wallpapers.json",
                     "wallpapers-custom.json", "wallpapers-apple.json"):
            self.assertIn(path, src)
        self.assertIn("decodeIndex", src)
        self.assertIn("fetchAndValidatePack", src)
        view = read("GestaltX/WallpaperCatalogView.swift")
        self.assertIn("channelsCard", view)
        self.assertIn("loadChannel", view)


class LineHInstalledGalleryTests(unittest.TestCase):
    def test_s35_gallery_assets_and_first_screen_entry(self):
        inv = read("GestaltX/WallpaperCatalogIncrement.swift")
        self.assertIn("portrait-layer_background.heic", inv.lower())
        self.assertIn("-lock.atx", inv)
        self.assertIn("-home.atx", inv)
        self.assertIn("static func assets(in folder:", inv)
        self.assertIn("static func assetData(", inv)
        view = read("GestaltX/InstalledWallpaperGalleryView.swift")
        self.assertIn("PHPhotoLibrary", view)
        self.assertIn("ShareLink", view)
        # Final-form placement (2027-01-02, decision A-乙): the
        # beautify wallpaper group no longer re-lists the
        # studio directory — it is a single row that jumps to
        # the Create tab, where the gallery and the studio
        # live. The gallery entry itself is gone from the
        # beautify catalog.
        beauty = read("GestaltX/BeautifyCenter.swift")
        group = beauty.split('BeautifyGroup(id: "wallpaper"')[1].split("])", 1)[0]
        self.assertEqual(group.count("BeautifyEntry(id:"), 1)
        self.assertIn("opensCategory: .studio", group)
        self.assertNotIn("beauty.installedWallpaperGallery", beauty)
        self.assertIn('page(id: "page.installedWallpapers"',
                      read("GestaltX/FeatureCatalog.swift"))
        self.assertIn("case installedWallpapers",
                      read("GestaltX/AuroraDestination.swift"))
        self.assertIn("InstalledWallpaperGalleryView()",
                      read("GestaltX/AuroraClassicPageHost.swift"))


class LineHPosterDataBackupTests(unittest.TestCase):
    def test_s36_whole_store_backup_restore(self):
        src = read("GestaltX/PosterBoardDataBackup.swift")
        self.assertIn("PRBPosterExtensionDataStore", src)
        self.assertIn("struct Manifest", src)
        self.assertIn("sha256", src)
        self.assertIn("static func verify(store:", src)
        # Restore makes a safety backup first.
        restore = src.split("static func restore(backupName:")[1]
        self.assertLess(restore.index("backup(container:"),
                        restore.index("unzipItem"))
        view = read("GestaltX/PosterBoardView.swift")
        self.assertIn("backupData()", view)
        self.assertIn("restoreData(", view)


class LineHVideoAndCollectionsTests(unittest.TestCase):
    def test_video_batch_five_and_duration_switch(self):
        store = read("GestaltX/PosterBoardStore.swift")
        self.assertIn("extendedMaxVideoSeconds = 60.0", store)
        self.assertIn("maximumBatchVideos = 5", store)
        self.assertIn("static func importVideos(", store)
        self.assertIn("ignoreLimit: Bool = false", store)
        view = read("GestaltX/PosterBoardView.swift")
        self.assertIn("maxSelectionCount: PosterBoardStore.maximumBatchVideos", view)
        self.assertIn("ignoreVideoLimit", view)

    def test_clear_collections(self):
        store = read("GestaltX/PosterBoardStore.swift")
        self.assertIn("static func clearCollections() -> Bool", store)
        self.assertIn("IPSettingsUtilities", store)
        self.assertIn("setLanguage:", store)
        view = read("GestaltX/PosterBoardView.swift")
        self.assertIn("pendingClearCollections", view)
        self.assertIn("PosterBoardStore.clearCollections()", view)


class LineHBackupThumbnailTests(unittest.TestCase):
    def test_backup_card_thumbnail_and_full_preview(self):
        store = read("GestaltX/Facet/Core/CardStore.swift")
        self.assertIn("func backupFullArtwork(for entry: BackupEntry)", store)
        view = read("GestaltX/Facet/App/FacetBackupsView.swift")
        self.assertIn("backupThumbnailImage(for: entry)", view)
        self.assertIn("BackupArtworkPreview", view)
        self.assertIn("loadBackupFullArtwork", view)
        model = read("GestaltX/Facet/App/FacetModule.swift")
        self.assertIn("func loadBackupFullArtwork(for entry: BackupEntry)", model)


if __name__ == "__main__":
    unittest.main()
