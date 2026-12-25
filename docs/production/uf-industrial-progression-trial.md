# First meaningful industrial progression trial

**Development save boundary (2026-12-22, owner decision):** this is an
unreleased development build. The owner approved explicitly allowing older
development test saves to become unreadable when tuning the game, rather
than creating compatibility aliases or dual rules. Retain older save files;
do not migrate or delete them. New saves made with this version must save,
exit and resume normally. A complete generator from the free prototype or
a research node finished at the old three/four/six-second requirement may
not satisfy the existing strict validation after this change. This is a
declared test-version boundary, not a change of save format.

Prior genuine normal-menu play reached storage, farming, research, iron and
deep copper mining, and a powered saw produced two planks from one log. This
revealed that earlier research required only a few seconds, and generators,
scanners and drills appeared complete and powered at the instant of placement.
This trial turns the existing prototypes into choices with real labor and
materials, not a new tech tree, inventory system or power manager.

## Tuning candidate (not final economy balance)

The existing calendar defines one colony day as 600 simulated seconds and
one colony hour as 25 simulated seconds. Research is credited as productive
work, not total wall time. Preserve existing prerequisites, manual-only stock
planning, and the existing sheltered-bench factor.

| Research | Old seconds | Trial working hours | Trial seconds |
|---|---:|---:|---:|
| Stock Planning | 6 | 2 | 50 |
| Deep Drilling | 3 | 4 | 100 |
| Ground-penetrating Scanner | 4 | 6 | 150 |

| Device | Required material | Construction seconds | Power |
|---|---|---:|---|
| Basic generator | 4 wood planks | 8 | supplies 12 |
| Underground scanner | 2 logs + 2 planks | 10 | consumes 6 |
| Deep drill | 3 planks + 1 iron ingot | 12 | consumes 8 |

Existing ArchitectMode creates ordinary blueprints; workers deliver materials
and complete construction using the single existing workflow. Keep wire free
for now and keep the no-fuel prototype rule visible in the generator inspector;
fuel, power simulation, ecology, routes, items and save logic do not change.

The surface iron mine and existing furnace are prerequisites for the drill's
iron ingot; no copper required before acquiring underground copper. With
three ore per ordinary surface cell in the observed normal game, a first
furnace (4 iron ore) plus first iron ingot (2 ore) requires finding more than
one cell. A 12-power generator cannot run the 6-power scanner and 8-power
drill at the same time: choose a single device while establishing the grid
or construct another source. These are intentional decisions, not new
capacity logic.

## Observed on this candidate

- Isolated fresh normal-menu game in Linux Godot 4.7.2, no injected materials
  or prebuilt structures: first meal, real wood storage/workshop; four
  individually produced boards (82.6, 88.6, 93.1, 97.6 simulated seconds)
  consumed one log each. The generator blueprint at 97.6 had 0/4 and no
  contribution to the grid. At 108.7 all four planks were delivered but it
  was still not complete. At 117.2 construction finished, supply=12/load=0.
  F5, exit and a separate process Continue from the actual menu: same two
  founders, device, paid bill, world time and power state. This proves
  construction and persistence, **not** a loaded consumer in this natural game.
- Controlled existing Godot power/assembly regressions checked the 4-plank
  bill, incomplete bill/partial work do not supply, actual scanner and
  drill material delivery before energizing, capacity/overload/disconnect,
  current research partial roundtrip and completed-device/research roundtrip.
  The ordinary industrial materials profile's surface ore/iron/reinforced
  storage path also passed locally. The old registry's missing built-in
  types and missing stock node were already stale on the previous parent;
  the updated registry checks the exact 27 built-ins, three research nodes
  and their actual configured costs. Local power unit 49/49, integrated
  construction/research/power 48/48, industrial materials 22/22, registry
  12/12 (old parent registry 9/12).
- **Unresolved existing CI-profile failures:** the public industry profile
  also calls the full historical building/research driver. Locally the
  original parent was 247/259 and the adjusted candidate 250/259; the nine
  remaining failed assertion names were already red on the original parent:
  unfinished floor reservation, missing stock-planning progress,
  exploration version, v1 resave version, architecture categories,
  structure rows, row bill, wall/door marker, and category switch.
  No further fixture edits or production changes were made to erase
  these failures. This is not an industry-public-CI pass or a merge-ready claim.
- Existing seven-step guide keeps the same real-action sequence and input
  bindings. The player-facing copy now prioritizes berry/wood gathering,
  food bin/stove/bed construction, 0=off/1=highest work priorities and
  the cooking order. New guide text checked in Godot without extending the
  tutorial state machine. Native layout not verified.
- Same new normal-menu save: research bench completed with six real logs at
  133.0. The player selected Deep Drilling, and its progress naturally reached
  25/100 at 158.2 and 50/100 at 183.2 without unlocking. F5, exit and a
  separate process Continue retained the clock and the 50/100 progress;
  the actual right-click menu showed 50%. The player continued the same
  research and reached 75 at 208.3 and 100 at 233.3. The ordinary build menu
  then exposed the drill; the scanner was still locked. F5 succeeded.
- Native Windows and public CI have not run. This is a balance trial, not
  the end of the game's economy. The further natural paid scanner/drill
  consumer flow has not been completed at draft creation; the controlled
  material and connected-grid regression is separate evidence.

Rollback: revert the single tuning commit's definitions and its corresponding
test expectations, using an appropriate fresh test save. No compatibility
aliases, alternate inventories or save reader changes are introduced.
