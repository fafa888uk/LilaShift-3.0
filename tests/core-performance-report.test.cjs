// SPDX-License-Identifier: GPL-3.0-only
'use strict';

const assert = require('node:assert/strict');
const test = require('node:test');
const { compare } = require('../scripts/compare-core-performance.cjs');

// Synthetic fixtures for the report code, not measured performance.
const run = (sha, samples) => ({
  source: 'physical-device', sha: sha.repeat(40),
  conditions: { device: 'fixture', os: 'fixture', buildMode: 'Profile', refreshMode: 'system',
    workload: 'fixture', network: 'fixture', power: 'fixture' },
  metrics: { launch: { unit: 'ms', samples, evidence: 'synthetic-fixture.trace' } },
});

test('uses the median without mutating the samples', () => {
  const baseline = run('a', [1000, 50, 120, 100, 80]);
  const candidate = run('b', [50, 70, 75, 140, 65, 70]);
  const [result] = compare(baseline, candidate);
  assert.equal(result.baselineMedian, 100);
  assert.equal(result.candidateMedian, 70);
  assert.equal(Math.round(result.candidateChangePercent), -30);
  assert.equal(result.candidateWorst, 140);
  assert.equal(result.absoluteChange, -30);
  assert.equal(result.baselineP95, 1000);
  assert.equal(result.candidateP95, 140);
  assert.deepEqual(baseline.metrics.launch.samples, [1000, 50, 120, 100, 80]);
});

test('does not invent a relative percentage for a zero baseline', () => {
  const [result] = compare(run('a', [0, 0, 0, 0, 0]), run('b', [0, 0, 0, 1, 0]));
  assert.equal(result.candidateChangePercent, null);
  assert.equal(result.candidateWorst, 1);
});

test('rejects incomplete or incomparable evidence', () => {
  const baseline = run('a', [1, 2, 3, 4, 5]);
  const initial = run('b', [1, 2, 3, 4, 5]);
  assert.throws(() => compare(baseline, { ...initial, source: 'simulator' }), /physical-device/);
  assert.throws(() => compare(baseline, { ...initial, conditions: { ...initial.conditions, network: 'other' } }), /network/);
  assert.throws(() => compare(baseline, run('b', [1, 2, 3])), /five samples/);
  assert.throws(() => compare(baseline, { ...initial, metrics: { memory: initial.metrics.launch } }), /names must match/);
});
