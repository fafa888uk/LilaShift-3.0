// SPDX-License-Identifier: GPL-3.0-only
'use strict';
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { resolve } = require('node:path');
const test = require('node:test');
const source = file => readFileSync(resolve(__dirname, '..', file), 'utf8');

test('both card systems retain native glass and use a stable identity effect in lightweight mode', () => {
  const app = source('LilaShift/GestaltXApp.swift');
  assert.equal([...app.matchAll(/\.modifier\(LilaSystemEffects\(\)\)/g)].length, 1);
  const policy = source('LilaShift/LilaSystemEffects.swift');
  assert.match(policy, /lowPower \|\| thermalState == \.serious \|\| thermalState == \.critical/);
  assert.match(policy, /NSProcessInfoPowerStateDidChange/);
  for (const file of ['LilaShift/LiquidGlass.swift', 'LilaShift/AuroraDesignSystem.swift']) {
    assert.match(source(file), /\.glassEffect\(opaque \? \.identity : glass/);
    assert.match(source(file), /opaqueSurfaces\(reduceTransparency: reduceTransparency, lightweight: lightweight\)/);
  }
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
  assert.match(source('LilaShift/AuroraRootView.swift'), /LilaAppLanguageSettingsRow\(\)/);
  assert.match(source('LilaShift/OfficialToolsPage.swift'), /NavigationLink\(value: AuroraCatalogRoute\(featureID: "page\.appearance"\)\)/);
  assert.doesNotMatch(source('LilaShift/OfficialToolsPage.swift'), /LilaAppLanguageSettingsRow\(\)|W11AppearanceSettingsRow\(\)/);
});
