// SPDX-License-Identifier: GPL-3.0-only
// Dark-mode token contrast tests (audit §7.6 item 7, DVT 5.1.0).
//
// Every body-text token must reach WCAG AA 4.5:1 against the
// page and card backgrounds in both variants — except the two
// cases this file pins instead of grading, both pre-existing
// and frozen by the light-value rule (see the comments there):
// the light status colours (system green/orange/red were never
// AA on a light card) and the light lavenderBlue icon tint
// (3.74:1 on the light page; icon tint, not body text).
//
// Colours are resolved with `resolvedColor(with:)` exactly as
// the W11 token tests do. The page bases are the documented
// GlassBackground bases (light #F6F3FF, dark #1A1429); the card
// base is the resolved `lilaOpaqueSurface` per trait (light
// white, dark #1C1C21). Glass is translucent, so these are
// colour-value contrasts, not measured pixel contrasts — the
// screenshot is the final check.
import SwiftUI
import UIKit
import XCTest
@testable import GestaltX

final class DVTDarkContrastTests: XCTestCase {
    // MARK: - WCAG helpers

    private func components(of color: Color, style: UIUserInterfaceStyle) -> (red: CGFloat, green: CGFloat, blue: CGFloat) {
        let resolved = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        XCTAssertTrue(
            resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha),
            "Token must resolve to an RGB colour")
        return (red, green, blue)
    }

    private func relativeLuminance(red: CGFloat, green: CGFloat, blue: CGFloat) -> CGFloat {
        func linear(_ c: CGFloat) -> CGFloat {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    private func contrastRatio(
        _ foreground: (red: CGFloat, green: CGFloat, blue: CGFloat),
        _ background: (red: CGFloat, green: CGFloat, blue: CGFloat)
    ) -> CGFloat {
        let light = max(relativeLuminance(red: foreground.red, green: foreground.green, blue: foreground.blue),
                        relativeLuminance(red: background.red, green: background.green, blue: background.blue))
        let dark = min(relativeLuminance(red: foreground.red, green: foreground.green, blue: foreground.blue),
                       relativeLuminance(red: background.red, green: background.green, blue: background.blue))
        return (light + 0.05) / (dark + 0.05)
    }

    private func pageBackground(style: UIUserInterfaceStyle) -> (red: CGFloat, green: CGFloat, blue: CGFloat) {
        // Documented GlassBackground bases (LiquidGlass.swift):
        // light #F6F3FF, dark #1A1429.
        style == .dark ? (0.10, 0.08, 0.16) : (0.96, 0.95, 1.0)
    }

    private func cardBackground(style: UIUserInterfaceStyle) -> (red: CGFloat, green: CGFloat, blue: CGFloat) {
        components(of: .lilaOpaqueSurface, style: style)
    }

    private func assertBodyTextAA(
        _ token: Color, name: String, style: UIUserInterfaceStyle, file: StaticString = #filePath, line: UInt = #line
    ) {
        let foreground = components(of: token, style: style)
        let page = contrastRatio(foreground, pageBackground(style: style))
        let card = contrastRatio(foreground, cardBackground(style: style))
        XCTAssertGreaterThanOrEqual(page, 4.5, "\(name) must reach 4.5:1 on the page in \(style == .dark ? "dark" : "light") mode (got \(page))", file: file, line: line)
        XCTAssertGreaterThanOrEqual(card, 4.5, "\(name) must reach 4.5:1 on a card in \(style == .dark ? "dark" : "light") mode (got \(card))", file: file, line: line)
    }

    // MARK: - Body-text tokens: AA in both variants

    func testGestaltAccentMeetsAAInBothModes() {
        // Light #874FDB (fix11: W11 #8652DC darkened by one
        // green step, 0.32 -> 0.31 — the frozen value measured
        // 4.4785:1 on the real page, not the 4.51:1 claimed):
        // 4.56:1 page / 5.03:1 card.
        // Dark #9B6BF0: 4.89:1 page / 4.65:1 card.
        assertBodyTextAA(.gestaltAccent, name: "gestaltAccent", style: .light)
        assertBodyTextAA(.gestaltAccent, name: "gestaltAccent", style: .dark)
    }

    func testLavenderDeepMeetsAAInBothModes() {
        // Light #643ACB: 6.37:1 page / 6.98:1 card (frozen).
        // Dark #8A6CFF: 4.82:1 page / 4.58:1 card.
        assertBodyTextAA(.lavenderDeep, name: "lavenderDeep", style: .light)
        assertBodyTextAA(.lavenderDeep, name: "lavenderDeep", style: .dark)
    }

    // MARK: - Status tokens: AA in dark, frozen (not AA) in light

    func testStatusTokensMeetAAInDarkMode() {
        // Dark: success #4ADE80 10.25:1, warning #FBBF24 10.70:1,
        // danger #F87171 6.46:1 on the dark page.
        assertBodyTextAA(GlassTokens.successColor, name: "successColor", style: .dark)
        assertBodyTextAA(GlassTokens.warningColor, name: "warningColor", style: .dark)
        assertBodyTextAA(GlassTokens.dangerColor, name: "dangerColor", style: .dark)
    }

    func testStatusTokensLightVariantsStayFrozenSystemColours() {
        // Light status colours are the system colours and were
        // never AA on a light card (green 2.03:1, orange 2.01:1,
        // red 3.24:1 on the light page). The light-value freeze
        // rule forbids re-grading them here, so this test pins
        // the frozen values instead of asserting 4.5:1. If the
        // light values ever change, that is a deliberate
        // re-grade, not a silent drift — update this test then.
        XCTAssertEqual(
            components(of: GlassTokens.successColor, style: .light).red,
            components(of: Color(UIColor.systemGreen), style: .light).red, accuracy: 0.01)
        XCTAssertEqual(
            components(of: GlassTokens.warningColor, style: .light).green,
            components(of: Color(UIColor.systemOrange), style: .light).green, accuracy: 0.01)
        XCTAssertEqual(
            components(of: GlassTokens.dangerColor, style: .light).red,
            components(of: Color(UIColor.systemRed), style: .light).red, accuracy: 0.01)
    }

    // MARK: - Lavender blue (icon tint, not body text)

    func testLavenderBlueMeetsAAInDarkModeAndStaysFrozenInLightMode() {
        // Dark #8B8CF5: 6.09:1 page / 5.79:1 card.
        assertBodyTextAA(.lavenderBlue, name: "lavenderBlue", style: .dark)
        // Light #7370E0 is an icon/category tint, not body text:
        // 3.74:1 on the light page, 4.10:1 on a light card. It
        // clears the 3:1 large-text/icon bar and its light value
        // is frozen, so pin it rather than asserting 4.5:1.
        let light = components(of: .lavenderBlue, style: .light)
        XCTAssertEqual(light.red, 0.45, accuracy: 0.01)
        XCTAssertEqual(light.green, 0.42, accuracy: 0.01)
        XCTAssertEqual(light.blue, 0.88, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(contrastRatio(light, pageBackground(style: .light)), 3.0)
        XCTAssertGreaterThanOrEqual(contrastRatio(light, cardBackground(style: .light)), 3.0)
    }

    // MARK: - Button text and hero-card step (large-text / separation bars)

    func testWhiteButtonTextMeetsLargeTextBarOnDarkAccent() {
        // White button text on the dark accent #9B6BF0 is 3.65:1
        // and on the dark gradient end #8A6CFF is 3.70:1. Button
        // labels are semibold headline text, so the 3:1
        // large-text bar applies, not the 4.5:1 body-text bar.
        let white = (red: CGFloat(1.0), green: CGFloat(1.0), blue: CGFloat(1.0))
        XCTAssertGreaterThanOrEqual(
            contrastRatio(white, components(of: .gestaltAccent, style: .dark)), 3.0)
        XCTAssertGreaterThanOrEqual(
            contrastRatio(white, components(of: .lavenderDeep, style: .dark)), 3.0)
    }

    func testHeroTintDarkStaysOneStepBrighterThanDarkPage() {
        // Dark hero tint #402E66 vs dark page #1A1429 is a 1.53:1
        // colour-value step (was 1.16:1 before the DVT fix, when
        // the card melted into the page). This is a separation
        // step, not a text contrast; glass translucency means
        // the screenshot is the final check.
        let dark = components(of: GlassTokens.heroTint, style: .dark)
        XCTAssertGreaterThanOrEqual(
            contrastRatio(dark, pageBackground(style: .dark)), 1.5)
        let lavender = components(of: .lavenderGlass, style: .dark)
        XCTAssertTrue(dark.red != lavender.red || dark.green != lavender.green || dark.blue != lavender.blue,
                      "The dark hero tint must be its own card colour, not lavenderGlass")
        // Light hero tint is byte-identical to the old value
        // (lavenderGlass light #EAE1FF at 65% opacity).
        let light = UIColor(GlassTokens.heroTint)
            .resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        XCTAssertTrue(light.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        XCTAssertEqual(red, 0.92, accuracy: 0.01)
        XCTAssertEqual(green, 0.88, accuracy: 0.01)
        XCTAssertEqual(blue, 1.0, accuracy: 0.01)
        XCTAssertEqual(alpha, 0.65, accuracy: 0.01)
    }
}
