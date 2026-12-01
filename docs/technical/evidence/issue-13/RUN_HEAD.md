Issue #13 / PR #14 run head mapping

PR: https://github.com/Love-DC/Unbroken-Frontier/pull/14
  state=open, merged=false, base=main
  base before work: 33c48b00eae006eb0c8f8c0b0dd273665fc2591f
  branch: feat/issue-13-simulation-clock

Initial implementation commit:
  e7de6b811a076060da3073c430a346596cda7982
Review-fix commit (code + tests + all evidence in this directory):
  ac47cdb4d38e1db6eeacea3afea19b455bcb2ee8
  short: ac47cdb

All formal runs in this directory were executed against ac47cdb after the six
counterproof edits (three original, three review-specific) were reverted.
No source or test edits were made after the final full/verify/regression runs.
Any commit after ac47cdb is documentation-only; the live PR head reported by
GitHub is the authoritative final SHA.

Test engine: Godot Engine v4.7.2.stable.official.ed1daf0bf (Windows 10)
Binary: D:/工具/Godot_v4.7.2-stable_win64_console.exe
Working directory: E:/Unbroken-Frontier/maaack's-game-template

Modes:
  simulation_clock_test.tscn -- --uf-clock-mode=full          27/27 (headless and graphical)
  simulation_clock_test.tscn -- --uf-clock-mode=verify \
    --uf-autoload-save --uf-save-slot=clock_a                  8/8 (separate process)

Expected stderr noise (intentional corrupt-save fixtures): "world_time is not
a number" from clock_bad, plus existing save corruption fixtures from the
MVP regressions. Counterproof failures are recorded separately in
review_counterproof.md and are NOT part of the formal logs.
