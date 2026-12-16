# Actions evidence check

Run unit tests with Node 20+:
```sh
node --test tools/ci-evidence.test.cjs
```

For a workflow in this source repository, get the run and the jobs from its explicit attempt using GitHub's authenticated CLI:
```sh
gh api repos/Love-DC/Unbroken-Frontier/actions/runs/$RUN_ID > run.json
ATTEMPT=$(node -p "require('./run.json').run_attempt")
gh api "repos/Love-DC/Unbroken-Frontier/actions/runs/$RUN_ID/attempts/$ATTEMPT/jobs?per_page=100" > jobs.json
node tools/ci-evidence.cjs "$SOURCE_SHA" "$JOB_NAME" "$STEP_NAME" run.json jobs.json checkout.json
```
Use a workflow with at most one page of jobs, or combine all job pages first. Supply exact job and step names. The checker is for a completed gate on the GitHub run's own head SHA. A job without steps, a skipped test, or a green run from another revision is not proof. Exit codes: 0 (pass), 1 (required step failed; inspect logs for test failure vs infrastructure), 2 (unverified or bad input), 3 (pending). This checks a single named gate, not the complete game. It cannot establish coverage for the external Love-DC/CI workflow without separately verifying the requested private source SHA in that workflow's own evidence.

`checkout.json` must be emitted by the trusted workflow after checkout and downloaded from that same run attempt. Fields: numeric `run_id`, numeric `run_attempt`, and `sha` from `git rev-parse HEAD`. Do not fill it from the API or by hand. A PR merge-ref test remains valuable, but is not evidence for a separately named PR source SHA; use this checker only when the run head and tested checkout both match the requested SHA. An older attempt or absent artifact is unverified.
