# run_regression.sh exit-code self-check (synthetic)

These transcripts verify the reworked `../run_regression.sh` exit-code handling,
**not** the game. No Godot test is run here: `BIN` points at a throw-away shell
script (`.workbuddy/tmp/fake_godot_pass.sh`, `fake_godot_fail.sh`) that prints
one line and exits with a chosen code.

| file | what it shows | result |
| --- | --- | --- |
| `regression_selfcheck_pass.log` | fake binary exits 0 for all 15 suites | `REGRESSION PASS: all 15 suites exited 0`, script exit 0 |
| `regression_selfcheck_fail.log` | fake binary exits 7 for the `nav_full` suite only | `[FAIL] nav_full exit=7`, summary row `FAIL nav_full exit=7`, `REGRESSION FAIL: 1 of 15 suites exited non-zero`, script exit 1 |

The per-suite stdout/stderr logs of these two runs are deliberately kept out of
the evidence tree (they live in `.workbuddy/tmp/selfcheck_*`) because they are
fake output. The real 15-suite run is in `regression/` and is the only Godot
evidence.

Reproduce:

```bash
EVD=docs/technical/evidence/issue-25/review_fix
BIN=$PWD/.workbuddy/tmp/fake_godot_pass.sh PROJ=$PWD/godot OUT=/tmp/sc_pass \
  bash docs/technical/evidence/issue-25/run_regression.sh; echo "exit=$?"
BIN=$PWD/.workbuddy/tmp/fake_godot_fail.sh PROJ=$PWD/godot OUT=/tmp/sc_fail \
  bash docs/technical/evidence/issue-25/run_regression.sh; echo "exit=$?"
```
