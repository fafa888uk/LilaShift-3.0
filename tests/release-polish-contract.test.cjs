// SPDX-License-Identifier: GPL-3.0-only
'use strict';
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { resolve } = require('node:path');
const test = require('node:test');
const source = file => readFileSync(resolve(__dirname, '..', file), 'utf8');

test('Native glass panels turn opaque in reduce-transparency and lightweight mode via the shared panel', () => {
  const app = source('LilaShift/LilaShiftApp.swift');
  assert.equal([...app.matchAll(/\.modifier\(LilaSystemEffects\(\)\)/g)].length, 1);
  const policy = source('LilaShift/LilaShiftSystemEffects.swift');
  assert.match(policy, /lowPower \|\| thermalState == \.serious \|\| thermalState == \.critical/);
  assert.match(policy, /NSProcessInfoPowerStateDidChange/);
  // Native: both card systems delegate to the shared frosted-glass
  // panel, which turns opaque under Reduce Transparency / lightweight.
  const legacy = source('LilaShift/LiquidGlass.swift');
  assert.equal([...legacy.matchAll(/\.nativeGlassPanel\(/g)].length, 2);
  const aurora = source('LilaShift/LilaShiftDesignSystem.swift');
  assert.doesNotMatch(aurora, /\.glassEffect\(/);
  assert.match(aurora, /\.nativeGlassPanel\(/);
  const native = source('LilaShift/NativeDesignTokens.swift');
  assert.match(native, /opaqueSurfaces\(reduceTransparency: reduceTransparency,\s+lightweight: lightweight\)/);
  // 6.2.0: the condition gained a second trigger — a Live
  // Update material of .solid takes the same opaque path. The
  // original Reduce Transparency / lightweight trigger and the
  // glassOpaque fill are unchanged.
  assert.match(native, /if opaque \|\| live\.material == \.solid \{\s+shape\.fill\(NativeDesign\.glassOpaque\)/);
  // Baseline is the shipped, device-accepted 58000050 code
  // (commit d988c26, CURRENT_PROJECT_VERSION 58000050): the
  // standard panel uses the translucent gradient introduced in
  // 58000005, not one live background blur per cell. (The
  // 60000009 audit's material "restoration" came from a
  // 58000002 approximate snapshot and deviated from that
  // baseline; it has been reverted.) Check the actual else branch.
  const panel = native.slice(native.indexOf('private struct NativeGlassPanel:'),
                             native.indexOf('extension View {', native.indexOf('private struct NativeGlassPanel:')))
                      .replace(/\/\/[^\n]*/g, '').replace(/\s+/g, ' ');
  assert.match(panel, /if opaque \|\| live\.material == \.solid \{ shape\.fill\(NativeDesign\.glassOpaque\) \} else \{ shape\.fill\(LinearGradient\( colors: \[NativeDesign\.glass, NativeDesign\.glassClear\], startPoint: \.top, endPoint: \.bottom\)\) \}/);
  assert.doesNotMatch(panel, /\.ultraThinMaterial/);
  // Baseline alphas are 0.72 / 0.50 (d988c26). The 0.94 / 0.90
  // values previously pinned here were the 65-line near-opaque
  // deviation, never the accepted baseline.
  assert.match(native, /static let glass = adaptive\(light: 0xFFFFFF, dark: 0x2C2C30, alpha: 0.72\)/);
  assert.match(native, /static let glassClear = adaptive\(light: 0xFFFFFF, dark: 0x2C2C30, alpha: 0.50\)/);
  assert.match(native, /static let glassOpaque = adaptive\(light: 0xFBFBFA, dark: 0x232326\)/);
});

test('system language settings are real, have both Chinese localizations, and do not override application bundles', () => {
  const title = 'Open App Language Settings';
  const detail = 'LilaShift follows iOS language settings. If Preferred Language is shown in App Settings, choose Simplified Chinese there.';
  const strings = JSON.parse(source('LilaShift/Localizable.xcstrings')).strings;
  for (const key of [title, detail]) for (const language of ['en', 'zh-Hans', 'zh-Hant-TW', 'zh-Hant-HK', 'es', 'fa', 'ja', 'ko', 'ru', 'vi']) {
    assert.ok(strings[key].localizations[language].stringUnit.value.trim(), key + ': ' + language);
  }
  const row = source('LilaShift/W11AppearanceMode.swift');
  assert.match(row, /UIApplication\.openSettingsURLString/);
  assert.match(row, /Link\(destination: url\)/);
  assert.doesNotMatch(row, /AppleLanguages|method_exchangeImplementations/);
  assert.match(source('LilaShift/LilaShiftRootView.swift'), /LilaAppLanguageSettingsRow\(\)/);
  assert.match(source('LilaShift/OfficialToolsPage.swift'), /NavigationLink\(value: AuroraCatalogRoute\(featureID: "page\.appearance"\)\)/);
  assert.doesNotMatch(source('LilaShift/OfficialToolsPage.swift'), /LilaAppLanguageSettingsRow\(\)|W11AppearanceSettingsRow\(\)/);
});
