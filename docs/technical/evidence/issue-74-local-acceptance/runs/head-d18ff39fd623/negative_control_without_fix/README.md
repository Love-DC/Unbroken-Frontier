# Negative control: the same suite with the fix reverted

This folder proves the new assertions actually bite. It is not a failed
acceptance run; it is the intentional "before" half of the pair.

Procedure (2026-12-09, same machine, same Godot binary, same isolated APPDATA
harness as the parent folder):

1. Working tree at `d18ff39` with the fix present.
2. `git checkout -- godot/scripts/world/colony_state.gd` — removes only the
   seven added decode lines, keeps the new tests in `storage_driver.gd`.
3. Run `storage_full` unchanged.
4. Restore the fix (`git apply`) and re-run the same suite; that run is the
   parent folder's `storage_full.*`.

Result without the fix:

```
[UF_SUITE_RESULT] suite=storage_full total=85 passed=81 failed=4 ok=false
[FAIL] unaccepted_ore_iron_rejected
[FAIL] unaccepted_food_berry_rejected
[FAIL] pollution_decode_rejected
[FAIL] pollution_state_unchanged
exit=1
```

Result with the fix (parent folder):

```
[UF_SUITE_RESULT] suite=storage_full total=85 passed=85 failed=0 ok=true
exit=0
```

`v6_roundtrip_keeps_wood` passes in both runs on purpose: it is the positive
control that keeps the accepted `wood.log` shape honest.

Files: `storage_full.stdout.log` (assertions), `storage_full.exit` (process
exit code), `storage_full.cmdline.txt` (exact command line),
`storage_full.appdata.txt` (per-process APPDATA), `failures.txt`.
