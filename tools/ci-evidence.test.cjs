'use strict';

const assert = require('node:assert/strict');
const test = require('node:test');
const { assess } = require('./ci-evidence.cjs');

const sha = 'a'.repeat(40);
const gate = { sha, job: 'Verify', step: 'Run Godot regression' };
const run = { id: 7, run_attempt: 2, head_sha: sha, status: 'completed', conclusion: 'success' };
const step = { name: gate.step, status: 'completed', conclusion: 'success' };
const job = { name: gate.job, run_id: run.id, run_attempt: 2, status: 'completed', conclusion: 'success', steps: [step] };
const checkout = { sha, run_id: 7, run_attempt: 2 };
const cases = [
  ['green exact head', run, [job], 'passed'],
  ['no exact run', null, [], 'unverified'],
  ['green different head', {...run, head_sha: 'b'.repeat(40)}, [job], 'unverified'],
  ['queued', {...run, status: 'queued'}, [], 'pending'],
  ['failed without runner steps', {...run, conclusion: 'failure'}, [{...job, conclusion: 'failure', steps: null}], 'unverified'],
  ['job belongs to another run', run, [{...job, run_id: 8}], 'unverified'],
  ['previous run attempt does not certify retry', run, [{...job, run_attempt: 1}], 'unverified'],
  ['duplicate job', run, [job, job], 'unverified'],
  ['setup failed and test skipped', {...run, conclusion: 'failure'}, [{...job, conclusion: 'failure', steps: [{...step, conclusion: 'skipped'}]}], 'unverified'],
  ['required step itself failed', {...run, conclusion: 'failure'}, [{...job, conclusion: 'failure', steps: [{...step, conclusion: 'failure'}]}], 'failed'],
  ['other gate failed', {...run, conclusion: 'failure'}, [job], 'unverified'],
  ['step not visible', run, [{...job, steps: [{...step, name: 'Set up job'}]}], 'unverified'],
  ['job explicitly in progress', run, [{...job, status: 'in_progress'}], 'pending'],
];

for (const [name, r, jobs, state] of cases) {
  test(name, () => assert.equal(assess(r, jobs, gate, checkout, 2).state, state));
}
test('short SHA is not an exact target', () =>
  assert.throws(() => assess(run, [job], {...gate, sha: 'aaaaaaa'})));
test('missing checkout evidence is not green', () =>
  assert.equal(assess(run, [job], gate).reason, 'checkout_not_proven_for_exact_attempt'));
test('PR merge SHA is not proof the PR head ran', () =>
  assert.equal(assess(run, [job], gate, {...checkout, sha: 'b'.repeat(40)}).state, 'unverified'));
test('checkout from another attempt is not green', () =>
  assert.equal(assess(run, [job], gate, {...checkout, run_attempt: 1}).state, 'unverified'));
test('attempt-scoped REST jobs may omit run_attempt', () => {
  const { run_attempt, ...restJob } = job;
  assert.equal(assess(run, [restJob], gate, checkout, 2).state, 'passed');
});
test('unscoped or previous attempt response cannot pass', () => {
  const { run_attempt, ...restJob } = job;
  assert.equal(assess(run, [restJob], gate, checkout, 1).state, 'unverified');
  assert.equal(assess(run, [restJob], gate, checkout).state, 'unverified');
});
