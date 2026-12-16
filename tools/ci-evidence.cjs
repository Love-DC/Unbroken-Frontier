'use strict';

// Judge one named test gate at one exact SHA in the source repository.
// Inputs: GitHub REST run object (or null) and latest-attempt {jobs:[...]}.
// Do not use a separate CI repository's workflow SHA as the game source SHA.
function assess(run, jobs, gate, checkout, queriedAttempt) {
  const out = (state, reason) => ({ state, reason });
  if (!gate || !/^[0-9a-f]{40}$/.test(gate.sha) ||
      ![gate.job, gate.step].every(x => typeof x === 'string' && x.trim())) {
    throw new Error('Expected a full source SHA and exact job and step names');
  }
  if (!run) return out('unverified', 'no_run');
  if (run.head_sha !== gate.sha || !Number.isSafeInteger(run.id) || run.id < 1) {
    return out('unverified', 'wrong_run_or_source_sha');
  }
  if (run.status !== 'completed') return out('pending', 'run_not_completed');
  if (!Number.isSafeInteger(run.run_attempt) || run.run_attempt < 1) {
    return out('unverified', 'missing_run_attempt');
  }
  if (!checkout || checkout.sha !== gate.sha || checkout.run_id !== run.id ||
      checkout.run_attempt !== run.run_attempt) {
    return out('unverified', 'checkout_not_proven_for_exact_attempt');
  }
  if (queriedAttempt !== run.run_attempt) return out('unverified', 'jobs_query_attempt_mismatch');
  if (!Array.isArray(jobs)) return out('unverified', 'no_jobs');
  const matching = jobs.filter(x => x && x.name === gate.job && x.run_id === run.id &&
    (x.run_attempt === undefined || x.run_attempt === queriedAttempt));
  if (matching.length !== 1) return out('unverified', 'job_missing_or_ambiguous');
  const job = matching[0];
  if (job.status !== 'completed') return out('pending', 'job_not_completed');
  if (!Array.isArray(job.steps) || !job.steps.length) {
    return out('unverified', 'no_step_evidence');
  }
  const matches = job.steps.filter(x => x && x.name === gate.step);
  if (matches.length !== 1) return out('unverified', 'step_missing_or_ambiguous');
  const step = matches[0];
  if (step.status === 'completed' && step.conclusion === 'failure') {
    return out('failed', 'required_step_failed');
  }
  if (step.status !== 'completed' || step.conclusion !== 'success') {
    return out('unverified', 'required_step_did_not_pass');
  }
  if (run.conclusion !== 'success' || job.conclusion !== 'success') {
    return out('unverified', 'required_step_passed_but_workflow_not_green');
  }
  return out('passed', 'required_step_and_workflow_passed');
}

module.exports = { assess };

if (require.main === module) {
  const fs = require('node:fs');
  try {
    const [sha, job, step, runPath, jobsPath, checkoutPath] = process.argv.slice(2);
    if (!checkoutPath || process.argv.length !== 8) {
      throw new Error('Usage: node tools/ci-evidence.cjs FULL_SHA JOB STEP RUN.json JOBS.json CHECKOUT.json');
    }
    const read = path => JSON.parse(fs.readFileSync(path, 'utf8'));
    const jobsInput = read(jobsPath);
    const result = assess(read(runPath), jobsInput?.jobs, { sha, job, step }, read(checkoutPath), jobsInput?.queried_attempt);
    console.log(JSON.stringify(result));
    process.exitCode = { passed: 0, failed: 1, unverified: 2, pending: 3 }[result.state];
  } catch (e) {
    console.error(e.message);
    process.exitCode = 2;
  }
}
