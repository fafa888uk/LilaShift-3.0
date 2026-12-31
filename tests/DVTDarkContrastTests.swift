// SPDX-License-Identifier: GPL-3.0-only
// Native token contrast tests (DESIGN.md).
//
// Body-text tokens reach WCAG AA 4.5:1 against canvas and glass
// in both appearances. The amber tint is a mark/icon colour
// (3:1 bar), never body text; small amber text uses the
// deepened tintInk. Page bases are the Native canvas
// (light #F6F6F4, dark #0B0B0D); the card base is the resolved
// opaque glass stand-in per trait.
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
        // Native canvas: light #F6F6F4, dark #0B0B0D.
        let red: CGFloat = style == .dark ? 11.0 / 255.0 : 246.0 / 255.0
        let green: CGFloat = style == .dark ? 11.0 / 255.0 : 246.0 / 255.0
        let blue: CGFloat = style == .dark ? 13.0 / 255.0 : 244.0 / 255.0
        return (red: red, green: green, blue: blue)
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

    func testGestaltAccentIsTheNativeTintMark() {
        // Amber #B4791F light / #E9B45C dark: a mark/icon colour
        // clearing the 3:1 bar, never body text.
        for style in [UIUserInterfaceStyle.light, .dark] {
            XCTAssertGreaterThanOrEqual(
                contrastRatio(components(of: .gestaltAccent, style: style), pageBackground(style: style)), 3.0)
            XCTAssertGreaterThanOrEqual(
                contrastRatio(components(of: .gestaltAccent, style: style), cardBackground(style: style)), 3.0)
        }
    }

    func testLavenderDeepMeetsAAInBothModes() {
        // Deepened amber for small text: #8A5A12 light, #E9B45C dark.
        assertBodyTextAA(.lavenderDeep, name: "lavenderDeep", style: .light)
        assertBodyTextAA(.lavenderDeep, name: "lavenderDeep", style: .dark)
    }

    func testStatusTokensMeetAAInBothModes() {
        // Semantic text only: success #3F7D58, warning deepened
        // amber, error #C2452D (light), brightened in dark.
        for style in [UIUserInterfaceStyle.light, .dark] {
            assertBodyTextAA(GlassTokens.successColor, name: "successColor", style: style)
            assertBodyTextAA(GlassTokens.warningColor, name: "warningColor", style: style)
            assertBodyTextAA(GlassTokens.dangerColor, name: "dangerColor", style: style)
        }
    }

    func testLavenderBlueIsInk2AndMeetsAAInBothModes() {
        // Icons are bare Ink 2 glyphs; the legacy name maps there.
        assertBodyTextAA(.lavenderBlue, name: "lavenderBlue", style: .light)
        assertBodyTextAA(.lavenderBlue, name: "lavenderBlue", style: .dark)
    }

    func testMotionCardAndPairingBadgeMeetAAInBothModes() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            XCTAssertGreaterThanOrEqual(
                contrastRatio(components(of: NativeDesign.onTint, style: style),
                              components(of: .gestaltAccent, style: style)), 4.5)
            XCTAssertGreaterThanOrEqual(
                contrastRatio(components(of: NativeDesign.ink, style: style), cardBackground(style: style)), 4.5)
        }
    }

    func testStudioImportAndProminentActionContrastAcrossAppearances() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let surface = components(of: NativeDesign.prominentFill, style: style)
            XCTAssertGreaterThanOrEqual(
                contrastRatio(components(of: NativeDesign.onTint, style: style),
                              components(of: LilaColors.brand, style: style)), 4.5)
            XCTAssertGreaterThanOrEqual(
                contrastRatio(components(of: .white, style: style), surface), 4.5)
            XCTAssertGreaterThanOrEqual(contrastRatio(surface, cardBackground(style: style)), 3.0)
        }
    }

    func testInkLabelOnGlowMeetsAA() {
        // Primary button: glow fill, ink label in both appearances.
        for style in [UIUserInterfaceStyle.light, .dark] {
            XCTAssertGreaterThanOrEqual(
                contrastRatio(components(of: NativeDesign.onGlow, style: style),
                              components(of: NativeDesign.glow, style: style)), 4.5)
        }
    }

    func testHeroTintIsClearGlass() {
        let light = UIColor(GlassTokens.heroTint)
            .resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        XCTAssertTrue(light.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        XCTAssertEqual(red, 1.0, accuracy: 0.01)
        XCTAssertEqual(green, 1.0, accuracy: 0.01)
        XCTAssertEqual(blue, 1.0, accuracy: 0.01)
        XCTAssertEqual(alpha, 0.50, accuracy: 0.01)
    }
}
