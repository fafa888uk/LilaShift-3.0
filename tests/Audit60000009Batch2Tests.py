#!/usr/bin/env python3
# 60000009 audit batch 2 (core / Facet / UI) wiring guards.
#
# Pins the audit fixes so a later refactor cannot silently undo
# them: the restored GestaltX 1.2.4 lease dispatch + token channel,
# the grant ancestor-shortcut removals, the file-level writability
# verdict, the single-lease commit, and the UI baseline
# restorations (glass material, backdrop, fake health switch).
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
GX = ROOT / "LilaShift"


def read(rel):
    return (GX / rel).read_text(encoding="utf-8")


class CoreDispatchTests(unittest.TestCase):
    def test_sandbox_token_channel_ported(self):
        self.assertTrue((GX / "Splork/GXSandboxToken.m").exists())
        self.assertTrue((GX / "Splork/GXSandboxToken.h").exists())
        token = read("Splork/GXSandboxToken.m")
        # Shared store with the Facet token UI (adaptation note).
        self.assertIn("Facet.sandboxTokens.v1", token)

    def test_acquire_path_four_way_dispatch(self):
        src = read("GXCustomizationAccess.m")
        self.assertIn("[GXSandboxToken hasTokenCoverageForPath:path]", src)
        self.assertIn("GXSandboxTokenLeaseHandle", src)
        self.assertIn("[GXMGTokenAccess handlesPath:path]", src)
        self.assertIn("GXAcquireViaWorseQuery(path)", src)
        self.assertIn("GXAccessRouteSelected()", src)

    def test_minus4_retry_restored(self):
        src = read("GXCustomizationAccess.m")
        self.assertIn("handle == -4 && root", src)

    def test_sentinel_release_is_noop(self):
        src = read("worse_query.m")
        self.assertIn("if (handle == GXSandboxTokenLeaseHandle) return;", src)

    def test_livecontainer_active_group_excluded(self):
        src = read("GXEntitlementsReader.m")
        self.assertIn("lcActiveGroup", src)
        self.assertGreaterEqual(src.count("isEqualToString:lcActiveGroup"), 3)

    def test_launch_consumes_gx_tokens(self):
        self.assertIn("GXSandboxToken.consumeSavedTokens()",
                      read("LilaShiftApp.swift"))
        self.assertIn('#import "Splork/GXSandboxToken.h"',
                      read("GestaltX-Bridging-Header.h"))


class CoreSwiftLeaseTests(unittest.TestCase):
    def test_commit_enforces_single_write_lease(self):
        src = read("GestaltDocument.swift")
        self.assertIn("withWriteLeaseSync", src)
        self.assertIn("func commitImpl", src)
        self.assertIn("expected.source == .device && leaseHoldCount == 0", src)

    def test_writability_verdict_is_file_level(self):
        src = read("GestaltManager.swift")
        self.assertIn("fileWritable", src)
        self.assertIn("O_RDWR | O_CLOEXEC | O_NOFOLLOW", src)

    def test_verdict_cache_invalidation_hook(self):
        src = read("GestaltManager.swift")
        self.assertIn("static func invalidateCachedAccessVerdicts()", src)
        hotd0g = read("Facet/Core/Hotd0g.swift")
        self.assertIn("DeviceAccessProvider.invalidateCachedAccessVerdicts()",
                      hotd0g)


class FacetGrantTests(unittest.TestCase):
    def test_unsandboxed_probe_not_token_coverable(self):
        src = read("Facet/Core/Hotd0g.swift")
        self.assertIn('open("/private/var/mobile", O_RDONLY | O_DIRECTORY)', src)
        self.assertNotIn('open("/private/var/mobile/Media", O_RDONLY | O_DIRECTORY)', src)

    def test_no_ancestor_shortcut_in_swift_grant(self):
        src = read("Facet/Core/Hotd0g.swift")
        self.assertNotIn("hasGrantedCoverage(for: target) { return }", src)
        self.assertNotIn("$0.hasPrefix(target + \"/\")", src)

    def test_no_ancestor_shortcut_in_shim(self):
        src = read("Facet/Access/Hotd0gShim.m")
        self.assertIn("if (!forced && IsGranted(canonical))", src)
        self.assertNotIn("IsGranted(canonical) || HasGrantedAncestor(canonical)", src)

    def test_calltone_rollback_includes_failing_file(self):
        for rel in ("Facet/Core/CallToneStore.swift",
                    "Facet/Core/CustomCallTone.swift"):
            src = read(rel)
            write_idx = src.index("try Hotd0g.write(file.path,")
            append_idx = src.index("written.append((file.path, file.data))")
            guard_idx = src.index("guard try Hotd0g.readOptional(file.path)")
            self.assertLess(write_idx, append_idx, rel)
            self.assertLess(append_idx, guard_idx, rel)

    def test_icon_layout_writes_are_verified(self):
        src = read("Facet/Core/IconThemeStore.swift")
        self.assertIn("Hotd0g.writeVerified(path, data, creating: true)", src)
        self.assertNotIn("O_CREAT | O_WRONLY | O_TRUNC", src)

    def test_cardstore_cache_targets_only_existing(self):
        src = read("Facet/Core/CardStore.swift")
        self.assertIn("if existed {\n                    cacheTargets.append", src)

    def test_badge_restore_verifies_before_dropping_snapshot(self):
        src = read("Facet/Core/BadgeStore.swift")
        self.assertIn("restored == snap.badges", src)
        verify_idx = src.index("restored == snap.badges")
        remove_idx = src.index("try? Hotd0g.remove(snapshotPath)", verify_idx)
        self.assertLess(verify_idx, remove_idx)

    def test_plist_snapshot_uses_hotd0g_channel(self):
        src = read("Facet/Core/PlistStore.swift")
        self.assertIn("try Hotd0g.writeCreating(path, data)", src)

    def test_springboard_load_uses_verified_reads(self):
        src = read("Facet/Core/SpringBoard.swift")
        self.assertIn("store.verifiedDictionary(for: domain)", src)

    def test_statusbar_hasbackup_counts_backup_only(self):
        src = read("Facet/Core/StatusBarStore.swift")
        self.assertNotIn("Hotd0g.fileExists(bakPath) || Hotd0g.fileExists(livePath)", src)

    def test_access_method_comes_from_tier(self):
        tier = read("Facet/Core/FacetAccessTier.swift")
        self.assertIn("var channelLabel", tier)
        for rel in ("Facet/Core/CardStore.swift",
                    "Facet/Core/StatusBarStore.swift",
                    "Facet/Core/PlistStore.swift"):
            self.assertNotIn('"令牌通道"', read(rel), rel)

    def test_token_button_only_for_token_tier(self):
        src = read("Facet/App/FacetModule.swift")
        self.assertIn("FacetAccessTier.current == .tokenRequired", src)
        self.assertIn("probeTool(path:", src)

    def test_per_tool_probe_paths_wired(self):
        host = read("LilaShiftClassicPageHost.swift")
        self.assertIn('probePath: "/private/var/mobile/Library/FrontBoard"', host)
        self.assertIn('probePath: "/private/var/mobile/Library/Passes"', host)

    def test_appglass_grant_failures_surface(self):
        src = read("Facet/AppGlass/AppGlassStore.swift")
        self.assertIn("grantFailures == entries.count", src)
        # QQ path no longer throws the one-size token error.
        self.assertNotIn("throw AppGlassError.tokenInvalid", src)


