// SPDX-License-Identifier: GPL-3.0-only
'use strict';

const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { resolve } = require('node:path');
const test = require('node:test');
const swift = file => readFileSync(resolve(__dirname, '../LilaShift', file), 'utf8');

// Portable source-contract checks; exercising the iOS UI still requires XCTest and a device.
test('Aurora exclusively routes catalog leaves and does not redefine shared dashboard content', () => {
  const root = swift('AuroraRootView.swift');
  const host = swift('AuroraClassicPageHost.swift');
  const dashboard = swift('SharedDashboardDestination.swift');
  assert.match(root, /navigationDestination\(for: AuroraCatalogRoute\.self\)[\s\S]*?AuroraFeatureRouteView\(feature: feature\)/);
  // The document session owns the importer; the shared eSIM card must receive both actions.
  assert.match(host, /openPlist:\s*\{\s*showsFileImporter = true\s*\}/);
  assert.match(host, /\.fileImporter\(\s*isPresented: \$showsFileImporter,/);
  assert.match(host,
    /SharedDashboardDestination\(\s*destination: destination,\s*review: actions\.review,\s*openPlist: actions\.openPlist\s*\)/);
  assert.match(dashboard, /self\.openPlist = openPlist\b/);
  assert.match(dashboard,
    /case \.esimRegion:\s*cards\s*\{\s*ChinaESIMRegionCard\(\s*onReviewChanges: review,\s*openPlist: openPlist\s*\)/);
  assert.match(dashboard, /FeatureCatalogView\(\)\.environment\(\\\.usesAuroraCatalogRoutes, true\)/);
  assert.doesNotMatch(host, /case \.unlock:\s*ScrollView/);
  assert.match(dashboard, /symbol: HomeDiagnosticsSectionID\.ipaAudit\.symbol/);
  assert.doesNotMatch(dashboard, /\bpresentation\b|\.classic\b/);
});

test('external routing uses the protected Network Hub destination and keeps the relock gate', () => {
  const route = swift('AuroraDestination.swift');
  const host = swift('AuroraClassicPageHost.swift');
  const intake = swift('AuroraIntegrationAdapters.swift');
  const auth = swift('NetworkHub/NetworkHubProtectionView.swift');
  const root = swift('AuroraRootView.swift');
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
  assert.match(auth, /phase == \.background\s*\{\s*lock\(clearPath: required\)\s*\}/);
  // A preview can outlive the navigation path. Relocking must clear both.
  const lock = auth.match(/func lock\(clearPath: Bool\)\s*\{\s*if clearPath\s*\{(?<clear>[^{}]*)\}(?<reset>[^{}]*)\}/);
  assert.ok(lock, 'lock must distinguish clearing the path from resetting authentication');
  assert.match(lock.groups.clear, /^\s*popToRoot\(\)\s*model\.discardBackupPreview\(\)\s*$/);
  assert.match(lock.groups.reset, /authentication\?\.invalidate\(\)\s*authentication = nil\s*authenticated = false/);
  assert.match(swift('NetworkHub/NetworkHubModel.swift'),
    /func discardBackupPreview\(\)\s*\{\s*restorePreviewTicket = nil\s*pendingRestore = nil\s*\}/);
  assert.doesNotMatch(hub, /\.alert\(/);
});

test('all historical route IDs are mapped and aliases are not additional canonical routes', () => {
  const documentation = readFileSync(resolve(__dirname, '../docs/AURORA_55_BATCH_A_ROUTES.md'), 'utf8');
  const routes = [...documentation.matchAll(/^\| `([\w.]+)` \| `([\w.]+)` \|/gm)].map(row => [row[1], row[2]]);
  const aliases = [...swift('AuroraFeatureRegistry.swift').split('static let aliases: [String: String] = [')[1]
    .split(']')[0].matchAll(/"([\w.]+)": "([\w.]+)"/g)].map(row => [row[1], row[2]]);
  assert.equal(new Set(routes.map(row => row[0])).size, 62);
  assert.equal(new Set(routes.map(row => row[1])).size, 58);
  assert.deepEqual(routes.filter(row => row[0] !== row[1]).sort(), aliases.sort());
});
