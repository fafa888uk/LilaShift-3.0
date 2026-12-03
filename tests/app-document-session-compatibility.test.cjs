// SPDX-License-Identifier: GPL-3.0-only
'use strict';
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { resolve } = require('node:path');
const test = require('node:test');
const source = path => readFileSync(resolve(__dirname, '..', path), 'utf8');

test('the ownership token is separate from actor-isolated mutable session services', () => {
  const adapter = source('GestaltX/AuroraIntegrationAdapters.swift');
  assert.doesNotMatch(adapter, /@MainActor\s+final class AppDocumentSession:/);
  assert.match(adapter, /final class AppDocumentSession: ObservableObject \{[\s\S]*?let objectWillChange = ObservableObjectPublisher\(\)/);
  assert.match(adapter, /@MainActor\s+private final class State\s*\{/);
  assert.match(adapter, /@MainActor private var storage: State\?/);
  assert.match(adapter, /@MainActor\s+final class AppDocumentSessionPreparation\s*\{/);
  assert.equal([...adapter.matchAll(/struct AppDocumentSessionKey: EnvironmentKey/g)].length, 1);
  assert.match(adapter, /static var defaultValue: AppDocumentSession\? \{ nil \}/);
});

test('both roots observe the shared publishers, not an unused fallback model', () => {
  for (const [path, inner, argument] of [
    ['GestaltX/ContentView.swift', 'ClassicObservedRoot', 'model'],
    ['GestaltX/AuroraRootView.swift', 'AuroraObservedRoot', 'document'],
  ]) {
    const file = source(path);
    assert.match(file, new RegExp(inner + '\\(' + argument + ': owner\\.document, diagnostics: owner\\.diagnostics\\)'));
    assert.match(file, new RegExp('@ObservedObject private var ' + argument + ': GestaltManager'));
    assert.match(file, /@ObservedObject private var diagnostics: HomeDiagnosticsCache/);
    assert.match(file, /\.environment\(\\\.appDocumentSession, owner\)/);
    assert.doesNotMatch(file, /@StateObject private var local(?:Model|Document|Diagnostics) = /);
  }
  const app = source('GestaltX/GestaltXApp.swift');
  assert.match(app, /@StateObject private var documentSession = AppDocumentSession\(\)/);
  assert.equal([...app.matchAll(/\.environment\(\\\.appDocumentSession, documentSession\)/g)].length, 1);
});

test('dashboard snapshots mount the real classic route builder with the fixture model', () => {
  const classic = source('GestaltX/ContentView.swift');
  const tests = source('tests/DashboardV3SnapshotTests.swift');
  assert.match(classic, /static func dashboardSnapshot[\s\S]*?ClassicObservedRoot\(model: model, diagnostics: HomeDiagnosticsCache\(\), snapshotDestination: destination\)/);
  assert.match(classic, /NavigationStack \{ dashboardDestination\(snapshotDestination\) \}\s*\.environmentObject\(model\)/);
  assert.match(tests, /ContentView\.dashboardSnapshot\(section, model: manager\)/);
  assert.doesNotMatch(tests, /ContentView\(\)\.dashboardDestination/);
  assert.match(tests, /destination\(\.advanced, try populatedManager\(\)\)/);
});
