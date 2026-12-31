// SPDX-License-Identifier: GPL-3.0-only
'use strict';

const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { resolve } = require('node:path');
const test = require('node:test');
const swift = file => readFileSync(resolve(__dirname, '../LilaShift', file), 'utf8');

// Portable source-contract checks; exercising the iOS UI still requires XCTest and a device.
test('Aurora exclusively routes catalog leaves and does not redefine shared dashboard content', () => {
  const root = swift('LilaShiftRootView.swift');
  const host = swift('LilaShiftClassicPageHost.swift');
  const dashboard = swift('SharedDashboardDestination.swift');
  assert.match(root, /navigationDestination\(for: AuroraCatalogRoute\.self\)[\s\S]*?AuroraFeatureRouteView\(feature: feature\)/);
  assert.match(host, /SharedDashboardDestination\(destination: destination, review: actions\.review, openPlist: actions\.openPlist\)/);
  assert.match(dashboard, /case \.esimRegion:\s*cards \{ ChinaESIMRegionCard\(onReviewChanges: review, openPlist: openPlist\)/);
  assert.match(dashboard, /FeatureCatalogView\(\)\.environment\(\\\.usesAuroraCatalogRoutes, true\)/);
  assert.doesNotMatch(host, /case \.unlock:\s*ScrollView/);
  for (const page of ['ipaAudit', 'structuredLog', 'networkProbe']) {
    assert.equal(dashboard.split('diagnosticLink(.' + page + ')').length, 2);
  }
  assert.match(dashboard, /symbol: section\.symbol/);
  assert.match(swift('HomeDiagnosticsSection.swift'), /if section == \.ipaAudit \{[\s\S]*?section\.detailContent/);
  assert.doesNotMatch(dashboard, /NetworkProbeCard\(\)|StructuredLogView\(\)/);
  assert.doesNotMatch(dashboard, /\bpresentation\b|\.classic\b/);
});

test('external routing uses the protected Network Hub destination and keeps the relock gate', () => {
  const route = swift('LilaShiftDestination.swift');
  const host = swift('LilaShiftClassicPageHost.swift');
  const intake = swift('LilaShiftIntegrationAdapters.swift');
  const auth = swift('NetworkHub/NetworkHubProtectionView.swift');
  const root = swift('LilaShiftRootView.swift');
  const hub = swift('NetworkHub/NetworkHubView.swift');
  assert.match(route, /case "extra\.networkHub": return \.networkHub/);
  assert.match(route, /components\.query == nil && components\.fragment == nil/);
  assert.match(route, /components\.user == nil && components\.password == nil/);
  assert.match(intake, /AuroraCatalogRoute\(featureID: ExternalNetworkRoute\.featureID\)/);
  assert.doesNotMatch(intake, /NetworkHubView\(/);
  assert.match(host, /case \.networkHub:\s*(?:\/\/[^\n]*\n\s*)*if let openNetworkHub/);
  assert.match(root, /NetworkHubProtectedRoot\(rootRequest: navigation\.networkRootRequest/);
  assert.doesNotMatch(root, /stack\(tab: \.network\)/);
  assert.equal((auth.match(/\bNavigationStack\s*[\({]/g) ?? []).length, 1);
  assert.match(auth, /required && !authenticated/);
  assert.match(auth, /phase == \.background \{ lock\(clearPath: required\) \}/);
  assert.match(auth, /if clearPath \{\s*popToRoot\(\)\s*model\.discardBackupPreview\(\)\s*\}/);
  assert.doesNotMatch(hub, /\.alert\(/);
});

test('foreground inbox scans and cancellations never own tab selection', () => {
  const intake = swift('LilaShiftDocumentIntake.swift');
  const confirmed = [...intake.matchAll(
    /Button\(L\("Import"\)\) \{\s*guard let offer = (importOffer|wallpaperOffer) else \{ return \}[^{}]*?\bselectHome\(\)\s*Task \{/g
  )];
  assert.deepEqual(confirmed.map(match => match[1]).sort(), ['importOffer', 'wallpaperOffer']);
  assert.equal((intake.match(/\bselectHome\(\)/g) ?? []).length, confirmed.length);
  assert.match(intake, /case \.protectedNetwork:\s*selectNetwork\(\)/);
  assert.match(swift('LilaShiftRootView.swift'), /set: \{ navigation\.replaceVisibleTrail\(\$0, for: tab, toolsRequest: request\) \}/);
});

test('All Tools resets only the directory and discards late callbacks from its old stack', () => {
  const root = swift('LilaShiftRootView.swift');
  const navigation = swift('LilaShiftProductNavigation.swift');
  assert.match(root, /if category == \.tools \{ navigation\.openAllTools\(\) \}/);
  assert.match(root, /\.id\(navigation\.toolsRootRequest\)/);
  assert.match(root, /let request = navigation\.toolsRootRequest\s*let path = Binding\(/);
  assert.match(navigation, /func openAllTools\(\) \{\s*trails\[\.tools\] = \[\]\s*toolsRootRequest &\+= 1\s*selectedTab = \.tools\s*\}/);
  assert.match(navigation, /guard selectedTab == tab else \{ return \}\s*if tab == \.tools, let toolsRequest, toolsRequest != toolsRootRequest \{ return \}\s*replaceTrail\(trail, for: tab\)/);
});

test('all historical route IDs are mapped and aliases are not additional canonical routes', () => {
  const documentation = readFileSync(resolve(__dirname, '../docs/AURORA_55_BATCH_A_ROUTES.md'), 'utf8');
  const routes = [...documentation.matchAll(/^\| `([\w.]+)` \| `([\w.]+)` \|/gm)].map(row => [row[1], row[2]]);
  const aliases = [...swift('LilaShiftFeatureRegistry.swift').split('static let aliases: [String: String] = [')[1]
    .split(']')[0].matchAll(/"([\w.]+)": "([\w.]+)"/g)].map(row => [row[1], row[2]]);
  assert.equal(new Set(routes.map(row => row[0])).size, 62);
  // The chart now lives inside Resource Monitor. All 62 original IDs
  // must remain addressable; every alias resolves to an actual canonical ID.
  const canonical = new Set(routes.filter(([a, b]) => a === b).map(([id]) => id));
  assert.equal(canonical.size, 57);
  assert.equal(new Set(routes.map(row => row[1])).size, 57);
  assert.equal(aliases.length, 5);
  assert.equal(new Map(routes).get("page.liveCharts"), "page.resourceMonitor");
  for (const [, target] of aliases) assert.ok(canonical.has(target));
  assert.deepEqual(routes.filter(row => row[0] !== row[1]).sort(), aliases.sort());
});
