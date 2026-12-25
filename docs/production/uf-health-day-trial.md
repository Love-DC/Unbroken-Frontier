# Health in colony-day time (trial, not a completed medical system)

The survival-day change made eating and sleep part of ordinary play, but
health still used raw 3,600-second prototype rates. In the 600-second visual
day, a fully healthy resident with zero satiety could survive roughly 75
colony days; a 200-second eligible night recovered only about 0.22 HP.

This independent data-only trial evaluates 25 HP loss per colony day of zero
food and 12 HP recovery per colony day of eligible, sufficiently nourished
rest. The existing health ledger still receives raw-hour-equivalent rates
derived from the same colony calendar. Four empty-food days can kill a
fully healthy resident; with initial satiety 100 and no intake the thresholds
add 1.25 days before damage starts. Two fully nourished 200-second rest
periods can recover one ordinary 8-HP injury.

No timing, attacking damage, individual treatment order, rescue, disease
system, path, bed eligibility or save fields are added or changed. Eating
one normal cooked meal from empty prevents starvation but does not meet
the existing strictly-greater-than-50 rest recovery food gate. Continued
feeding and actual rest are needed. Direct threat damage remains defined
by its existing subsystem.

## Verification and limits

Cloud Godot 4.7.2, isolated state or test profiles, no Windows/public CI:
- Existing health contract with the explicit new rates, bounds, actual
  recovery conditions and persistence: 33/33.
- Existing day-physiology thresholds, frame-rate/speed sampling and
  starvation at the new rate: 28/28.
- Existing controlled physical food recovery: 15/15. Four blocked pantries
  and one reachable food cache; actually consumed two real meals, then
  rested and healed from 98.71875 to 99.91875 HP and saved/reloaded.
- Long synthetic merged steps spanning recovery and starvation still use
  the existing health function. Its known ordering defect is unresolved
  (#166/#167), not rewritten or hidden by a new rule. The new rate trial
  targets ordinary 1x–3x frames; the separate owner must resolve the
  long-step ordering before considering the full tuning finished.
- Genuine fresh normal-menu colony on the #1034 product plus this trial:
  ordinary food bin and stove built with natural materials, emergency food
  gathering turned off through the existing player work panel. No active
  harvested/stored/carried food, not a claim that all natural berries were
  absent from the world. Both founders sought food at 525 elapsed simulation
  seconds; at 701.8 they still had 6.43 food and HP100. Food reached zero
  before finite health damage; the observed loss agreed with the new
  integral (max error below 0.000003). Re-enable existing emergency policy;
  two residents independently eat natural berries, both resume normal
  jobs at 755.5, minimum HP99.89167 (short recovery interval). F5 and a
  separate process Continue matched needs/HP/time and true policy.
  Actual 35/35 opening/recovery and 8/8 independent cold read; no injection,
  no native Windows display. This is a short recoverable starvation event,
  not a natural four-day-death observation.

This is a reversible data change trial, not a final balance prescription.
Revert HealthConfig and its specific numeric test changes if the pace is
unacceptable. Current save schema and existing explicit-damage mechanics
remain unchanged.
