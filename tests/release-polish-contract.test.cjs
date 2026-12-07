// SPDX-License-Identifier: GPL-3.0-only
'use strict';
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { resolve } = require('node:path');
const test = require('node:test');
const source = file => readFileSync(resolve(__dirname, '..', file), 'utf8');

test('content cards stay opaque while functional-layer glass keeps the stable identity effect in lightweight mode', () => {
  const app = source('GestaltX/GestaltXApp.swift');
  assert.equal([...app.matchAll(/\.modifier\(LilaSystemEffects\(\)\)/g)].length, 1);
  const policy = source('GestaltX/LilaSystemEffects.swift');
  assert.match(policy, /lowPower \|\| thermalState == \.serious \|\| thermalState == \.critical/);
  assert.match(policy, /NSProcessInfoPowerStateDidChange/);
  // Design plan 3.3: glass was removed from the content layer — both
  // card systems converge on the opaque surface token with a hairline
  // stroke. Native glass stays only on the functional layer, with the
  // stable `.identity` effect when surfaces are opaque (Reduce
  // Transparency / lightweight mode).
  const legacy = source('GestaltX/LiquidGlass.swift');
  assert.match(legacy, /\.glassEffect\(opaque \? \.identity : \.regular, in: shape\)/);
  assert.match(legacy, /opaqueSurfaces\(reduceTransparency: reduceTransparency, lightweight: lightweight\)/);
  const aurora = source('GestaltX/AuroraDesignSystem.swift');
  assert.doesNotMatch(aurora, /\.glassEffect\(/);
  assert.match(aurora, /opaqueSurfaces\(reduceTransparency: reduceTransparency, lightweight: lightweight\)/);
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
