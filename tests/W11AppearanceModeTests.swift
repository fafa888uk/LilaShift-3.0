// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import GestaltX

final class W11AppearanceModeTests: XCTestCase {
    func testAppAcceptsBothSystemAppearancesAndMapsEverySavedMode() {
        // A dark SwiftUI fixture passed even when the installed app forced
        // Light in its plist. Assert the actual XCTest host's configuration.
        let style = Bundle.main.object(forInfoDictionaryKey: "UIUserInterfaceStyle") as? String
        XCTAssertEqual(style ?? "Automatic", "Automatic")
        XCTAssertEqual(LilaThemeMode.appearanceChoices, [.system, .light, .dark])
        for legacy in LilaThemeMode.allCases {
            let choice = legacy.appearanceChoice
            XCTAssertTrue(LilaThemeMode.appearanceChoices.contains(choice))
            XCTAssertEqual(choice.preferredScheme, legacy.preferredScheme)
        }
    }

    func testAuroraAdoptsAnOlderExplicitThemeWithoutOverwritingItsOwn() throws {
        let key = "AuroraAppearanceMigration." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        LilaThemeMode.migratePreviousAppearance(in: defaults)
        XCTAssertNil(defaults.object(forKey: LilaThemeMode.storageKey))
        defaults.set("dark", forKey: W11AppearanceMode.storageKey)
        LilaThemeMode.migratePreviousAppearance(in: defaults)
        XCTAssertEqual(defaults.string(forKey: LilaThemeMode.storageKey), "dark")
        defaults.set("oled", forKey: LilaThemeMode.storageKey)
        LilaThemeMode.migratePreviousAppearance(in: defaults)
        XCTAssertEqual(defaults.string(forKey: LilaThemeMode.storageKey), "oled")
        XCTAssertEqual(defaults.string(forKey: W11AppearanceMode.storageKey), "dark")
    }

    func testDefaultKeepsExistingLightAppearance() {
        XCTAssertEqual(W11AppearanceMode.defaultMode, .light)
        XCTAssertEqual(W11AppearanceMode.stored("").preferredScheme, .light)
        XCTAssertEqual(W11AppearanceMode.stored("unknown-future-value").preferredScheme, .light)
    }

    func testExplicitModesResolveToSeparateSchemes() {
        XCTAssertEqual(W11AppearanceMode.stored("light").preferredScheme, .light)
        XCTAssertEqual(W11AppearanceMode.stored("dark").preferredScheme, .dark)
    }

    func testSystemModeClearsWindowOverride() {
        XCTAssertEqual(W11AppearanceMode.stored("system"), .system)
        XCTAssertNil(W11AppearanceMode.stored("system").preferredScheme)
    }

    func testStableStorageValuesRoundTrip() {
        XCTAssertEqual(Set(W11AppearanceMode.allCases.map(\.rawValue)), ["light", "dark", "system"])
        for mode in W11AppearanceMode.allCases {
            XCTAssertEqual(W11AppearanceMode.stored(mode.rawValue).id, mode)
        }
    }
}
