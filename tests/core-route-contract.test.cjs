// SPDX-License-Identifier: GPL-3.0-only
'use strict';

const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { resolve } = require('node:path');
const test = require('node:test');
const swift = file => readFileSync(resolve(__dirname, '../GestaltX', file), 'utf8');

// Portable source-contract checks; exercising the iOS UI still requires XCTest and a device.
test('classic and Aurora route the same catalog leaf and do not redefine shared dashboard content', () => {
  const classic = swift('ContentView.swift');
  const aurora = swift('AuroraClassicPageHost.swift');
  const dashboard = swift('SharedDashboardDestination.swift');
  assert.match(classic, /navigationDestination\(for: AuroraCatalogRoute\.self\)[\s\S]*?AuroraFeatureRouteView\(feature: feature, presentation: \.classic\)/);
  assert.match(classic, /SharedDashboardDestination\(destination: section, presentation: \.classic/);
  assert.match(aurora, /SharedDashboardDestination\(destination: destination, presentation: \.aurora/);
  assert.match(dashboard, /FeatureCatalogView\(\)\.environment\(\\\.usesAuroraCatalogRoutes, true\)/);
  for (const file of [classic, aurora]) {
    assert.doesNotMatch(file, /case \.unlock:\s*ScrollView/);
  }
});

test('external routing uses the protected Network Hub destination and keeps the relock gate', () => {
  const route = swift('AuroraDestination.swift');
  const host = swift('AuroraClassicPageHost.swift');
  const intake = swift('AuroraIntegrationAdapters.swift');
  const auth = swift('NetworkHub/NetworkHubProtectionView.swift');
  assert.match(route, /case "extra\.networkHub": return \.networkHub/);
  assert.match(route, /components\.query == nil && components\.fragment == nil/);
  assert.match(route, /components\.user == nil && components\.password == nil/);
  assert.match(intake, /AuroraCatalogRoute\(featureID: ExternalNetworkRoute\.featureID\)/);
  assert.doesNotMatch(intake, /NetworkHubView\(/);
  assert.match(host, /case \.networkHub:[\s\S]*?NetworkHubProtectedRoot\(\)/);
  assert.match(auth, /required && !authenticated/);
  assert.match(auth, /phase == \.background \{ lock\(\) \}/);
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
