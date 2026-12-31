"""60000010 six-fix wiring checks.

The six fixes from the 27.3.1 device reports (core writes
working under a red "blocked" banner, every Facet grant dead
while core writes succeeded, a container row that read ✗ on
every device, a token liveness verdict that only read one of
the two in-process ledgers, and a container scan that dropped
unplaced inventory entries silently):

1. The BeautifyCenter detection-card banner follows the
   measured live-access verdict, not the build number alone.
2. The Facet shim's GrantPath tries the GX parent-grant route
   before its own fid/bookmark routes for the three hotd0g
   roots.
3. The availability evaluator gives hotd0g / container-lease
   entries the same measured exemption MobileGestalt entries
   get, via the Facet probe in the environment.
4. The detection card's container mark is the Facet probe's
   measured verdict; the always-false "mobile-container"
   entitlement-key search is gone.
5. FacetAccessTier's token liveness unions the Hotd0g and
   GXSandboxToken ledgers before anything may be called
   "rejected by the system".
6. FunContainers.scan builds the inventory (discover: true),
   counts unplaced apps, and names an unbuilt inventory
   database in its problem text.
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent


def read(rel: str) -> str:
    return (ROOT / rel).read_text(encoding="utf-8")


class SixFixWiringTests(unittest.TestCase):
    def test_fix1_banner_follows_measured_access(self):
        src = read("LilaShift/BeautifyCenter.swift")
        self.assertIn("static func coreWriteBanner(in environment: BeautifyEnvironment)",
                      src)
        self.assertIn("case .some(true): return .liveRouteWorks", src)
        self.assertIn("case .some(false): return .measuredBlocked", src)
        self.assertIn("case .none: return .unverified", src)
        # The view consumes the pure verdict; the old
        # build-number-only banner and its copy are gone.
        self.assertIn("BeautifyEvaluator.coreWriteBanner(in: probe.environment)", src)
        self.assertNotIn("当前系统已封堵核心写入机制（iOS 27.3 beta 2 起，beta 1 支持）", src)
        self.assertIn("新通道实测可用，核心写入正常", src)
        self.assertIn("核心写入通道未验证", src)

    def test_fix2_shim_grant_prefers_gx_route(self):
        shim = read("LilaShift/Facet/Access/Hotd0gShim.m")
        # Import path corrected after build #34: quoted imports resolve
        # relative to the importing file, and Hotd0gShim.m sits in
        # LilaShift/Facet/Access/, so the root-relative "Splork/..." form
        # used by LilaShift/-level files cannot resolve from here.
        self.assertIn('#import "../../Splork/GXHotd0gAccess.h"', shim)
        self.assertIn("GrantViaGXRoute", shim)
        self.assertIn("[GXHotd0gAccess acquirePath:path", shim)
        grant = shim.split("static NSDictionary *GrantPath")[1]
        grant = grant.split("NSDictionary *hd_grant_path")[0]
        # Line B per-root split (Hotd0gPathPolicy): the Library
        # branch now attempts the fid route BEFORE the GX route
        # (the 60000010 GX-first order survives only for the
        # Containers/Media branch), and the GX route is still
        # used for the root fallback.
        self.assertIn("isLibraryRoot", grant)
        self.assertLess(grant.index("hd_fid_grant(canonical)"),
                        grant.index("GrantViaGXRoute(canonical)"))
        non_library = grant.split("} else {", 1)[1]
        self.assertLess(non_library.index("GrantViaGXRoute(canonical)"),
                        non_library.index("hd_fid_grant(canonical)"))
        self.assertIn("GrantViaGXRoute(root)", grant)

    def test_fix3_evaluator_facet_exemption(self):
        src = read("LilaShift/BeautifyCenter.swift")
        self.assertIn("var facetAccessAvailable: Bool? = nil", src)
        # Each channel is released by its OWN route's measured
        # verdict (60000011): hotd0g by the Facet grant probe,
        # container-lease by the Data/Application listing.
        self.assertIn("case .hotd0g: routeMeasured = environment.facetAccessAvailable", src)
        self.assertIn("case .containerLease: routeMeasured = environment.containerAccessAvailable", src)
        self.assertIn("entry.channel == .containerLease", src)
        # Unmeasured channels get their own reason.
        self.assertIn("美化通道尚未实测", src)
        # The Facet probe is FacetToolHost's own grant probe,
        # and the container probe lists the root AppGlass opens.
        # The same target is captured before leaving the UI actor.
        captured = src.index("let probePath = FacetModuleModel.defaultProbePath")
        worker = src.index("let facetAccess = await Task.detached(priority: .utility)", captured)
        end = src.index("result.facetAccessAvailable = facetAccess", worker)
        self.assertIn("try Hotd0g.grant(probePath)", src[worker:end])
        self.assertIn("result.containerAccessAvailable = containerAccess", src[end:])
        self.assertIn('"/private/var/mobile/Containers/Data/Application"', src)
        self.assertIn("facetAccessAvailable: facetAccess", src)
        # The 60000010 false probe — listing the bare Containers
        # node no feature opens — must not come back.
        self.assertNotIn('"/private/var/mobile/Containers")', src)

    def test_fix4_container_mark_is_measured(self):
        src = read("LilaShift/BeautifyCenter.swift")
        self.assertNotIn("mobile-container", src)
        self.assertNotIn("MobileContainer", src)
        self.assertNotIn("containerEntitlement", src)
        # The container mark reads the container route's own
        # verdict (60000011), not the Facet grant verdict.
        self.assertIn("mark(probe.containerAccessAvailable)", src)
        self.assertIn("var containerAccessAvailable: Bool?", src)

    def test_fix5_token_liveness_merges_ledgers(self):
        tier = read("LilaShift/Facet/Core/FacetAccessTier.swift")
        self.assertIn("static func tokenLiveness(savedCount: Int,", tier)
        self.assertIn("hotd0gPaths.isEmpty && gxPaths.isEmpty", tier)
        self.assertIn("gxPaths: GXSandboxToken.activeTokenPaths", tier)
        self.assertIn("switch currentTokenLiveness", tier)
        # The single-ledger verdict must not come back.
        self.assertNotIn("if Hotd0g.activeTokenPaths.isEmpty {\n"
                         "                return LilaCopy.localized(\n"
                         "                    \"已保存的令牌已被系统拒绝", tier)

    def test_fix6_scan_counts_and_names_inventory_shortfalls(self):
        core = read("LilaShift/FunTools/FunToolsCore.swift")
        self.assertIn("launchApplicationInventory(true)", core)
        self.assertIn("static func tallyInventory", core)
        self.assertIn("var skippedNoContainer: Int = 0", core)
        self.assertIn("skippedNoContainer: tally.skippedNoContainer", core)
        self.assertIn("static func inventoryProblemNote", core)
        self.assertIn("应用清单数据库未建立", core)
        self.assertIn("个应用未能定位容器，已跳过", core)


if __name__ == "__main__":
    unittest.main()
