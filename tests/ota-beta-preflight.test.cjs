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
  const channel = client.split('func fetchChannelManifest(')[1].split('func verifyReleaseSignature(')[0];
  const signature = client.split('func verifyReleaseSignature(')[1].split('func fetchHistory')[0];
  assert.match(root, /guard OTASignatureVerifier\.verifyRaw[\s\S]*?throw OTAError\.signatureInvalid[\s\S]*?acceptVerifiedSequence\(manifest\.sequence, for: \.root\)/);
  assert.equal((root.match(/\bacceptVerifiedSequence\(/g) ?? []).length, 1);
  // The helper verifies only; the caller advances the matching channel after it returns.
  assert.match(channel,
    /guard manifest\.channel == channel else\s*\{\s*throw OTAError\.invalidManifest\([^\n]*\)\s*\}\s*try await verifyReleaseSignature\(manifest\)/);
  assert.match(channel,
    /try await verifyReleaseSignature\(manifest\)\s*try acceptVerifiedSequence\(manifest\.sequence,\s*for: \.channel\(channel\)\)/);
  assert.equal((channel.match(/\bacceptVerifiedSequence\(/g) ?? []).length, 1);
  assert.match(signature,
    /if !OTASignatureVerifier\.verifyManifest\(manifest,\s*keys: effectiveKeys\(\)\)\s*\{\s*throw OTAError\.signatureInvalid\s*\}/);
  assert.doesNotMatch(signature, /\b(?:acceptVerifiedSequence|recordSequence)\(/);
  assert.doesNotMatch(client, /checkSequence\(manifest\.sequence\)/);
  const store = ota('OTAStore.swift');
  assert.match(store, /"channel\.\\\(channel\.rawValue\)"/);
  assert.match(store, /return max\(legacy, current\)/);
  assert.match(store, /lock\.lock\(\); defer \{ lock\.unlock\(\) \}\s*guard sequence >= 0, sequence >= highestSeenSequence\(for: stream\)/);
});
