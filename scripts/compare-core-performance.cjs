// SPDX-License-Identifier: GPL-3.0-only
'use strict';

const { readFileSync } = require('node:fs');

const conditions = ['device', 'os', 'buildMode', 'refreshMode', 'workload', 'network', 'power'];

function median(values) {
  const sorted = [...values].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  return sorted.length % 2 ? sorted[mid] : sorted[mid - 1] / 2 + sorted[mid] / 2;
}

function percentile95(values) {
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.ceil(sorted.length * 0.95) - 1];
}

function compare(baseline, candidate) {
  for (const run of [baseline, candidate]) {
    if (run.source !== 'physical-device' || !/^[a-f0-9]{40}$/i.test(run.sha)) {
      throw new Error('Both runs must be labeled physical-device with full commit SHAs.');
    }
    if (!run.metrics || !Object.keys(run.metrics).length) throw new Error('Missing metrics.');
  }
  if (baseline.sha.toLowerCase() === candidate.sha.toLowerCase()) throw new Error('Provide two different commits.');
  for (const key of conditions) {
    const value = baseline.conditions?.[key];
    if (typeof value !== 'string' || !value.trim() || candidate.conditions?.[key] !== value) {
      throw new Error('Missing or mismatched conditions: ' + key);
    }
  }
  const keys = Object.keys(baseline.metrics).sort();
  const candidateKeys = Object.keys(candidate.metrics).sort();
  if (keys.length !== candidateKeys.length || keys.some((name, index) => name !== candidateKeys[index])) {
    throw new Error('Metric names must match; do not silently omit a scenario.');
  }
  return keys.map(name => {
    const a = baseline.metrics[name], b = candidate.metrics[name];
    if (typeof a?.unit !== 'string' || !a.unit.trim() || a.unit !== b?.unit) {
      throw new Error('Missing or mismatched units: ' + name);
    }
    for (const entry of [a, b]) {
      if (!Array.isArray(entry.samples) || entry.samples.length < 5 ||
          !entry.samples.every(value => Number.isFinite(value) && value >= 0) ||
          typeof entry.evidence !== 'string' || !entry.evidence.trim()) {
        throw new Error('Each metric needs at least five samples and an evidence reference: ' + name);
      }
    }
    const before = median(a.samples), after = median(b.samples);
    return {
      name, unit: a.unit, baselineMedian: before, candidateMedian: after,
      absoluteChange: after - before,
      candidateChangePercent: before > 0 ? (after / before - 1) * 100 : null,
      baselineP95: percentile95(a.samples), candidateP95: percentile95(b.samples),
      candidateWorst: b.samples.reduce((maximum, value) => Math.max(maximum, value), 0),
      baselineRuns: a.samples.length, candidateRuns: b.samples.length,
      baselineEvidence: a.evidence, candidateEvidence: b.evidence,
    };
  });
}

if (require.main === module) {
  try {
    if (process.argv.length !== 4) throw new Error('Usage: node scripts/compare-core-performance.cjs baseline.json candidate.json');
    const [baseline, candidate] = process.argv.slice(2).map(file => JSON.parse(readFileSync(file, 'utf8')));
    console.log(JSON.stringify({ baseline: baseline.sha, candidate: candidate.sha, comparisons: compare(baseline, candidate) }, null, 2));
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}

module.exports = { compare };
