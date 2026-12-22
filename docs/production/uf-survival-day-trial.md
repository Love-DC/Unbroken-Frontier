# Survival-day trial: duration, acceptance, and limits

Status: tuning candidate, not a merged or released gameplay guarantee. Base: main
`8fbf5aa94b9c3f6e3911ac65bcf69513101c85f5`; initial integrated test parent
`a045b1086e6fe852d2c1ec775f63509245934d76` (#1030). Delivery is stacked on
`f7ce9405f6555a80793967a43e00049fc3422337` (#1031) to keep the verified
production route and physiology trial on one integration line.

## Player problem

A visible day used to take 600 simulation seconds, while an initially full
resident took 21,600 seconds to seek food (36 visible days) and 45,000 seconds
to seek sleep (75 visible days). The first shelter and meal loop therefore
did not behave like a colony's daily rhythm in ordinary play.

## Single source and scope

- The existing simulation clock defines 600 seconds per colony day and 25
  seconds per colony hour; visual lighting reads the same constant.
- Satiety 100 at start; 80 points consumed per colony day. Two cooked meals
  of 40 points each balance an ordinary day (berries currently restore 25).
  The existing item definition registry owns nutrition. Automatic food search
  begins at 30, and the resident card warns at 15 or lower.
- Energy remains 100 at start, with the existing 25/85 rest hysteresis.
  Ordinary awake time uses the existing energy channel at 0.15 points/second,
  outdoor ground rest at 0.20, and bed rest at 0.30 before existing room
  modifiers. At the 25/85 steady-state thresholds this targets 16 awake
  colony hours and 8 bed hours. An initially full resident stays awake longer.
- Do not change crop/animal/ecology time, recipe duration, pathfinding,
  production, the public clock's raw elapsed seconds, work dispatch,
  storage rules, or save schema. The UI translates the existing readout; it
  never calculates eligibility, availability, or food reservations.
- No new save fields or compatibility aliases. Existing resident need values
  are preserved, but subsequent time consumes them at the new rates.

## Acceptance and observed evidence

The small deterministic day and health probes verify the explicit rates,
thresholds, clamps, and pause behavior including 30/60/120 fps and 1x/3x.
The complete Food and Rest drivers preserve 93 and 91 checks respectively.
Their original independent-process, legacy, and intentionally invalid-save
checks passed 13/13 and 15/15 with the shared test-only fixture page copy.
The five tests in the public CI Food profile were also executed locally:
farming 22/22, growing 14/14, cooking 20/20, dining 9/9, recovery 15/15.
These are local Godot runs, not public CI runs. After stacking the unchanged
six physiology production files onto #1031, cooking 20/20, recovery 15/15
and farming 22/22 also passed in the combined project. Longer natural-menu
playthroughs below ran against the initial #1030 parent, not the later
stacked product.
The changing-rate tests measure real simulated elapsed time, count actual
items, and check ownership instead of hard-coding old drain amounts.

Cloud Linux / Godot 4.7.2, reduced project and isolated fresh profiles;
viewport input events, not Windows native interaction or public CI:

1. Open from the normal menu, set a 3x speed and give ordinary commands for
   harvesting, wood, warehouse, stove and a finite four-meal order. Build a
   bed using the actual build menu. Opening: 42/42. No injected resident
   hunger, energy, inventory or time. The harness can place its camera.
2. At about 500 elapsed simulation seconds the residents choose rest; near
   525 seconds both seek food. One harvests/eats a natural berry, another
   consumes an actual stored meal. Both naturally wake at around 729.5 and
   803.1, release bed ownership and resume independent chop tasks.
3. Player F5 at 803.5. Close the process and Continue the same slot from the
   normal menu. Saved clock, resident needs and actual pantry quantities
   agree. Continue ordinary 3x: finite cooked meals decrease 2 -> 1 -> 0.
   Near 1128.2 the last meal is taken; the real context action orders four
   more. 10.6 simulated seconds later a new meal is stored, one berry is
   consumed and three orders remain. Actual cold/replenish 17/17.
4. Separate fresh colony: ordinary warehouse/stove completed, emergency
   foraging turned off through player controls, no accessible harvested or
   stored food and no queued cooking. At 750 elapsed seconds satiety hits
   zero and the existing starvation damage begins. Re-enable emergency
   foraging; two residents select separate natural berry bushes, eat and
   resume work. 35/35 and separate Continue 8/8. This is a recoverable policy
   shortage, not proof that an entire world has no edible plants.
5. Selected-resident warning changes at 16/15/14, clears when restored,
   removes stale state after selection changes, does not claim injury at
   zero, and suppresses for a dead resident. Controlled viewport 900x600
   and 1280x720 each 9/9. The warning is not yet a colony-wide alert.
6. Separate pure-time A/B sampled 49 active chunks across 111 x 0.25-second
   steps (including pause). Final world-time, ecology events and serialized
   chunk data matched; a controlled ordinary wood-plank work timer also
   matched. This is a narrow regression, not a long horizon ecology or
   native performance claim.

## Limits and rollback

Starvation damage retains its original raw-second rate; with shorter visible
days, injury/death pacing is not yet balanced to the new colony calendar.
The existing raw-rate health ledger was independently measured: after satiety
reaches zero, death takes roughly 75 colony days, and an eligible 200-second
night restores about 0.22 HP. Do not publish a balance claim. The existing
#166/#167 health owner must first resolve ordering across recovery/starvation
thresholds; adjust its time oracle to the new 600-second day before a separate
health-rate trial. No overlap is included here.
Shelter, food, health and larger long-run production/economy balance remain
to be evaluated; do not infer a finished RimWorld-like game from these
checks. No native Windows result or public CI result is claimed.

The six production files are the clock, light, food/rest configs, player
text and translations. The accompanying regression scripts are test-only.
The dedicated GUI showcases passed their three food and six rest behavioral
stages without a window. Neither PNG capture nor native display is claimed.
The ordinary foraging test originally failed after load because the fixture
disabled the real actor-location restore loop; waiting for that actual
restore passed 27/27. No product rule was changed for that fixture.
Revert this single independent commit to restore the prior tuning without
changing existing save schema or introducing a second set of game rules.

The separate three-colony-day endurance fixture now advances real 0.5-second
steps instead of skipping 900-second raw intervals. At draft preparation the
first colony day was observed (both ate one verified berry, minimum satiety
29.87); the full three-day result was still running. It is not a CI gate and
this draft does not claim its final result yet.
