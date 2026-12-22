// SPDX-License-Identifier: GPL-3.0-only
'use strict';
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { resolve } = require('node:path');
const test = require('node:test');
const source = file => readFileSync(resolve(__dirname, '..', file), 'utf8');

test('Glass panels turn opaque in reduce-transparency and lightweight mode', () => {
  const app = source('GestaltX/GestaltXApp.swift');
  assert.equal([...app.matchAll(/\.modifier\(LilaSystemEffects\(\)\)/g)].length, 1);
  const policy = source('GestaltX/LilaSystemEffects.swift');
  assert.match(policy, /lowPower \|\| thermalState == \.serious \|\| thermalState == \.critical/);
  assert.match(policy, /NSProcessInfoPowerStateDidChange/);
  // The Native panel still turns opaque via the shared policy.
  // Since the 5.0 visual restoration, the classic/Aurora cards no
  // longer delegate to that panel: they render through the 5.0
  // GlassCardModifier, which must apply the same shared policy
  // (Reduce Transparency OR lightweight -> opaque surface). This
  // assertion moved with the behaviour; it is not weaker — the
  // modifier, the policy call and the opaque fill are all pinned.
  const legacy = source('GestaltX/LiquidGlass.swift');
  const modifier = legacy.slice(legacy.indexOf('struct GlassCardModifier'),
                                legacy.indexOf('private struct FunctionalGlassModifier'))
                         .replace(/\/\/[^\n]*/g, '').replace(/\s+/g, ' ');
  assert.match(modifier, /@Environment\(\\\.lilaLightweightEffects\)/);
  assert.match(modifier, /LilaEffectsPolicy\.opaqueSurfaces\(reduceTransparency: reduceTransparency, lightweight: lightweight\)/);
  assert.match(modifier, /background\(Color\.lilaOpaqueSurface/);
  const aurora = source('GestaltX/AuroraDesignSystem.swift');
  assert.doesNotMatch(aurora, /\.glassEffect\(/);
  assert.match(aurora, /\.nativeGlassPanel\(/);
  const native = source('GestaltX/NativeDesignTokens.swift');
  assert.match(native, /opaqueSurfaces\(reduceTransparency: reduceTransparency,\s+lightweight: lightweight\)/);
  assert.match(native, /if opaque \{\s+shape\.fill\(NativeDesign\.glassOpaque\)/);
  // Since 58000005, the standard panel uses the translucent gradient,
  // not one live background blur per cell. Check the actual else branch.
  const panel = native.slice(native.indexOf('private struct NativeGlassPanel:'),
                             native.indexOf('extension View {', native.indexOf('private struct NativeGlassPanel:')))
                      .replace(/\/\/[^\n]*/g, '').replace(/\s+/g, ' ');
  assert.match(panel, /if opaque \{ shape\.fill\(NativeDesign\.glassOpaque\) \} else \{ shape\.fill\(LinearGradient\( colors: \[NativeDesign\.glass, NativeDesign\.glassClear\], startPoint: \.top, endPoint: \.bottom\)\) \}/);
  assert.doesNotMatch(panel, /\.ultraThinMaterial/);
  assert.match(native, /static let glass = adaptive\(light: 0xFFFFFF, dark: 0x2C2C30, alpha: 0.94\)/);
  assert.match(native, /static let glassClear = adaptive\(light: 0xFFFFFF, dark: 0x2C2C30, alpha: 0.90\)/);
  assert.match(native, /static let glassOpaque = adaptive\(light: 0xFBFBFA, dark: 0x232326\)/);
});

test('system language settings are real, have both Chinese localizations, and do not override application bundles', () => {
  const title = 'Open App Language Settings';
  const detail = 'LilaShift follows iOS language settings. If Preferred Language is shown in App Settings, choose Simplified Chinese there.';
  const strings = JSON.parse(source('GestaltX/Localizable.xcstrings')).strings;
  for (const key of [title, detail]) for (const language of ['en', 'zh-Hans', 'zh-Hant-TW', 'zh-Hant-HK', 'es', 'fa', 'ja', 'ko', 'ru', 'vi']) {
    assert.ok(strings[key].localizations[language].stringUnit.value.trim(), key + ': ' + language);
  }
  const row = source('GestaltX/W11AppearanceMode.swift');
  assert.match(row, /UIApplication\.openSettingsURLString/);
  assert.match(row, /Link\(destination: url\)/);
  assert.doesNotMatch(row, /AppleLanguages|method_exchangeImplementations/);
  assert.match(source('GestaltX/AuroraRootView.swift'), /LilaAppLanguageSettingsRow\(\)/);
  assert.match(source('GestaltX/OfficialToolsPage.swift'), /NavigationLink\(value: AuroraCatalogRoute\(featureID: "page\.appearance"\)\)/);
  assert.doesNotMatch(source('GestaltX/OfficialToolsPage.swift'), /LilaAppLanguageSettingsRow\(\)|W11AppearanceSettingsRow\(\)/);
});
