# Issue #42 / MVP-04A — eat-commit visibility gate (final HEAD evidence)

Everything in this folder was produced on the final commit of
`feat/issue-42-mvp04a-food-loop`:

| field | value |
|---|---|
| code HEAD | `e5088063f25cbc1d2a507fe2889c17de9ae0dbad` |
| previous HEAD (superseded) | `5119803d9cf43208127135434506051d9ab43584` |
| engine | Godot 4.7.2.stable.official.ed1daf0bf (`D:/工具/Godot_v4.7.2-stable_win64_console.exe`) |
| isolation | one `APPDATA` profile per suite (`E:\UF-issue42\.ufapp\gate*`) |

The logs one level up (`../headless_focus.log`, `../gui/`, …) belong to
`5119803` and are kept only as history; they are **not** reused as evidence for
this commit.

## What changed

`ColonyExploration._apply_eat_cycle()` runs from `work_cycle_finished`, which a
colonist emits inside `Colonist.simulate()`. `_process()` only recomputes the
vision union *after* `_advance_simulation()` returns, so at commit time the fog
still describes the previous frame. The old gate (`!= UNEXPLORED`) therefore let
a colonist consume live ground berries from a tile the fog only remembered.

The commit now calls the existing `FogController.refresh_visible()` first and
then requires the strict `ExplorationScript.VISIBLE` state. No new memory, no
new scheduler and no second vision implementation.

## Runs

| run | command | exit | result |
|---|---|---|---|
| focused food suite | `food_loop_test.tscn` | 0 | `FOOD_RESULT total=80 failed=0` |
| pre-food save at real start | `--uf-food-mode=legacy --uf-save-slot=food_legacy --uf-autoload-save` | 0 | `FOOD_LEGACY total=5 failed=0` |
| illegal food save | `--uf-food-mode=broken --uf-save-slot=food_broken --uf-autoload-save` | 0 | `FOOD_BROKEN total=3 failed=0` |
| new process reads the save | `--uf-food-mode=process --uf-save-slot=food_process --uf-autoload-save` | 0 | `FOOD_PROCESS total=5 failed=0` |
| GUI food loop | `--uf-food-mode=gui --uf-shot-prefix=…/commit-gate/gui/` | 0 | harvest + 3 frames, see below |
| 23-suite regression | `.uf-harness/regress.ps1` | 2 | `TOTAL=23 FAILED=3`, failing set identical to base |

Logs: `headless_focus.log`, `headless_legacy.log`, `headless_broken.log`,
`headless_process.log`, `gui_godot.log`, `regress.json` + `logs/`.

Pause is covered inside the focused suite (`_test_pause`: a paused frame neither
moves nor eats nor banks dispatch passes) and inside `persistence` (`178/178`).

### The two new checks

Focused suite, all green on this HEAD:

```
[PASS] arrival_commit_was_dispatched            claims={"eat:9,4":"Colonist0"}
[PASS] arrival_commit_walk_is_ready             tile=(7, 3) guard=4
[PASS] arrival_commit_starts_from_explored      state=1
[PASS] arrival_commit_eats_exactly_one_berry    berries=1 food=34.990
[PASS] arrival_commit_did_not_cancel_the_job    notes=[berry eaten]
[PASS] arrival_commit_released_the_reservation  claims={} state=2
[PASS] out_of_sight_target_was_reserved         {"eat:4,3":"Colonist0"}
[PASS] out_of_sight_commit_is_refused           food=9.997 claims={} notes=[not close enough to berries]
[PASS] out_of_sight_pile_stays_hidden_but_present  state=1 live=2
[PASS] blind_commit_target_was_reserved         {"eat:4,3":"Colonist0"}
[PASS] blind_commit_is_refused_by_the_fog_rule  food=9.997 target={} notes=[berry stack out of sight]
[PASS] blind_commit_leaks_no_live_stack         candidates=[] live=2 state=1
```

`arrival_commit_*` walks the real frame order: reservation while visible, then
the visible set is dropped without touching the colonist (the state a frame
boundary leaves behind), then a single `_advance_simulation()` must arrive,
finish the cycle and commit one berry. The tile is never marked visible by hand.

`blind_commit_*` is the case where only the fog rule can refuse: the colonist
stands on a diagonal neighbour of the pile inside a radius-1 circle, so the walk
guard passes and visibility is the only precondition left to fail. The live
chunk still holds both berries while the AI sees no candidate.

### Negative controls (prove the checks can fail)

| control | how | outcome |
|---|---|---|
| refresh removed | `_apply_eat_cycle` without `refresh_visible()` | exit 1, 3 failures: `arrival_commit_eats_exactly_one_berry` (berries=2 food=9.99), `…did_not_cancel_the_job` (`berry stack out of sight`), `…released_the_reservation` |
| pre-fix gate restored | `== UNEXPLORED` | exit 1, 2 failures: `blind_commit_is_refused_by_the_fog_rule` (food 10→35, `berry eaten`), `blind_commit_leaks_no_live_stack` (live 2→1) |

Logs: `negative_control_no_refresh.log`, `negative_control_old_rule.log`. Both
controls were reverted before the commit above.

## GUI evidence

`gui_godot.log` line 1 is the harvest that produced the pile — a real
`ChunkStreamer.harvest_plant()` call on a mature bush, not an injected stack:

```json
{"biomass_after":15.0,"biomass_before":20.0,"ground_count":5,"item_count":5,
 "item_type_id":"food.berry","items_committed":true,"ok":true,"roots":true,
 "species":2,"tile":[4,1]}
```

| frame | HUD | ground berries |
|---|---|---|
| `gui/01_eating.png` | 饱食 12%, 正在吃浆果 | 5 |
| `gui/02_after_first_berry.png` | 饱食 37% | 4 |
| `gui/03_after_second_berry.png` | 饱食 30% | 3 |

Frames are captured in-engine (`get_viewport().get_texture()`), not with
`PrintWindow`, so what is on disk is the frame the state line describes.

## Regression: same three failures as the base commit

`regress.json`: `head e508806…`, `total=23`, `failed=3`, 20 suites green
(`food_loop 80`, `plant_ecology 116`, `persistence 178/178`, `navigation 31/31`,
`autonomous 75/75`, `ground_items` is one of the three reds).

`comparison_final.json` compares the failing sets of the untouched base
`39377a3…`, the previous branch HEAD `a0db237…` and this HEAD:

| suite | base | this HEAD | identical names | identical detail |
|---|---|---|---|---|
| `art_scene` | 50 pass / 2 fail | 50 / 2 | yes | yes |
| `ground_items` | 48 / 3 | 48 / 3 | yes | yes |
| `placement` | 17 / 8 | 17 / 8 | yes | yes |

`introduced_by_this_branch = 0`. `/logs/*_clean.log` are plain stdout
redirections of the same three suites — the harness captures PowerShell output,
which mangles the Chinese error strings, so the readable copies are what the
comparison reads.

`compare_failing_sets.py` regenerates `comparison_final.json` from those logs and
the recorded base sets (names come from the logs, the verdict is computed);
`read_regress.py` prints `regress.json` (it is written with a BOM).
