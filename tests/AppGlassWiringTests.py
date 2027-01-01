# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for App Liquid Glass (WeChat first).

The Swift engine tests live in tests/AppGlassTests.swift and need
Xcode; these checks run anywhere and pin the catalog facts, the
home/registry wiring, localization coverage and third-party
attribution so a merge cannot silently drop them.
"""
import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APPGLASS = ROOT / "GestaltX" / "Facet" / "AppGlass"


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class AppGlassWiringTests(unittest.TestCase):
    def test_engine_uses_verified_wechat_key_and_files(self):
        engine = (APPGLASS / "WeChatExptEngine.swift").read_text(encoding="utf-8")
        self.assertIn("clicfg_ios26_redesign_enabled", engine)
        self.assertIn("exptappkey.cache", engine)
        self.assertIn("exptappitem.cache", engine)
        self.assertIn("GPL-3.0", engine)

    def test_catalog_writable_first_then_catalog_only(self):
        catalog = (APPGLASS / "AppGlassCatalog.swift").read_text(encoding="utf-8")
        self.assertLess(catalog.index('id: "wechat"'), catalog.index('id: "qq"'))
        self.assertIn("com.tencent.xin", catalog)
        self.assertIn("qq_liquid_glass_enabled_<uin>", catalog)
        for bundle in ("com.sina.weibo", "com.taobao.taobao4iphone",
                       "com.xingin.discover", "tv.danmaku.bilianime",
                       "com.atebits.Tweetie2", "com.tencent.ww"):
            self.assertIn(bundle, catalog)

    def test_home_and_route_wiring(self):
        self.assertIn("page.appGlass", read("GestaltX/AuroraHomeView.swift"))
        self.assertIn("case appGlass", read("GestaltX/AuroraDestination.swift"))
        self.assertIn("AppGlassView()", read("GestaltX/AuroraClassicPageHost.swift"))
        self.assertIn('page(id: "page.appGlass"', read("GestaltX/FeatureCatalog.swift"))
        self.assertIn('"page.appGlass"', read("GestaltX/AuroraFeatureRegistry.swift"))

    def test_store_backs_up_locks_and_verifies(self):
        store = (APPGLASS / "AppGlassStore.swift").read_text(encoding="utf-8")
        self.assertIn("snapshotWeChatIfNeeded", store)
        self.assertIn("lockAfterEnable: Bool = true", store)
        self.assertIn("if lockAfterEnable", store)
        self.assertIn("verificationFailed", store)
        self.assertIn("Hotd0g.consumeSavedTokens()", store)

    def test_containers_grant_uses_fid_route_not_bookmark(self):
        # 57000012 device failure: granting Containers went through
        # the bookmark route and died with EPERM while Library fid
        # grants worked. All three hotd0g roots must use fid.
        shim = read("GestaltX/Facet/Access/Hotd0gShim.m")
        for root in ("/private/var/mobile/Library",
                     "/private/var/mobile/Containers",
                     "/private/var/mobile/Media"):
            self.assertIn(f'@"{root}"', shim)
        self.assertIn("hd_fid_grant(canonical)", shim)
        store = (APPGLASS / "AppGlassStore.swift").read_text(encoding="utf-8")
        self.assertIn("Hotd0g.grant(containersRoot)", store)

    def test_extra_writers_wired(self):
        writers = (APPGLASS / "AppGlassWriters.swift").read_text(encoding="utf-8")
        for needle in ("DeprecatedSystemTabV2", "TBUIKitConfig",
                       "dd.adaptive_layout.enabled", "dd_core_data.plist",
                       "ios_liquid_glass_enable", "ios_device_foldable_arr",
                       "AppGlassMMKV"):
            self.assertIn(needle, writers)
        catalog = (APPGLASS / "AppGlassCatalog.swift").read_text(encoding="utf-8")
        # 16 writable since 2026-12-28: Douyin closed as
        # .unavailable (41.6 glass is server-assigned; local
        # writes proven ineffective on multiple devices).
        self.assertEqual(catalog.count("support: .writable"), 16)
        self.assertEqual(catalog.count("support: .unavailable"), 1)
        store = (APPGLASS / "AppGlassStore.swift").read_text(encoding="utf-8")
        # QQ switch key is created for discovered UINs, not only
        # flipped when it already exists.
        self.assertIn("msgListSnapshotUin", store)
        self.assertIn("qq_liquid_glass_enabled_key_switch", store)
        view = (APPGLASS / "AppGlassView.swift").read_text(encoding="utf-8")
        for needle in ("setTaobaoEnabled", "setXHSEnabled", "setBilibiliEnabled",
                       "setWeiboEnabled", "setXEnabled", "setWeComEnabled",
                       "应用液态玻璃"):
            self.assertIn(needle, view)
        for needle in ("p_current_liquidGlass_tab_enable",
                       "WBAB2ServerValidVersionConfiguration",
                       "WWKLegacyUIKitAppearanceForceEnabled",
                       "GXAppGlassXPatchArchive"):
            self.assertIn(needle, writers)
        # Douyin is writable through its own AWEStorage writer
        # (60000015); the read-only probe remains as a diagnostic.
        self.assertIn("ttk_tabbar_liquid_glass_enabled", catalog)
        self.assertNotIn("support: .catalogOnly", catalog)
        douyin_writer = (APPGLASS / "AppGlassDouyin.swift").read_text(encoding="utf-8")
        self.assertIn("setDouyinEnabled", douyin_writer)
        self.assertIn("restoreDouyin", douyin_writer)
        self.assertIn("lg_lock_ins", douyin_writer)
        self.assertIn("com.aweme.AWEStorage.foundation", douyin_writer)

    def test_qq_accounts_and_write_path_regression(self):
        store = (APPGLASS / "AppGlassStore.swift").read_text(encoding="utf-8")
        qq = store.split("// MARK: - QQ", 1)[1].split("// MARK: - Douyin", 1)[0]
        # Trusted UIN sources only; hashes/directory names are not UINs.
        self.assertIn("(5...15).contains(uin.count)", qq)
        self.assertIn('"_mmkv.UnitedConfig.storage"', qq)
        self.assertIn("msgListSnapshotUin", qq)
        self.assertNotIn('container + "/Documents")', qq)
        # Masked label, never the hash tag, in the account rows.
        self.assertIn("账号 ····", qq)
        view = (APPGLASS / "AppGlassView.swift").read_text(encoding="utf-8")
        self.assertNotIn("Text(account.id)", view)
        # In-place cross-container write; no atomic temp-file write
        # into QQ's container, gray MMKV best-effort after pref.
        self.assertIn("Hotd0g.write(plist.path, data)", qq)
        self.assertNotIn("options: .atomic", qq)
        self.assertIn("try? setQQGray", qq)
        # QQ gray MMKV is v4-v7 append format, existing key only.
        self.assertIn("(4...7).contains(version)", qq)
        self.assertIn("existing.count == 1", qq)
        # Unlock the prefs plist before writing (immutable flag
        # made open fail with EPERM), grant container + prefs
        # dir explicitly, semantic read-back instead of byte
        # equality (cfprefsd normalisation), restore lock state.
        self.assertIn("Hotd0g.setLocked(plist.path, false)", qq)
        self.assertIn("Hotd0g.grant(target)", qq)
        self.assertIn("qqPlistMatches(readBack", qq)
        self.assertIn("restoreLock()", qq)
        # Backup failure is its own error; write failures carry
        # the real stage and underlying detail instead of a
        # generic container/token guess.
        self.assertIn("AppGlassError.backupFailed", qq)
        self.assertIn("AppGlassError.writeStageFailed", qq)
        # 60000009 (F-10): QQ failures route through the tiered
        # accessError instead of the one-size tokenInvalid.
        self.assertNotIn("AppGlassError.tokenInvalid", qq)
        self.assertIn("accessError(underlying:", qq)
        self.assertIn("isPermissionDeniedText", qq)
        self.assertIn("operation not permitted", qq)
        self.assertIn("无法写入", store)

    def test_qq_disable_restores_recorded_originals(self):
        # 2026-12-30: QQ disable must restore the recorded
        # originals, never invent values — the Stage Manager
        # disease in the QQ writer. ZBQQStore's MMKV targets
        # come from the pure decision method reading the
        # OriginalSettings present/value fields; the old
        # unconditional 0 write is gone.
        zbqq = (APPGLASS / "Upstream" / "ZBQQStore.m").read_text(encoding="utf-8")
        self.assertIn("qqTargetValueForEnabled:enabled original:recordedOrig", zbqq)
        self.assertIn('presentFlag:@"mmkvPresent" valueKey:@"mmkvValue"', zbqq)
        self.assertIn('presentFlag:@"stylePresent" valueKey:@"styleValue"', zbqq)
        self.assertIn("QQTargetMatches(chk[kQQKeySwitch], grayTarget)", zbqq)
        self.assertIn("QQTargetMatches(chk[kQQStyleSwitch], styleTarget)", zbqq)
        self.assertNotIn("uint8_t val = enabled ? 1 : 0", zbqq)
        self.assertNotIn("[NSData dataWithBytes:&val length:1]", zbqq)
        zbqq_h = (APPGLASS / "Upstream" / "ZBQQStore.h").read_text(encoding="utf-8")
        self.assertIn("qqTargetValueForEnabled", zbqq_h)
        # Legacy fallback: disable with a state.plist snapshot
        # writes back through qqBackupRestorePlan instead of
        # forcing false on every account.
        store = (APPGLASS / "AppGlassStore.swift").read_text(encoding="utf-8")
        legacy = store.split("private static func setQQEnabledLegacy", 1)[1]
        legacy = legacy.split("private static func setQQGray", 1)[0]
        self.assertIn("qqBackupRestorePlan(record: record)", legacy)
        self.assertIn("restoredFromSnapshot", legacy)
        # QQ card states its effect conditions instead of
        # promising the glass always applies.
        view = (APPGLASS / "AppGlassView.swift").read_text(encoding="utf-8")
        self.assertIn("非 SE 机型", view)
        self.assertIn("基于 QQ 9.3.95 验证", view)

    def test_unified_container_resolution(self):
        store = (APPGLASS / "AppGlassStore.swift").read_text(encoding="utf-8")
        # One channel: per-container grant, metadata, marker score,
        # unique winner, cached result shared by check and enable.
        for needle in ("try Hotd0g.grant(container)", "markerScore",
                       "best.count == 1", "containerCache",
                       "installedBundleIDs", "DuoAdaptationEngine.loadApps",
                       "notInstalled", "containerNotGenerated",
                       "prod_data"):
            self.assertIn(needle, store, needle)
        # 60000009 (F-09): per-container grant failures are
        # counted, not swallowed — an all-grants-failed scan is
        # an access failure, never "not installed".
        self.assertIn("grantFailures == entries.count", store)
        # Bilibili no longer requires both files (AND rule removed).
        self.assertNotIn("isMarkerContainer", store)
        tweaks = (ROOT / "GestaltX/SystemTweaksView.swift").read_text(encoding="utf-8")
        for needle in ("com.apple.thermalmonitord", "disabled.plist",
                       "MobileAssetAssetAudience", "tvOS18DeveloperSeed",
                       "MobileAssetSUAllowOSVersionChange"):
            self.assertIn(needle, tweaks, needle)
        self.assertEqual(tweaks.count("MobileAssetServerURL-"), 4)

    def test_localization_covers_new_strings(self):
        strings = json.loads(read("GestaltX/Localizable.xcstrings"))["strings"]
        keys = set()
        for path in APPGLASS.glob("*.swift"):
            keys.update(re.findall(r'\bL\("((?:[^"\\]|\\.)*)"\)',
                                   path.read_text(encoding="utf-8")))
        self.assertTrue(keys)
        for key in keys:
            self.assertIn(key, strings, key)
            loc = strings[key]["localizations"]
            self.assertIn("zh-Hans", loc, key)
            self.assertTrue(any(k.startswith("zh-Hant") for k in loc), key)
            self.assertIn("en", loc, key)

    def test_honesty_pass_state_unknown_and_wording(self):
        # 60000026 honesty pass: a read failure is never
        # rendered as "off", a read-back configuration value
        # is never worded as a verified interface effect, and
        # batch skips are counted separately from failures.
        store = (APPGLASS / "AppGlassStore.swift").read_text(encoding="utf-8")
        self.assertIn("stateKnown", store)
        douyin = (APPGLASS / "AppGlassDouyin.swift").read_text(encoding="utf-8")
        # The old master-key-only status misjudged mixed and
        # unreadable stores as on/off; it must stay gone.
        self.assertNotIn("census.masterOn == true", douyin)
        self.assertIn("aggregatedState", douyin)
        self.assertIn("douyinRocksDBScan", douyin)
        rocks = (APPGLASS / "AppGlassDouyinRocksDB.swift").read_text(encoding="utf-8")
        self.assertIn("static func aggregatedState", rocks)
        self.assertIn("douyinRocksDBScan", rocks)
        new_stores = (APPGLASS / "AppGlassNewStores.swift").read_text(encoding="utf-8")
        self.assertIn("未判定为关闭", new_stores)
        batch = (APPGLASS / "AppGlassBatch.swift").read_text(encoding="utf-8")
        self.assertIn("skipped", batch)
        self.assertIn("AppGlassStatusPresentation", batch)
        view = (APPGLASS / "AppGlassView.swift").read_text(encoding="utf-8")
        self.assertNotIn("Liquid Glass is on", view)
        self.assertIn("AppGlassStatusPresentation.badgeText", view)
        catalog = (APPGLASS / "AppGlassCatalog.swift").read_text(encoding="utf-8")
        self.assertIn("rocksdb", catalog)

    def test_wecom_writer_is_append_only_codec(self):
        writers = (APPGLASS / "AppGlassWriters.swift").read_text(encoding="utf-8")
        # The byte work lives in a pure, unit-tested codec; the
        # store path only resolves the container and routes
        # through it (snapshot -> append -> verified write ->
        # read-back status).
        self.assertIn("enum AppGlassWeComKV", writers)
        self.assertIn("static func parse(data: Data, meta: Data)", writers)
        self.assertIn("static func appending(data: Data, meta: Data", writers)
        self.assertIn("try AppGlassWeComKV.parse(data: data, meta: meta)", writers)
        self.assertIn("try AppGlassWeComKV.appending(", writers)
        # Append-only discipline: WeCom restore must never roll
        # the whole file back to the pre-write snapshot (that
        # would clobber entries WeCom appended afterwards); it
        # appends the off value like every other store.
        self.assertNotIn('restoreSnapshot(appID: "wecom"', writers)
        restore = writers.split("static func restoreWeCom()", 1)[1]
        self.assertIn("setWeComEnabled(false)", restore)

    def test_jd_store_visible_copy_names_no_upstream_project(self):
        # ZBJDStore's GLText literals land in the result dict's
        # message field, which AppGlassNewStores rethrows as
        # AppGlassError.underlying and AppGlassView shows verbatim
        # in its failure alert — so no upstream project name may
        # appear in any of them. The grant-failure copy keeps its
        # meaning with the neutral channel wording.
        jd = (APPGLASS / "Upstream" / "ZBJDStore.m").read_text(encoding="utf-8")
        literals = re.findall(r'GLText\(@"((?:[^"\\]|\\.)*)"\)', jd)
        self.assertTrue(literals)
        for literal in literals:
            self.assertNotIn("hotd0g", literal)
        self.assertIn("未取得京东文件访问权限。请检查连接设置里的 App Groups 或设备文件访问通道。", jd)

    def test_third_party_notices_credit_sources(self):
        for path in ("THIRD_PARTY_NOTICES.md",
                     "GestaltX/Licenses/ThirdPartyNotices.txt"):
            text = read(path)
            for url in ("https://github.com/huami1314/WCLab",
                        "https://github.com/zhosix/LiquidGlassHelper",
                        "https://github.com/VincentGan260/GlassForSlabs"):
                self.assertIn(url, text, path)


if __name__ == "__main__":
    unittest.main()
