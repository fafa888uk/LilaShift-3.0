// SPDX-License-Identifier: GPL-3.0-only
'use strict';
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { resolve } = require('node:path');
const test = require('node:test');
const source = path => readFileSync(resolve(__dirname, '..', path), 'utf8');

test('gallery has no eager preview sweep and export still reads the original', () => {
  const views = source('LilaShift/WallpaperLibraryViews.swift');
  const store = source('LilaShift/WallpaperLibrary.swift');
  assert.match(views, /\.task\(id: key\) \{[\s\S]*?model\.loadPreview\(key\)/);
  assert.doesNotMatch(views, /func loadPreviews\(|var previews: \[UUID: Data\]/);
  assert.match(views, /quality: \.detail/);
  assert.match(views, /func saveToPhotos\(_ entry:[\s\S]*?store\.imageData\(entry\.id\)/);
  assert.match(store, /let original = try imageData\(id\)/);
  assert.match(store, /checked\("Thumbnail\.png", in: folder\(id\), missing: true\)/);
  assert.match(views, /if await model\.deleteEntry\(entry\) \{ dismiss\(\) \}/);
});

test('owner handoff uses existing protected renderer and shares the same document instance', () => {
  const patch = source('docs/AURORA_55_ROOT_HANDOFF.patch');
  const paths = [...patch.matchAll(/^\+\+\+ b\/(.+)$/gm)].map(match => match[1]).sort();
  // This fixture records the original paths of the historical patch, not the live tree.
  assert.deepEqual(paths, ['GestaltX/AuroraRootView.swift', 'GestaltX/BackupsViews.swift',
    'GestaltX/ContentView.swift', 'GestaltX/GestaltXApp.swift']);
  assert.match(patch, /^\+.*navigation\.openExternalNetwork\(route\)/m);
  assert.match(patch, /^\+.*NavigationLink\(value: AuroraCatalogRoute\(featureID: feature.id\)\)/m);
  assert.match(patch, /^\+.*environment\(\\\.appDocumentSession, documentSession\)/m);
  assert.match(patch, /^\+.*appSession\.document === model/m);
  assert.match(source('LilaShift/LilaShiftRootView.swift'), /NetworkHubProtectedRoot\(rootRequest: navigation\.networkRootRequest/);
  assert.match(source('LilaShift/LilaShiftClassicPageHost.swift'), /case \.networkHub:[\s\S]*?if let openNetworkHub/);
  assert.doesNotMatch(patch, /^\+.*NetworkHubView\(/m);
});
