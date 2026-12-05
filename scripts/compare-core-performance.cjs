// SPDX-License-Identifier: GPL-3.0-only
'use strict';

const { readFileSync } = require('node:fs');

const conditions = ['device', 'os', 'buildMode', 'refreshMode', 'workload', 'network', 'power', 'thermal', 'locale'];
const p95Minimum = 20;
const minimum = 5;
const nonblank = value => typeof value === 'string' && value.trim().length > 0;

function median(values) {
  const sorted = [...values].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  return sorted.length % 2 ? sorted[mid] : sorted[mid - 1] / 2 + sorted[mid] / 2;
}

function percentile95(values) {
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.ceil(sorted.length * 0.95) - 1];
}

function summary(entry, name) {
  const samples = entry?.samples ?? [];
  if (!Array.isArray(samples) || samples.some(value => !Number.isFinite(value) || value < 0)) {
    throw new Error('Invalid numeric sample in ' + name);
  }
  const evidence = nonblank(entry?.evidence) ? entry.evidence : null;
  const usable = samples.length > 0 && evidence !== null;
  const enoughForP95 = usable && samples.length >= p95Minimum;
  return {
    unit: nonblank(entry?.unit) ? entry.unit : null,
    evidence, sampleCount: samples.length,
    median: usable ? median(samples) : null,
    p95: enoughForP95 ? percentile95(samples) : null,
    p95Status: enoughForP95 ? 'empirical-nearest-rank' : usable ? 'insufficient-samples' : 'not-measured',
    worst: usable ? samples.reduce((maximum, value) => Math.max(maximum, value)) : null,
  };
}

function comparisonIssues(baseline, candidate) {
  const issues = [];
  for (const run of [baseline, candidate]) {
    if (!run || !/^[a-f0-9]{40}$/i.test(run.sha)) throw new Error('Provide full commit SHAs for both runs.');
    if (run.metrics != null && (typeof run.metrics !== 'object' || Array.isArray(run.metrics))) {
      throw new Error('Metrics must be an object keyed by metric name.');
    }
  }
  if (baseline.sha.toLowerCase() === candidate.sha.toLowerCase()) throw new Error('Provide two different commits.');
  if (baseline.source !== 'physical-device' || candidate.source !== 'physical-device') {
    issues.push('Both sources must be labeled physical-device.');
  }
  for (const key of conditions) {
    const value = baseline.conditions?.[key];
    if (!nonblank(value) || candidate.conditions?.[key] !== value) issues.push('Missing or mismatched condition: ' + key);
  }
  return issues;
}

function compare(baseline, candidate) {
  const issues = comparisonIssues(baseline, candidate);
  const names = new Set([...Object.keys(baseline.metrics ?? {}), ...Object.keys(candidate.metrics ?? {})]);
  const keys = [...names].sort();
  return keys.map(name => {
    const a = Object.hasOwn(baseline.metrics ?? {}, name) ? baseline.metrics[name] : undefined;
    const b = Object.hasOwn(candidate.metrics ?? {}, name) ? candidate.metrics[name] : undefined;
    const before = summary(a, name), after = summary(b, name);
    const reasons = [...issues];
    if (a && b && (!before.unit || before.unit !== after.unit)) reasons.push('Missing or mismatched units.');
    const beforeScenario = a?.scenario ?? name, afterScenario = b?.scenario ?? name;
    const beforeMetric = a?.metric ?? name, afterMetric = b?.metric ?? name;
    if (a && b && (!nonblank(beforeScenario) || beforeScenario !== afterScenario ||
                   !nonblank(beforeMetric) || beforeMetric !== afterMetric)) reasons.push('Mismatched scenario or metric.');
    const absent = before.median === null || after.median === null;
    const tooFew = before.sampleCount < minimum || after.sampleCount < minimum;
    const status = absent ? 'not-measured' : reasons.length ? 'incomparable' : tooFew ? 'insufficient-samples' : 'comparable';
    if (absent) reasons.push('Both runs need real samples and an evidence reference.');
    else if (tooFew) reasons.push('At least five independent samples on both sides are required for deltas.');
    const valid = status === 'comparable';
    const absolute = valid ? after.median - before.median : null;
    const delta = valid && before.median > 0 ? (after.median / before.median - 1) * 100 : null;
    return {
      name, scenario: a ? beforeScenario : afterScenario, metric: a ? beforeMetric : afterMetric,
      unit: before.unit === after.unit ? before.unit : a && b ? null : before.unit ?? after.unit,
      status, reasons,
      baselineMedian: before.median, candidateMedian: after.median,
      absoluteChange: absolute, candidateChangePercent: Number.isFinite(delta) ? delta : null,
      baselineP95: before.p95, candidateP95: after.p95,
      baselineP95Status: before.p95Status, candidateP95Status: after.p95Status,
      baselineWorst: before.worst, candidateWorst: after.worst,
      baselineRuns: before.sampleCount, candidateRuns: after.sampleCount,
      baselineEvidence: before.evidence, candidateEvidence: after.evidence,
    };
  });
}

function buildReport(baseline, candidate) {
  const comparisons = compare(baseline, candidate);
  const describe = run => ({ sha: run.sha, version: run.version ?? null, source: run.source ?? null,
                             conditions: run.conditions ?? {} });
  return {
    baseline: baseline.sha, candidate: candidate.sha,
    baselineRun: describe(baseline), candidateRun: describe(candidate),
    status: comparisons.every(row => row.status === 'not-measured') ? 'not-measured'
      : comparisons.every(row => row.status === 'comparable') ? 'comparable' : 'not-fully-comparable',
    conditionIssues: comparisonIssues(baseline, candidate),
    comparisons,
  };
}

if (require.main === module) {
  try {
    const args = process.argv.slice(2);
    const strict = args[0] === '--strict';
    if (strict) args.shift();
    if (args.length !== 2) throw new Error('Usage: node scripts/compare-core-performance.cjs [--strict] baseline.json candidate.json');
    const [baseline, candidate] = args.map(file => JSON.parse(readFileSync(file, 'utf8')));
    const report = buildReport(baseline, candidate);
    console.log(JSON.stringify(report, null, 2));
    if (strict && report.status !== 'comparable') process.exitCode = 2;
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}

module.exports = { buildReport, compare };
