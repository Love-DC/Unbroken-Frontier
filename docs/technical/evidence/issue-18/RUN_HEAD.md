# Issue #18 / same-priority path cost ranking — run head

**Branch:** `feat/issue-18-path-cost-ranking`
**Base:** `origin/main` `fb69f8c` (merge of PR #17)
**Code + tests commit (head of the evidence):** `2449ba087a5a40fb3064367251b98c6b6ee6e548` (`2449ba0`)

Every log and JSON report in this directory was produced from `2449ba0` on a
clean working tree. The only commits after it are documentation-only (this file,
`issue-18-path-cost-ranking.md`, `pr_description.md`, and the index updates); the
PR head from GitHub is authoritative.

Engine: Godot Engine `v4.7.2.stable.official.ed1daf0bf` (Windows 10)
Binary: `D:/工具/Godot_v4.7.2-stable_win64_console.exe`
Working directory: `E:/Unbroken-Frontier/maaack's-game-template`
Evidence dir: `E:/Unbroken-Frontier/docs/technical/evidence/issue-18`

Every log ends with `exit=<code> cmd=<args>`.

## Exact commands and results

Order matters only for the first four: `full` writes the `work_a` and `work_bad`
slots that `verify` / `broken` read back from a separate process.

| # | Suite | Command | Result | Log |
|---|---|---|---|---|
| 1 | SDD-01 full | `--headless --path . res://scenes/dev/autonomous_work_test.tscn -- --uf-work-mode=full` | `ok=true passed=75/75` | `sd01_full.*`, `sd01_full_report.json` |
| 2 | SDD-01 cold start | `… autonomous_work_test.tscn -- --uf-save-slot=work_a --uf-autoload-save --uf-work-mode=verify` | `ok=true passed=5/5` | `sd01_verify.*`, `sd01_verify_report.json` |
| 3 | SDD-01 broken slot | `… autonomous_work_test.tscn -- --uf-save-slot=work_bad --uf-autoload-save --uf-work-mode=broken` | `ok=true passed=4/4` | `sd01_broken.*`, `sd01_broken_report.json` |
| 4 | SDD-01 duplicate ids | `… res://scenes/dev/autonomous_work_duplicate_test.tscn -- --uf-work-mode=dup` | `ok=true passed=2/2` | `sd01_dup.*`, `sd01_dup_report.json` |
| 5 | HUD screenshots (graphical) | `--path . res://scenes/dev/autonomous_work_test.tscn -- --uf-work-mode=shot --uf-mvp-hud --uf-work-shot-prefix=<evidence dir>/sd01_` | `ok=true passed=7/7` | `sd01_shot.*`, `sd01_shot_report.json`, `sd01_dispatch.png`, `sd01_working.png`, `sd01_mining_off.png`, `sd01_ranking_incomplete.png` |
| 6 | MVP-01 | `--headless --path . res://scenes/dev/colony_exploration_test.tscn -- --uf-mvp-auto` | `ok=true checks=31` | `mvp01_auto.*` |
| 7 | SimulationClock | `--headless --path . res://scenes/dev/simulation_clock_test.tscn -- --uf-clock-mode=full` | `ok=true passed=27/27` | `clock_full.*` |
| 8 | Navigation | `--headless --path . res://scenes/dev/navigation_test.tscn --` | `ok=true passed=31/31` | `nav_full.*` |
| 9 | MVP-02A persistence | `--headless --path . res://scenes/dev/persistence_test.tscn -- --uf-persist-mode=full --uf-mvp-speed=2400` | `ok=true passed=174/174` | `mvp02a_persist.*` |
| 10 | MVP-02B ore loop | `--headless --path . res://scenes/dev/ore_loop_test.tscn -- --uf-ore-mode=full --uf-save-slot=mvp02b_ore --uf-mvp-speed=2400` | `ok=true passed=148/148` | `mvp02b_ore.*` |
| 11 | MVP-02C-A research | `--headless --path . res://scenes/dev/building_research_test.tscn -- --uf-02c-mode=full --uf-save-slot=mvp02c_a --uf-mvp-speed=2400` | `ok=true passed=166/166` | `mvp02c_a.*` |

Total: **670 assertions**, all passing (93 of them are the SDD-01 suites:
75 + 5 + 4 + 2 + 7).

## What changed in this sweep (review round 3)

`full` grew from 70 to 75 checks and `shot` from 5 to 7. Nothing was removed.

| Check | What it proves |
|---|---|
| `approach_cell_prefers_cheaper_path` | The octile-nearest interaction cell `(3,5)` is reachable but costs `5.00`; the cell probed *later*, `(3,6)`, costs `4.00` and is the one chosen (`cost=4.00`, `goal=(3,6)`) |
| `approach_probe_compares_costs` | That choice needed `calls=3`; a first-success search stops at `calls=1` |
| `ranking_incomplete_after_partial_measure` | 10 veins, one colonist: `samples=6 unmeasured=4 incomplete=1`, and the note is `ranking incomplete: path call budget exhausted` |
| `assigned_keeps_ranking_incomplete` | The colonist that *did* get a measured candidate (`cost=1.41`, `state=moving to work`) still carries the flag — the assignment does not clear it |
| `partial_ranking_stats_explicit` | `work_dispatch_stats()` reports the same text (`calls=6 cap=12`), so the diagnostic is machine-readable, not only a HUD string |
| `shot_ranking_incomplete_visible` (shot) | The HUD line reads `moving to work mine (2,2) [ranking incomplete: path call budget exhausted]` while working |
| `shot_ranking_incomplete` (shot) | The image `sd01_ranking_incomplete.png` is the visual record of that line |

`approach_probes_are_charged` was tightened rather than changed in intent: it used
to assert the literal `calls == 2` of the first-success implementation. It now
asserts `samples == 1`, `calls > samples` and `calls <= 4` — i.e. every probed
cell is its own `find_path()` call and the window still bounds it. It reports
`calls=3 samples=1` on this fixture.

## A/B checks of the new assertions

Two independent reversions, each run against the full 75-check suite:

| Reversion | Result | Failing checks |
|---|---|---|
| `_plan_adjacent()` returns the first reachable cell again (pre-Issue-18 behaviour) | `ok=false passed=73/75` | `approach_cell_prefers_cheaper_path` (`goal=(3, 5) want=(3, 6) cost=5.00`), `approach_probe_compares_costs` (`calls=1`) |
| `_assign_work()` clears `_ranking_incomplete` for the colonist it assigns | `ok=false passed=72/75` | `ranking_incomplete_after_partial_measure`, `assigned_keeps_ranking_incomplete`, `partial_ranking_stats_explicit` |

Both reversions were reverted before the evidence run; the logs in this
directory are from the restored tree at `2449ba0`.

### Note on the numbers from the previous round

The earlier A/B (replacing `sort_by_path_cost()` with the measured order) was run
on the **69-check** set that existed at that moment and reported `69/69`. The
final suite of that round was **70/70**: `unreachable_candidate_keeps_reason`, the
70th check, was added *after* that A/B, which is why the two numbers differ. That
A/B failed exactly the three cost checks (`65/68` on the 68-check set that
preceded the 69th). Neither number is the current total: this round's suite is
**75/75**, and its own A/B results are the two rows above.

## Notes on the stderr files

- `sd01_full.stderr.log`, `sd01_broken.stderr.log`
  `ERROR: [WorldSave:work_bad] load failed: work_settings is invalid: …`
  Deliberate: the suite writes a hand-made invalid payload and asserts the load
  is refused.
- `sd01_dup.stderr.log`
  `ERROR: [ColonyExploration] duplicate colonist id(s): ["dup-worker"]; …`
  Deliberate: duplicate ids must block dispatch.
- `clock_full`, `mvp02a_persist`, `mvp02b_ore`, `mvp02c_a` stderr
  Their own negative fixtures (`clock_bad`, `mvp02a_fail`, `mvp02b_corrupt`,
  `mvp02c_a_reject`) print `push_error` on purpose.
- `mvp01_auto`, `nav_full`, `sd01_verify`, `sd01_shot` stderr
  Only `ERROR: Capture not registered: 'beehave'.` — pre-existing engine/plugin
  teardown noise, unrelated to this task.

## Harness notes for reviewers

- `verify` and `broken` **must** be started with `--uf-save-slot` +
  `--uf-autoload-save`; without them the scene starts a fresh default slot and
  the cold-start assertions fail by construction.
- The `shot` mode needs a rendered window; headless runs cannot capture it.
- `work_dispatch_stats()` reports, for the most recent pass, `path_calls`,
  `cost_samples`, `path_budget` and `unmeasured` (candidates left without a
  probe because the budget ran out), plus `ranking_incomplete` (how many
  colonists currently hold the flag) and `ranking_reason` (the flag text).
- `work_report()` rows carry `cost` (`-1.0` when the row has no automatic
  assignment) and `ranking` (the flag text, `""` when the last ranking was
  complete). The HUD prints `ranking` next to `reason`, which is why a working
  colonist can show both a job and `[ranking incomplete: …]`.
- A mining candidate's approach cell is now chosen by measured cost, so a
  `cost` value is the cheapest probed interaction cell, not the first reachable
  one. `estimate_cost()` is used only to order probes and as an admissible lower
  bound for the early exit.