class AdLockSafetyTests(unittest.TestCase):
    def test_purge_never_chmods_symlinks(self):
        for rel in ("AdLockEngine.swift", "CacheCleanEngine.swift"):
            src = read(rel)
            self.assertIn("S_IFLNK", src, rel)

    def test_refusal_resolves_symlinks(self):
        src = read("AdLockEngine.swift")
        self.assertIn("resolvingSymlinksInPath", src)
        self.assertIn("/var/containers/Shared/SystemGroup", src)

    def test_lockfile_nofollow_and_content_readback(self):
        src = read("AdLockEngine.swift")
        self.assertIn("O_WRONLY | O_TRUNC | O_NOFOLLOW | O_CLOEXEC", src)
        self.assertIn("readBack == payload", src)

    def test_adlock_view_distinguishes_unreachable(self):
        src = read("AdLockView.swift")
        self.assertIn('L("Cannot open")', src)


class UIBaselineTests(unittest.TestCase):
    def test_glass_gradient_matches_58000050_baseline(self):
        # 定版基准是 58000050 真机验收外观，其出货代码（提交 d988c26，
        # CURRENT_PROJECT_VERSION = 58000050）中 NativeGlassPanel 的
        # else 分支是 glass→glassClear 预合成渐变（alpha 0.72/0.50），
        # 不是 ultraThinMaterial。60000009 审计 M1 依据 58000002 近似
        # 快照误判为 material 并「恢复」，属生产偏离，已按基准改回；
        # 本测试原名 test_glass_material_restored 钉的正是那次误恢复。
        src = read("NativeDesignTokens.swift")
        self.assertIn("alpha: 0.72", src)
        self.assertIn("alpha: 0.50", src)
        panel = src[src.index("private struct NativeGlassPanel"):]
        panel = panel[:panel.index("extension View")]
        self.assertIn("shape.fill(LinearGradient(", panel)
        self.assertIn("NativeDesign.glassClear", panel)
        self.assertNotIn(".ultraThinMaterial", panel)
        self.assertNotIn("compositingGroup()", panel)

    def test_backdrop_three_layers(self):
        src = read("NativeDesignTokens.swift")
        backdrop = src[src.index("struct NativeBackdrop"):src.index("private struct NativeGlassPanel")]
        self.assertNotIn("NativeDesign.shade", backdrop)
        self.assertNotIn("NativeDesign.sheen", backdrop)
        self.assertIn(".frame(height: 330)", backdrop)

    def test_health_background_sync_rolls_back(self):
        src = read("HealthCenterView.swift")
        self.assertIn("func setBackgroundSync(enabled: Bool) async -> Bool", src)
        self.assertIn("if enabled && !ok { backgroundSync = false }", src)

    def test_wallpaper_toggle_commits_immediately(self):
        src = read("WallpaperCatalogView.swift")
        self.assertIn(".onChange(of: model.sourceEnabled)", src)

    def test_home_experiment_note_removed(self):
        src = read("LilaShiftHomeView.swift")
        self.assertNotIn("实验性功能，效果因机型与系统版本而异", src)

    def test_system_adjust_summary_and_details_removed(self):
        src = read("SystemAdjust/SystemAdjust.swift")
        self.assertNotIn("PreferencePage.system.summary", src)
        self.assertNotIn("Text(item.detail)", src)


if __name__ == "__main__":
    unittest.main()
