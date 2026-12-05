// SPDX-License-Identifier: GPL-3.0-only
'use strict';

const assert = require('node:assert/strict');
const test = require('node:test');
const { buildReport, compare } = require('../scripts/compare-core-performance.cjs');

// Synthetic fixtures for the report code, not measured performance.
const run = (sha, samples) => ({
  source: 'physical-device', sha: sha.repeat(40),
  conditions: { device: 'fixture', os: 'fixture', buildMode: 'Profile', refreshMode: 'system',
    workload: 'fixture', network: 'fixture', power: 'fixture', thermal: 'nominal', locale: 'zh-Hans' },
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
  assert.equal(result.baselineWorst, 1000);
  assert.equal(result.baselineP95, null);
  assert.equal(result.candidateP95, null);
  assert.equal(result.candidateP95Status, 'insufficient-samples');
  assert.deepEqual(baseline.metrics.launch.samples, [1000, 50, 120, 100, 80]);
});

test('does not invent a relative percentage for a zero baseline', () => {
  const [result] = compare(run('a', [0, 0, 0, 0, 0]), run('b', [0, 0, 0, 1, 0]));
  assert.equal(result.candidateChangePercent, null);
  assert.equal(result.candidateWorst, 1);
});

test('reports empirical nearest-rank P95 only with a sufficient sample count', () => {
  const samples = Array.from({ length: 20 }, (_, i) => 20 - i);
  const [result] = compare(run('a', samples), run('b', samples));
  assert.equal(result.baselineP95, 19);
  assert.equal(result.candidateP95Status, 'empirical-nearest-rank');
  assert.equal(result.baselineWorst, 20);
});

test('labels incomplete or incomparable evidence without producing deltas', () => {
  const baseline = run('a', [1, 2, 3, 4, 5]);
  const initial = run('b', [1, 2, 3, 4, 5]);
  const [simulator] = compare(baseline, { ...initial, source: 'simulator' });
  assert.equal(simulator.status, 'incomparable');
  assert.equal(simulator.candidateChangePercent, null);
  assert.match(simulator.reasons.join(), /physical-device/);
  const [network] = compare(baseline, { ...initial, conditions: { ...initial.conditions, network: 'other' } });
  assert.equal(network.status, 'incomparable');
  assert.match(network.reasons.join(), /network/);
  const [few] = compare(baseline, run('b', [1, 2, 3]));
  assert.equal(few.status, 'insufficient-samples');
  assert.equal(few.candidateRuns, 3);
  assert.equal(few.absoluteChange, null);
  const entries = compare(baseline, { ...initial, metrics: { memory: initial.metrics.launch } });
  assert.deepEqual(entries.map(row => row.name), ['launch', 'memory']);
  assert.ok(entries.every(row => row.status === 'not-measured' && row.candidateChangePercent === null));
  assert.equal(entries[0].candidateMedian, null);
});

test('keeps unmeasured scenarios out of comparisons and retains the input metadata', () => {
  const a = { ...run('a', []), version: '5.4.0', metrics: {} };
  const b = { ...run('b', []), version: '5.5.0', metrics: {} };
  const report = buildReport(a, b);
  assert.equal(report.status, 'not-measured');
  assert.equal(report.candidateRun.version, '5.5.0');
  assert.equal(report.candidateRun.conditions.device, 'fixture');
  assert.deepEqual(report.comparisons, []);
  b.metrics.requests = { unit: 'count', scenario: 'search', metric: 'requestCount', samples: [0, 0, 0, 0, 0] };
  const unmeasured = buildReport(a, b);
  assert.equal(unmeasured.status, 'not-measured');
  const [requests] = unmeasured.comparisons;
  assert.equal(requests.metric, 'requestCount');
  assert.equal(requests.candidateMedian, null, 'claimed samples without raw evidence are not measured');
  assert.equal(requests.status, 'not-measured');
  assert.throws(() => compare(a, run('b', [-1])), /Invalid numeric sample/);
});
