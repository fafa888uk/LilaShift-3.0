// SPDX-License-Identifier: GPL-3.0-only
'use strict';
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { resolve } = require('node:path');
const test = require('node:test');
const ota = file => readFileSync(resolve(__dirname, '..', 'LilaShift', 'OTA', file), 'utf8');

test('only verified root and matching verified channel manifests advance their replay watermarks', () => {
  const client = ota('OTAClient.swift');
  const root = client.split('func fetchRootManifest()')[1].split('func fetchChannelManifest')[0];
  const channel = client.split('func fetchChannelManifest(')[1].split('func verifyReleaseSignature')[0];
  const signature = client.split('func verifyReleaseSignature(')[1].split('func fetchHistory')[0];
  assert.match(root, /guard OTASignatureVerifier\.verifyRaw[\s\S]*?throw OTAError\.signatureInvalid[\s\S]*?acceptVerifiedSequence\(manifest\.sequence, for: \.root\)/);
  assert.match(channel, /guard manifest\.schemaVersion == 2,\s*manifest\.bundleIdentifier == OTAConfig\.releaseBundleIdentifier[\s\S]*?guard manifest\.channel == channel[\s\S]*?try await verifyReleaseSignature\(manifest\)[\s\S]*?acceptVerifiedSequence\(manifest\.sequence,\s*for: \.channelVariant\(channel, installedVariant\)\)/);
  assert.match(signature, /try\? await fetchRevoked\(\)[\s\S]*?OTASignatureVerifier\.verifyManifest\(manifest, keys: effectiveKeys\(\)\)[\s\S]*?throw OTAError\.signatureInvalid/);
  assert.doesNotMatch(signature, /acceptVerifiedSequence/);
  assert.doesNotMatch(client, /checkSequence\(manifest\.sequence\)/);
  const store = ota('OTAStore.swift');
  assert.match(store, /"channel\.\\\(channel\.rawValue\)"/);
  assert.match(store, /var floor = max\(legacy,/);
  assert.match(store, /case \.channelVariant\(let channel, \.full\)/);
  assert.match(store, /lock\.lock\(\); defer \{ lock\.unlock\(\) \}\s*guard sequence >= 0, sequence >= highestSeenSequence\(for: stream\)/);
});
