# Storage and reserve controls observed during normal colony development

Two player commands had concrete misleading outcomes, reproduced against the
existing integrated product during ordinary food/wood economy review.

1. A mixed food bin had its automatic intake paused via the normal menu.
   Berries and meals stopped, but a resident's raw meat was still assigned
   to it and deposited through the normal worker arrival transaction. The
   single shared automatic-storage predicate incorrectly depended on whether
   the cargo could be directly eaten. The food bin's existing pause state is
   the authority: remove that nutrition condition. Candidate selection and
   arrival already consume the same predicate. Other intake modes, manual
   transfers, physical storage capacity/accepted items, and withdrawals of
   existing food stay governed by their existing rules.
2. The player researched Stock Planning and chose the existing wood reserve
   target4 then8. The game actually restored stock from7 to8 after real
   construction, but left inspection mislabeled the order as continuous.
   Forward the already-read visible building's persisted output_reserve
   record to its existing production presentation. The inspector shows the
   translated target and existing work state, without counting inventories,
   inferring whether the reserve is met, or making a second domain query.
   The existing meal reserve and personal cooking views are unchanged.

Cloud isolated Godot 4.7.2 controlled scenario with actual food-bin menu,
a physical carried-meat fixture and actual worker simulation: previous exact
parent failed the pause check (four earlier setup/management checks passed);
candidate retains the meat while paused and actually deposits exactly that
one unit after the player resumes. Mixed/meals-only are still distinct.
The same test uses the existing workshop reserve start/change menu after
the real controlled research ledger unlock: inspecting target4 then8 shows
both correct values and no unrestricted continuous label. Nine checks passed.
This fixture is not a fresh natural hunting playthrough; natural hunting
and the actual 7-to-8 plank reserve loop were independently observed earlier.

The actual full-food-bin reason for a selected ground harvest is still a
separate domain-attribution request. Do not infer it just because a particular
bin is full. No new manager, storage ledger, schedule, pathfinding rule,
save compatibility or dictionary of duplicate item IDs. No native Windows or
public CI claim. Revert the two tightly bounded existing controller clauses,
the presentation branch and corresponding test.
