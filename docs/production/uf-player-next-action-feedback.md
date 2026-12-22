# Player next-action feedback, observed normal colony play

This update proposes two display-only improvements on the existing authority:
- A worker who stopped because a specific job category was turned off shows
  the localized job name and "off", instead of an untranslated diagnostic.
- A visible sheltered bed without a completed floor bonus explains the next
  existing build-menu action and its configured benefit. The hint vanishes
  when the room has the bonus. No extra room scan, floor placement or cost.

## Normal-play findings that still need a domain projection

Cloud Godot 4.7.2, normal menu, one save on the #1030 physiology successor:
real wood and food storage, cooking, four planks transported into a large
storage blueprint, successive harvest, warehouse-plan research, plank reserve
selection 4 then 8. The original playthrough is not the later combined head.

1. **Food on the ground stays unhauled because the only food bin is full.**
   Actual 60/60 (56 berries and 4 meals); a wood-storage building still had
   134 space but did not accept food. The next 13 berries at the farm could
   not be moved, and inspecting the pile did not tell the player why. A
   second food bin built with real wood received all 13 berries automatically
   within three simulation seconds of completion, without another haul order.

   Domain ownership: existing ColonyState.can_accept_storage,
   _haul_candidates, ordinary storage policies and ground storage zones.
   Request a reason from existing bounded hauling attribution for a selected
   known visible pile only, indicating unavailable compatible destination
   space when that fact is established. Don't call it full if there is a
   usable other destination, a policy mismatch, a pause, a claim, or unknown
   availability. Do not add UI inventory/route calculations or a scan. The
   existing per-bin report or blueprint shortage report is not a proof about
   this selected pile. Preserve automatic recovery when a destination opens.

2. **The wood-reserve target is missing from the left inspector.** A real
   research table (six logs) unlocks stock planning; the context menu accepted
   the wood reserve (four, then eight planks), but the inspector continued to
   call it an unrestricted continuous order. The saved building's existing
   output_reserve {item,target} is the authority. The inspection projection
   already reads that record but doesn't expose its reserve mode. Forward it
   instead of recomputing stock, and display the existing localized plank
   reserve target. The special cooked-meal presentation must remain intact.
   The observed successful change to 8 is not by itself evidence of automatic
   restocking.

These are requests for the existing shared-core owner, not new UI heuristics.
No shared controller, resource rules, save format or routing changes are
included here. No native Windows or public CI result is claimed.
