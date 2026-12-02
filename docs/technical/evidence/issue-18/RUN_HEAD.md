# Issue #18 / same-priority path cost ranking — run head

**Branch:** `feat/issue-18-path-cost-ranking`
**Base:** `origin/main` `fb69f8c` (merge of PR #17)
**Code + tests commit (head of the evidence):** `1c64705b7d12e5e32baca22110f61bd4ad55dc3c` (`1c64705`)

Every log and JSON report in this directory was produced from `1c64705` on a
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
| 1 | SDD-01 full | `--headless --path . res://scenes/dev/autonomous_work_test.tscn -- --uf-work-mode=full` | `ok=true passed=70/70` | `sd01_full.*`, `sd01_full_report.json` |
| 2 | SDD-01 cold start | `… autonomous_work_test.tscn -- --uf-save-slot=work_a --uf-autoload-save --uf-work-mode=verify` | `ok=true passed=5/5` | `sd01_verify.*`, `sd01_verify_report.json` |
| 3 | SDD-01 broken slot | `… autonomous_work_test.tscn -- --uf-save-slot=work_bad --uf-autoload-save --uf-work-mode=broken` | `ok=true passed=4/4` | `sd01_broken.*`, `sd01_broken_report.json` |
| 4 | SDD-01 duplicate ids | `… res://scenes/dev/autonomous_work_duplicate_test.tscn -- --uf-work-mode=dup` | `ok=true passed=2/2` | `sd01_dup.*`, `sd01_dup_report.json` |
| 5 | HUD screenshots (graphical) | `--path . res://scenes/dev/autonomous_work_test.tscn -- --uf-work-mode=shot --uf-mvp-hud --uf-work-shot-prefix=<evidence dir>/sd01_` | `ok=true passed=5/5` | `sd01_shot.*`, `sd01_shot_report.json`, `sd01_dispatch.png`, `sd01_working.png`, `sd01_mining_off.png` |
| 6 | MVP-01 | `--headless --path . res://scenes/dev/colony_exploration_test.tscn -- --uf-mvp-auto` | `ok=true checks=31` | `mvp01_auto.*` |
| 7 | SimulationClock | `--headless --path . res://scenes/dev/simulation_clock_test.tscn -- --uf-clock-mode=full` | `ok=true passed=27/27` | `clock_full.*` |
| 8 | Navigation | `--headless --path . res://scenes/dev/navigation_test.tscn --` | `ok=true passed=31/31` | `nav_full.*` |
| 9 | MVP-02A persistence | `--headless --path . res://scenes/dev/persistence_test.tscn -- --uf-persist-mode=full --uf-mvp-speed=2400` | `ok=true passed=174/174` | `mvp02a_persist.*` |
| 10 | MVP-02B ore loop | `--headless --path . res://scenes/dev/ore_loop_test.tscn -- --uf-ore-mode=full --uf-save-slot=mvp02b_ore --uf-mvp-speed=2400` | `ok=true passed=148/148` | `mvp02b_ore.*` |
| 11 | MVP-02C-A research | `--headless --path . res://scenes/dev/building_research_test.tscn -- --uf-02c-mode=full --uf-save-slot=mvp02c_a --uf-mvp-speed=2400` | `ok=true passed=166/166` | `mvp02c_a.*` |

Total: 663 assertions, all passing (86 of them are the SDD-01 suites).

## What changed in this sweep

`full` grew from 62 to 70 checks. Ten checks are new or replaced:

| Check | What it proves |
|---|---|
| `cost_beats_key_when_nearer` | The nearer vein has the *larger* key and still wins (`cost=1.00`); key order would have picked the far one |
| `cost_orders_mining_and_research` | Equal priority, far vein vs. near bench: research wins (`cost=2.00`) |
| `cost_prefers_cheaper_source_either_way` | Mirror case: the vein next to the colonist beats the same bench (`cost=0.00`) |
| `priority_beats_cheaper_target` | A zero-cost vein at priority 2 loses to a farther research target at priority 1 |
| `cost_tie_falls_back_to_stable_key` | Two equidistant veins: `mine:4,2` wins, and a repeated dispatch picks it again |
| `approach_probes_are_charged` | One candidate whose closest approach cell is blocked: `calls=2 samples=1`, so probes are counted individually |
| `dispatch_path_calls_bounded` | 6 veins and 2 colonists: `calls=11 samples=11 cap=12` |
| `claimed_targets_cost_no_path_calls` | Already-reserved target: `first_calls=1 second_calls=0` |
| `unreachable_candidate_keeps_reason` | Every approach cell blocked: no claim, `calls=4`, and the HUD keeps `unreachable: target_blocked: dynamic` |

`same_priority_stable` was removed with them: it pinned the old "equal priority
means key order" rule, which is exactly what Issue #18 changes.

## A/B check of the new assertions

Returning the measured list without `sort_by_path_cost()` (i.e. the old key
order) makes the suite report `ok=false passed=65/68` (before the last check was
added), failing exactly:

```
[FAIL] cost_beats_key_when_nearer near_owner= far_owner=worker-a cost=7.41
[FAIL] cost_orders_mining_and_research research_owner= mining_owner=worker-a cost=6.83
[FAIL] cost_prefers_cheaper_source_either_way mining_owner= research_owner= cost=6.83
```

Restoring the sort returns `69/69`. The A/B run is not part of the logs in this
directory (they all come from the final commit); it is described here so the
assertions are not taken on trust.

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
- `work_dispatch_stats()` now reports `path_calls`, `cost_samples` and
  `path_budget` for the most recent pass. `work_report()` rows carry `cost`
  (-1.0 when the row has no automatic assignment). Those fields are what the
  three budget assertions read.
