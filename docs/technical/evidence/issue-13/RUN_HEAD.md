Issue #13 / PR #14 run head mapping

PR: https://github.com/Love-DC/Unbroken-Frontier/pull/14
  state=open, merged=false, base=main
  base before work: 33c48b00eae006eb0c8f8c0b0dd273665fc2591f
  branch: feat/issue-13-simulation-clock
  implementation commit (code + tests + evidence):
    e7de6b811a076060da3073c430a346596cda7982
  remote head after implementation push: e7de6b811a076060da3073c430a346596cda7982
  docs-only commit (SHA mapping): 128048c2a41229ff83bf7fb007505a40d2762f14
  final PR head: 128048c2a41229ff83bf7fb007505a40d2762f14

All formal runs in this directory were executed against e7de6b811a... after
the three counterproof edits were reverted; no source edits were made after
the final full/verify/regression runs.

Test engine: Godot Engine v4.7.2.stable.official.ed1daf0bf (Windows 10)
Binary: D:/工具/Godot_v4.7.2-stable_win64_console.exe
Working directory: E:/Unbroken-Frontier/maaack's-game-template

Modes:
  simulation_clock_test.tscn -- --uf-clock-mode=full          24/24 (headless and graphical)
  simulation_clock_test.tscn -- --uf-clock-mode=verify \
    --uf-autoload-save --uf-save-slot=clock_a                  8/8 (separate process)

Expected stderr noise (intentional counterproof fixtures and legacy rejection
fixtures): "world_time is not a number" from clock_bad, plus existing save
corruption fixtures from the MVP regressions.
