// SPDX-License-Identifier: GPL-3.0-only
'use strict';
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { resolve } = require('node:path');
const test = require('node:test');
const source = path => readFileSync(resolve(__dirname, '..', path), 'utf8');

test('the ownership token is separate from actor-isolated mutable session services', () => {
  const adapter = source('LilaShift/LilaShiftIntegrationAdapters.swift');
  assert.doesNotMatch(adapter, /@MainActor\s+final class AppDocumentSession:/);
  assert.match(adapter, /final class AppDocumentSession: ObservableObject \{[\s\S]*?let objectWillChange = ObservableObjectPublisher\(\)/);
  assert.match(adapter, /@MainActor\s+private final class State\s*\{/);
  assert.match(adapter, /@MainActor private var storage: State\?/);
  assert.match(adapter, /@MainActor\s+final class AppDocumentSessionPreparation\s*\{/);
  assert.equal([...adapter.matchAll(/struct AppDocumentSessionKey: EnvironmentKey/g)].length, 1);
  assert.match(adapter, /static var defaultValue: AppDocumentSession\? \{ nil \}/);
});

test('Aurora is the only window root and directly observes the one app-owned session', () => {
  const app = source('LilaShift/LilaShiftApp.swift');
  const root = source('LilaShift/LilaShiftRootView.swift');
  const previous = source('LilaShift/ContentView.swift');
  assert.equal([...app.matchAll(/@StateObject private var documentSession = AppDocumentSession\(\)/g)].length, 1);
  assert.equal([...app.matchAll(/AuroraRootView\(session: documentSession\)/g)].length, 1);
  for (const candidate of [app, root, previous, source('LilaShift/AboutView.swift')]) {
    assert.doesNotMatch(candidate, /\b(ContentView|ClassicObservedRoot|AuroraObservedRoot)\b|LilaAuroraSwitch|auroraEnabled/);
  }
  assert.match(root, /@ObservedObject private var document: GestaltManager/);
  assert.match(root, /@ObservedObject private var diagnostics: HomeDiagnosticsCache/);
  assert.match(root, /ObservedObject\(wrappedValue: session\.document\)/);
  assert.match(root, /ObservedObject\(wrappedValue: session\.diagnostics\)/);
  assert.equal([...root.matchAll(/\.environment\(\\\.appDocumentSession, session\)/g)].length, 1);
  assert.doesNotMatch(root, /AppDocumentSession\(\)/);
});

test('dashboard snapshots use the Aurora route owner and preserve the advanced suite', () => {
  const host = source('LilaShift/LilaShiftClassicPageHost.swift');
  const tests = source('tests/DashboardV3SnapshotTests.swift');
  // The closure keeps the same All Tools button visible in the snapshot host.
  assert.match(tests, /AuroraHomeView\(snapshotInputs: state, selectCategory: \{ _ in \}\)/);
  assert.match(source('LilaShift/LilaShiftRootView.swift'), /if category == \.tools \{ navigation\.openAllTools\(\) \}/);
  assert.doesNotMatch(tests, /struct DashboardV3Home|DashboardV3Home \{/);
  assert.match(tests, /NavigationStack \{ AuroraDashboardPage\(destination: section\) \}\s*\.environmentObject\(manager\)/);
  assert.doesNotMatch(tests, /ContentView\.dashboardSnapshot/);
  assert.match(tests, /destination\(\.advanced, try populatedManager\(\)\)/);
  assert.match(host, /case \.advanced:\s*AuroraAdvancedToolsView\(\)/);
  // The advanced suite is preserved, but the category groups are now
  // filtered by the Preset Order & Cards visibleToolCards switches:
  // advancedDiagnostics always stays, categories render only when
  // visible, and hiding every category shows an empty state instead
  // of a bare section.
  assert.match(host, /private var visibleGroups: \[ToolGroup\] \{\s*let visible = Set\(PersonalizationCenter\.visibleToolCardIDs\(settings\)\)\s*return ToolGroup\.categories\.filter \{ visible\.contains\(\$0\.rawValue\) \}\s*\}/);
  assert.match(host, /groupRow\(\.advancedDiagnostics\)\s*ForEach\(visibleGroups\) \{ group in\s*groupRow\(group\)\s*\}/);
  assert.match(host, /if visibleGroups\.isEmpty \{\s*Text\(LilaCopy\.localized\("工具页卡片已全部隐藏。请前往「整理工具」→「预设排序与卡片显示」重新开启。",\s*"All tool cards are hidden\. Go to Organize Tools → Preset Order & Cards to show them\."\)\)/);
  assert.match(host, /if diagnosticsSections\.isEmpty \{\s*Text\(LilaCopy\.localized\("诊断分区已全部隐藏。请前往「整理工具」→「预设排序与卡片显示」重新开启。",\s*"All diagnostics sections are hidden\. Go to Organize Tools → Preset Order & Cards to show them\."\)\)/);
  assert.doesNotMatch(host, /ForEach\(\[ToolGroup\.advancedDiagnostics\] \+ ToolGroup\.categories\)/);
});

test('Aurora retains consent, same physical inboxes and confirmation before writes', () => {
  const intake = source('LilaShift/LilaShiftDocumentIntake.swift');
  assert.match(intake, /@AppStorage\("GestaltX\.acceptedWelcome\.v1"\)/);
  // Design plan (first-run rework): the welcome sheet is no longer a
  // forced gate — it has a browse exit. Consent is still granted only
  // on Continue; Browse merely dismisses the notice.
  assert.match(intake, /WelcomeView\(onContinue: \{ acceptedWelcome = true; showsBrowseNotice = false \},/);
  assert.match(intake, /onBrowse: \{ showsBrowseNotice = false \}\)/);
  assert.match(intake, /DirectFileImports\.inbox\(\), try SharedWallpaperImports\.inbox\(\)/);
  assert.match(intake, /SharedAppGroups\.inboxes \+ SharedAppGroups\.wallpaperInboxes/);
  assert.match(intake, /model\.changeCount == 0/);
  assert.match(intake, /Button\(L\("Import"\)\) \{[\s\S]*?await model\.acceptImport\(offer\)/);
  assert.match(intake, /if await checkSharedImport\(\) \|\| model\.hasDocument \|\| Task\.isCancelled \{ return \}/);
  assert.match(intake, /offer\.inbox\.acknowledge\(offer\.entry\)/);
  const host = source('LilaShift/LilaShiftClassicPageHost.swift');
  assert.match(host, /AuroraMGControlPage\(actions: actions\)/);
  assert.match(host, /model\.canRestoreImportedPlist/);
  assert.match(host, /model\.exportDocumentDeidentified\(\)/);
  assert.match(host, /model\.exportDocument\(\)/);
});

test('the direct preview loader remains simulator-only; physical imports use the owned inbox', () => {
  const intake = source('LilaShift/LilaShiftDocumentIntake.swift');
  const manager = source('LilaShift/GestaltManager.swift');
  assert.match(intake, /func openSimulatorFixture\(\) async -> Bool \{\s*#if targetEnvironment\(simulator\)[\s\S]*?await model\.open\([\s\S]*?#else\s*return false\s*#endif/);
  assert.equal([...intake.matchAll(/await model\.open\(/g)].length, 1);
  assert.match(manager, /#if targetEnvironment\(simulator\)\s*func open\(_ url: URL\) async/);
  assert.match(intake, /case \.file:[\s\S]*?DirectFileImports\.capture\(url, in: try DirectFileImports\.inbox\(\)\)/);
});

test('Aurora feature categories link to the preset tools without rendering two search panels', () => {
  const shell = source('LilaShift/SharedDashboardDestination.swift');
  const route = shell.split('case .presets:')[1].split('case .advanced:')[0];
  assert.match(route, /diagnosticLink\(\.presetCatalog\)\s+FeatureCatalogView\(\)/);
  assert.doesNotMatch(route, /PresetCatalogCard\(\)/);
  assert.match(shell, /func diagnosticLink\(_ section: HomeDiagnosticsSectionID\)[\s\S]*?NavigationLink \{[\s\S]*?HomeDiagnosticsDetailPage\(section: section\)/);
  const details = source('LilaShift/HomeDiagnosticsSection.swift');
  assert.match(details, /case \.presetCatalog: PresetCatalogCard\(\)/);
  const registry = source('LilaShift/LilaShiftFeatureRegistry.swift');
  assert.doesNotMatch(registry, /in the classic interface/);
});
