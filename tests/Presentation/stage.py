#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Make a simulator-only SwiftPM test library from production view sources.

Whole files and named declarations are copied byte-for-byte. Shared files
also contain unrelated implementations, so stage only the declarations this
suite needs. Missing or ambiguous boundaries are errors. No product target,
signing configuration, shipping test scheme or release gate is modified.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil

BASE = Path(__file__).resolve().parent
ROOT = BASE.parents[1]
APP = ROOT / "GestaltX"
TEST = ROOT / "tests"


def block(path, start, indent=""):
    """A top-level declaration or one complete member with an exact indent."""
    data = path.read_text(encoding="utf-8")
    hits = list(re.finditer("^" + re.escape(indent + start), data, flags=re.MULTILINE))
    if len(hits) != 1:
        raise ValueError(f"Need one {start} in {path.name}, found {len(hits)}")
    first = hits[0].start()
    head = data[first:].splitlines()[0]
    if "{" in head and head.rstrip().endswith("}"):
        return head + "\n"
    end = re.search(r"^" + re.escape(indent) + r"\}\s*$", data[first:], re.MULTILINE)
    if not end:
        raise ValueError(f"Missing end of {start} in {path}")
    return data[first:first + end.end()].rstrip() + "\n"


def stage(dest):
    dest.mkdir(parents=True, exist_ok=False)
    src = dest / "Sources/GestaltX"
    host = dest.parent / "Host"
    shutil.copytree(BASE / "Host", host, ignore=shutil.ignore_patterns("xcuserdata", "project.xcworkspace"))
    tests = host / "Tests"
    resources = src / "Resources"
    tests.mkdir(parents=True)
    resources.mkdir(parents=True)
    shutil.copy2(BASE / "Package.swift", dest)
    shutil.copy2(BASE / "Boundaries.swift", src)
    shutil.copy2(ROOT / "Shared/SharedFileRouting.swift", src)
    shutil.copy2(BASE / "JourneyContent.swift", src)
    # The system negotiates package languages against the application's
    # supported locales. Both hosts declare the real Aurora string catalog.
    for target in ("App", "JourneyApp"):
        shutil.copy2(APP / "Aurora.xcstrings", host / target)
    shutil.copy2(BASE / "PresentationTests.swift", tests)
    for package in ("NetworkHubCore", "SigningEngine"):
        shutil.copytree(ROOT / package, dest.parent / package,
                        ignore=shutil.ignore_patterns(".build", ".swiftpm"))
    for name in (
        "AboutView", "BrandSplashView", "WelcomeView", "ShareLilaShift",
        "CorePerformanceTrace", "DiagnosticDiscipline", "LoggingEngine",
        "AppDirectories", "AuroraDesignSystem", "AuroraDestination", "AuroraFeatureRegistry",
        "AuroraToolDirectory", "AuroraProductNavigation", "AuroraHomeView", "DeviceDiagnostics",
        "DeviceDiagnosticsViews", "SiriLLMView", "W1Registration", "LilaMotion", "LilaSystemEffects",
        "LiquidGlass", "LilaUnifiedStyles", "Localization", "W11AppearanceMode", "SearchDebouncer",
        "LilaPreferencesBackup", "LilaPreferencesBackupView", "TemporaryExport", "PreviewImageCache",
        "Signing/SigningFormInput", "LocationShared/RouteGeometry", "LocationShared/GPXCodec",
        "LocationShared/TargetLocation",
        "DVTPort/UI/RoutePlaybackEngine",
        "WallpaperLibrary", "WallpaperLibraryViews", "WallpaperLibraryPreviewQueue",
        "NetworkHub/NetworkHubDNSView", "NetworkHub/NetworkHubDiagnosticsView",
        "NetworkHub/NetworkHubImportView", "NetworkHub/NetworkHubManualNodeView",
        "NetworkHub/NetworkHubModel", "NetworkHub/NetworkHubNodesView",
        "NetworkHub/NetworkHubProtectionView", "NetworkHub/NetworkHubQuotaReminders",
        "NetworkHub/NetworkHubRequests", "NetworkHub/NetworkHubSubscriptionsView",
        "NetworkHub/NetworkHubTunnelView", "NetworkHub/NetworkHubVault", "NetworkHub/NetworkHubView",
        "OTA/OTAAnnouncements", "OTA/OTAClient", "OTA/OTADownloader", "OTA/OTAFeatureFlags",
        "OTA/OTAModels", "OTA/OTAResourceEngine", "OTA/OTASignature", "OTA/OTAStore",
        "OTA/OTAUpdateCenter", "OTA/OTAUpdatePrompt", "OTA/OTAUpdateView", "OTA/OTAVersion",
    ):
        shutil.copy2(APP / (name + ".swift"), src)

    for name in ("DeviceDiagnosticsTests", "NetworkHubPlatformTests", "LocationSharedCoreTests", "WallpaperLibraryTests",
                 "OTAUpdateCenterTests", "ShareLilaShiftTests"):
        shutil.copy2(TEST / (name + ".swift"), tests)
    # DVTLocationViewModel pulls the whole DVT engine, which this
    # presentation library does not stage; its GPX view-model tests
    # run in the real test target (validate job), not here.
    location_tests = tests / "LocationSharedCoreTests.swift"
    text = location_tests.read_text(encoding="utf-8")
    marker = "@MainActor\nfinal class DVTLocationViewModelGPXTests"
    if marker in text:
        location_tests.write_text(text[:text.index(marker)], encoding="utf-8")
    imports = "import Foundation\nimport SwiftUI\nimport UIKit\nimport CryptoKit\nimport ImageIO\nimport UniformTypeIdentifiers\n"
    def declaration(file, name):
        return block(APP / (file + ".swift"), name)
    def member(file, name):
        return block(APP / (file + ".swift"), name, "    ")
    def write(path, content):
        path.write_text(content, encoding="utf-8")

    # The wallpaper migration test uses the actual app-local settings store
    # and its verified JSON envelope, with a temporary test-owned directory.
    customization = (APP / "PersonalizationCenter.swift").read_text(encoding="utf-8")
    first = customization.index("    static let allToolCardIDs: [String] = [")
    last = customization.index("\n    ]", first) + len("\n    ]")
    write(src / "LegacyAppPreferences.swift", imports +
          declaration("GestaltDocument", "struct GestaltFailure: LocalizedError") +
          declaration("RestoreIntelligence", "enum HistoryJournalError:") +
          declaration("RestoreIntelligence", "struct HistoryEnvelope<") +
          declaration("RestoreIntelligence", "enum HistoryJournal {") +
          declaration("PersonalizationCenter", "enum CatalogSort:") +
          declaration("PersonalizationCenter", "struct PersonalizationSettings:") +
          declaration("PersonalizationCenter", "struct PersonalizationSettingsLoad:") +
          declaration("PersonalizationCenter", "extension Notification.Name {") +
          declaration("PersonalizationCenter", "struct PersonalizationSettingsStore:") +
          "extension PersonalizationCenter {\n" + customization[first:last] + "\n}\n")


    catalog = APP / "FeatureCatalog.swift"
    data = catalog.read_text(encoding="utf-8")
    pages = data[data.index("    static var pageItems:"):data.index("    private static func page(")]
    write(src / "CatalogPages.swift", imports +
          declaration("DashboardV3", "enum DashboardV3Destination:") +
          declaration("LilaIntelligence", "enum CapabilityRiskLevel:") +
          declaration("FeatureCatalog", "enum FeatureCatalogCategory:") +
          declaration("FeatureCatalog", "struct FeatureCatalogItem:") +
          "enum FeatureCatalog {\n" + pages + member("FeatureCatalog", "private static func page(") + "}\n")
    write(src / "Readings.swift", imports +
          declaration("LilaIntelligenceCore", "protocol DeviceIdentitySource:") +
          declaration("LilaIntelligenceCore", "struct SystemDeviceIdentitySource:") +
          declaration("AuroraIntegrationAdapters", "struct AuroraNetworkShortcutDelivery {"))
    write(src / "SharedLocalization.swift", imports +
          "enum GXEntitlementsReader { static func usableAppGroups() -> [String] { [] } }\n" +
          block(ROOT / "Shared/SharedAppGroups.swift", "enum SharedLocalization {"))
    root = (APP / "AuroraRootView.swift").read_text(encoding="utf-8")
    write(src / "CatalogLinks.swift", imports + root[root.index("struct AuroraCatalogRoute:"):])
    write(src / "PresentationHelpers.swift", imports +
          declaration("ContentView", "struct BrandMark:") +
          declaration("ContentView", "struct ShareSheet:") +
          declaration("AppAppearance", "enum AppAppearanceImageFormat:") +
          declaration("AppAppearance", "struct AppAppearanceValidatedImage:") +
          declaration("AppAppearance", "struct AppAppearanceCrop:") +
          declaration("CustomizationFiles", "struct CustomizationFailure:") +
          "enum CustomizationFiles {\n    static let maximumFile = 256 * 1024 * 1024\n" +
          "".join(member("CustomizationFiles", name) for name in (
              "static func digest(", "static func relative(", "static func checked(",
              "static func read(", "static func saveVerified<")) + "}\n" +
          "enum BackupEngine {\n" + "".join(member("BackupEngine", name) for name in (
        "static func sha256Hex(of", "static func sha256Digest(of", "static func sha256Hex(readChunk:",
        "private static func hex(")) + "}\n")

    # The simulator library has no signed App Group. Only the standalone,
    # in-memory envelope operations are exercised by NetworkHubPlatformTests.
    shared = ROOT / "Shared/SharedNetworkInbox.swift"
    shared_text = shared.read_text(encoding="utf-8")
    write(src / "ShareEnvelope.swift", shared_text[:shared_text.index("    static func publish(")] +
          "".join(block(shared, name, "    ") for name in (
              "static func seal(", "static func open(_ envelope:", "private static func deriveKey(",
              "private enum InboxError:")) + "}\n")

    test_header = "import Foundation\nimport Combine\nimport SwiftUI\nimport XCTest\n@testable import GestaltX\n"
    prefs = TEST / "BackupRestorePipelineTests.swift"
    p = prefs.read_text(encoding="utf-8")
    write(tests / "PreferenceTests.swift", test_header + "final class BackupRestorePipelineTests: XCTestCase {\n" +
          block(prefs, "private func tempDirectory(", "    ") + "}\n" + p[p.index("extension BackupRestorePipelineTests {"):])

    core = TEST / "AuroraDesignSystemTests.swift"
    suites = {
        core: ["testInterruptedLaunchNeverGrantsConsentOrLosesTheDecisionPage",
               "testSystemEffectPolicyKeepsNativeGlassForNormalConditions",
               "testSystemEffectPolicyHonorsThermalsPowerAndAccessibilityIndependently",
               "testRegistryIDsAreUnique", "testEveryCatalogPageIsRegistered", "testEveryDashboardDestinationIsRegistered",
               "testCategorySelectionKeepsIndependentTrailsForOneHundredRounds", "testHomeStatusRowsUseTheCanonicalDestinations",
               "testFourHomeTilesUseCanonicalRoutesAndRespectHiddenItems", "testDefaultQuickActionsResolve",
               "testIntegratedFeaturesAreHonestAboutStatus", "testCategoriesCoverTheFiveTabs",
               "testEveryRegistrationResolvesToExactlyOneVisibleDestination", "testAliasesFindOnlyCanonicalEntryAndMigrateUsageInOrder",
               "testHomeCoreCategoriesKeepFixedOrderAndResolve", "testHomeEntriesResolveOnceInTheFullDirectory",
               "testPinnedHomeEntriesDoNotRepeatOrLeaveEmptyHeadings",
               "testHomeLayoutResolvesAliasesAndSharesExactlyOneSlotPerFeature",
               "testEachHomeSectionKeepsItsRelativeOrderInOneDirectoryGroup",
               "testDirectoryDropsExhaustedGroupsAndRecoversTheActiveFilter",
               "testCustomOrderDistinguishesCategoryMovesFromFlatMovesAndReset",
               "testCatalogSearchMatchesCurrentAndLegacyTitlesAndKeepsOrderForTies",
               "testToolGroupsKeepFixedOrderWithoutEmptyCategories", "testCatalogOrderAndHiddenAliasesRespectCategories",
               "testToolDirectoryRetainsCustomOrderAndFillsInMissingItems", "testHiddenToolsRemainSearchableAndDoNotBreakGroupSelection",
               "testNestedNetworkDirectoryHasNoRecursiveHubOrCrossTabLinks",
               "testUserPurposeSearchNormalizesFullWidthAndMultipleTerms", "testIndexedSearchPreservesCanonicalAliasesAndCategory",
               "testSearchMatchesChineseEnglishAndInitials", "testRecentUseIsDeduplicatedCappedAndMostRecentFirst",
               "testFavoriteToggleRoundTrips", "testThemeModesRoundTripAndUnknownFallsBack", "testThemeSchemes",
               "testBrandHexParsing", "testCustomAccentOnlyAppliesInCustomMode", "testStatusVocabularyCoversTaskBookStates"],
        TEST / "DashboardV3NavigationTests.swift": [
            "testRapidAliasReentryReturnsToOneExistingPageAndSupportsBack",
            "testDelayedAndInvalidPathWritesCannotPopAnotherTabOrRedirect",
            "testNetworkShortcutReplayDoesNotOverrideALaterTabChoice",
            "testExplicitAllToolsResetsOnlyTheDirectory",
            "testEveryHomeAndToolLinkUsesItsCanonicalStackAndPopsOnce",
            "testOldDirectoryCallbacksCannotReopenOrPopAfterAllToolsReset",
            "testFiftyTabCyclesPreserveSelectionAndSeparateTheCatalogPaths"],
    }
    for path, cases in suites.items():
        data = path.read_text(encoding="utf-8")
        functions = []
        for case in cases:
            prefix = "func " + case + "("
            actor = "    @MainActor\n" if "    @MainActor\n    " + prefix in data else ""
            functions.append(actor + block(path, prefix, "    "))
        write(tests / path.name, test_header + f"final class {path.stem}: XCTestCase {{\n" + "".join(functions) + "}\n")

    # Standard .strings resources use the same translations as the product.
    import plistlib
    project = (ROOT / "GestaltX.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
    def setting(name):
        values = set(re.findall(r"^\s*" + name + r"\s*=\s*([^;]+);", project, re.MULTILINE))
        if len(values) != 1:
            raise ValueError(f"Expected a single {name}")
        return values.pop().strip('"')
    with (resources / "Version.plist").open("wb") as stream:
        plistlib.dump({"CFBundleDisplayName": setting("INFOPLIST_KEY_CFBundleDisplayName"),
                       "CFBundleShortVersionString": setting("MARKETING_VERSION"),
                       "CFBundleVersion": setting("CURRENT_PROJECT_VERSION"),
                       "MinimumOSVersion": setting("IPHONEOS_DEPLOYMENT_TARGET"),
                       "LilaReleaseType": setting("LILA_RELEASE_TYPE")}, stream)
    for license_file in sorted((APP / "Licenses").glob("*.txt")):
        shutil.copy2(license_file, resources)
    for table in ("Localizable", "Aurora", "W11Appearance", "NetworkHub"):
        strings = json.loads((APP / (table + ".xcstrings")).read_text(encoding="utf-8"))["strings"]
        for language in ("en", "zh-Hans", "zh-Hant"):
            folder = resources / (language + ".lproj")
            folder.mkdir(exist_ok=True)
            lines = []
            for key, entry in strings.items():
                localized = entry.get("localizations", {})
                unit = localized.get(language) or (localized.get("zh-Hant-TW") if language == "zh-Hant" else None) or {}
                value = unit.get("stringUnit", {}).get("value", key)
                lines.append(f'{json.dumps(key, ensure_ascii=False)} = {json.dumps(value, ensure_ascii=False)};')
            write(folder / (table + ".strings"), "\n".join(lines) + "\n")
    assets = resources / "Assets.xcassets"
    assets.mkdir()
    shutil.copy2(APP / "Assets.xcassets/Contents.json", assets)
    for name in ("AppMark.imageset", "LaunchBrandMark.imageset", "LaunchBrandBackground.colorset", "AccentColor.colorset"):
        shutil.copytree(APP / "Assets.xcassets" / name, assets / name)
    manifest = {str(path.relative_to(dest.parent)): hashlib.sha256(path.read_bytes()).hexdigest()
                for directory in (dest, host) for path in sorted(directory.rglob("*")) if path.is_file()}
    print(json.dumps(manifest, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("destination", type=Path)
    stage(parser.parse_args().destination)
