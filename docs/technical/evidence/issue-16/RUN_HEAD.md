# Issue #16 / SDD-01 autonomous work — run head

**PR:** (open, linked to #16 and #12, not merged)
**Branch:** `feat/issue-16-autonomous-work`
**Base:** `origin/main` `26843e0c68cbb41c6dd221081b47e53319c7754b`
**Current code + tests commit (head of the evidence):** `d27ce8e` — third review
round: manual work now reports the navigation reason when its path cannot be
re-planned.
**Previous review-fix commit:** `22cd0bc` — unreachable work stops, manual targets
are reserved.
**Original code + tests commit:** `bf432259a395564401daf8883fe2f7a82f1217f6` (`bf43225`)

Every log and JSON report in this directory was produced from `d27ce8e` on a
clean working tree. The only commits after it are documentation-only (this file,
`issue-16-autonomous-work.md`, `pr_description.md`, and the index updates); the
PR head from GitHub is authoritative.

Engine: Godot Engine `v4.7.2.stable.official.ed1daf0bf` (Windows 10)
Binary: `D:/工具/Godot_v4.7.2-stable_win64_console.exe`
Working directory: `E:/Unbroken-Frontier/maaack's-game-template`
Evidence dir: `E:/Unbroken-Frontier/docs/technical/evidence/issue-16`

Every log ends with `exit=<code> cmd=<args>`.

## Exact commands and results

Order matters only for the first four: `full` writes the `work_a` and `work_bad`
slots that `verify` / `broken` read back from a separate process.

| # | Suite | Command | Result | Log |
|---|---|---|---|---|
| 1 | SDD-01 full | `--headless --path . res://scenes/dev/autonomous_work_test.tscn -- --uf-work-mode=full` | `ok=true passed=62/62` | `sd01_full.*`, `sd01_full_report.json` |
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

Total: 655 assertions, all passing (78 of them are the new SDD-01 suites).

## What changed in the manual-abort sweep

`full` grew from 56 to 62 checks. The 6 new ones cover the third review finding —
a manual order that cannot be re-planned used to lose its navigation reason,
because only the automatic release path consumed `take_abort_reason()`:

- `manual_path_failure_stops_work` — a manual mining order whose interaction cell
  is blocked leaves `working`, drops the manual reservation and is no longer
  reported as a manual job.
- `manual_path_failure_keeps_reason` — the HUD note contains both `work stopped`
  and the navigation status `target_blocked`.
- `manual_path_failure_no_ore` — the surface ore and the ground ore count are
  unchanged after more than one full work period.
- `manual_research_path_failure_stops_work`,
  `manual_research_path_failure_keeps_reason`,
  `manual_research_path_failure_no_progress` — the same three properties for a
  manual research order, with no research seconds credited.

The two `*_keeps_reason` checks were A/B verified: with the new
`take_abort_reason()` call removed, exactly those two fail and the note history
contains only `no work available`, which is the pre-fix behaviour. Every other
suite's number is unchanged (5 / 4 / 2 / 5 / 31 / 27 / 31 / 174 / 148 / 166).

## What changed in the review-fix sweep

`full` grew from 44 to 56 checks. The 12 new ones cover the two review findings:

- `path_failure_stops_work`, `path_failure_keeps_reason`, `path_failure_no_remote_ore`
  — a work path that cannot be re-planned ends the target, keeps the navigation
  reason for the HUD, and takes no ore.
- `remote_commit_refused` — a cycle that completes from the wrong tile is
  refused by the commit-time position check.
- `research_path_failure_stops_work`, `research_path_failure_no_progress` — the
  same rule for research, with no extra seconds credited.
- `manual_mining_reserves_target`, `manual_mining_no_double_claim`,
  `manual_target_released_for_auto` — a manual mining order reserves the tile;
  a second manual order is refused; cancelling frees it for the scheduler.
- `manual_research_reserves_target`, `manual_research_released_for_auto` — the
  same for a manual research order.
- `manual_preempts_auto` — a player order stops the other colonist (movement
  included) and releases its automatic reservation.

The other suites' numbers are unchanged (5 / 4 / 2 / 5 / 31 / 27 / 31 / 174 /
148 / 166), so their logs in this directory are from the same `22cd0bc` sweep.

## Notes on the stderr files

These `stderr.log` files are not clean, and that is expected:

- `sd01_full.stderr.log`, `sd01_broken.stderr.log`
  `ERROR: [WorldSave:work_bad] load failed: work_settings is invalid: …`
  Deliberate: the suite writes a hand-made invalid payload and asserts that the
  load is refused and the file is left byte-identical
  (`invalid_settings_fail_closed`, `broken_*`).
- `sd01_dup.stderr.log`
  `ERROR: [ColonyExploration] duplicate colonist id(s): ["dup-worker"]; automatic work dispatch disabled`
  Deliberate: the duplicate-id scene asserts that dispatch is blocked instead of
  two colonists sharing one reservation.
- `clock_full`, `mvp02a_persist`, `mvp02b_ore`, `mvp02c_a` stderr
  Same pattern: their own negative fixtures (`clock_bad`, `mvp02a_fail`,
  `mvp02b_corrupt`, `mvp02c_a_reject`) print `push_error` on purpose.
- `mvp01_auto`, `nav_full`, `sd01_verify`, `sd01_shot` stderr
  Only `ERROR: Capture not registered: 'beehave'.` — pre-existing engine/plugin
  teardown noise, present in the baseline MVP-02B/02C-A logs too, unrelated to
  this task.

## Harness notes for reviewers

- `verify` and `broken` **must** be started with `--uf-save-slot` +
  `--uf-autoload-save`; without them the scene starts a fresh default slot and
  the four/five cold-start assertions fail by construction. The first sweep of
  this round did exactly that and was discarded; the logs here come from the
  corrected commands. No product code changed between the two sweeps.
- The `shot` mode needs a rendered window; it captures the viewport after
  `RenderingServer.frame_post_draw`. Headless runs are not supported for it.
- The graphical shot run needed two harness fixes that are part of the commit:
  `_fresh()` now waits for the fixture chunks to actually be *active* (draining
  the streamer queue is not the same thing), and `_plant_ore_observed()` forces a
  fog refresh and waits until the memory agrees with the live tile. Before those
  fixes the fixture write was silently dropped in rendered runs, which is an
  environment difference, not a product defect.
