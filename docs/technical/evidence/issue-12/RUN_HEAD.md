Issue #12 / SDD-09 navigation — PR #15 review-fix run head

PR: https://github.com/Love-DC/Unbroken-Frontier/pull/15 (open, linked to #12, not merged)
Branch: feat/issue-12-navigation
Base: origin/main a4cdb3a9746bd7954e6825207f08e80508bede93 (PR #14 already merged)

Review-fix commit (code + tests + evidence):
  fa6c7011f34e241c9eba72664c99e500eecdf15f
  short: fa6c701

Every formal log and JSON report in this directory was produced from this commit
on a clean working tree, after all three counterproof edits were reverted and
verified with md5sum. The only commits after it are documentation-only (this
file and pr_description.md); the PR's live head from GitHub is authoritative.

Engine: Godot Engine v4.7.2.stable.official.ed1daf0bf (Windows 10)
Binary: D:/工具/Godot_v4.7.2-stable_win64_console.exe
Working directory: E:/Unbroken-Frontier/maaack's-game-template

Exact commands (each log ends with "exit=<code> cmd=<args>"):

  navigation       --headless --path . res://scenes/dev/navigation_test.tscn
                                                            31/31
  navigation+gfx   --path . res://scenes/dev/navigation_test.tscn --
                   --uf-nav-shot-prefix=<evidence dir>/shot_  32/32 + screenshot
  clock full       --headless --path . res://scenes/dev/simulation_clock_test.tscn
                   -- --uf-clock-mode=full                    27/27
  clock verify     --headless ... --uf-clock-mode=verify --uf-autoload-save
                   --uf-save-slot=clock_a                      8/8 (separate process)
  clock full gfx   --path . ... -- --uf-clock-mode=full        27/27
  MVP-01 auto      res://scenes/dev/colony_exploration_test.tscn -- --uf-mvp-auto
  MVP-01 gfx       ... -- --uf-mvp-auto --uf-mvp-hud
  MVP-01 speed     ... -- --uf-mvp-default-speed
  MVP-02A          res://scenes/dev/persistence_test.tscn -- --uf-persist-mode=full
  MVP-02B          res://scenes/dev/ore_loop_test.tscn --
                   --uf-ore-mode=full --uf-save-slot=mvp02b_ore
  MVP-02C-A        res://scenes/dev/building_research_test.tscn --
                   --uf-02c-mode=full --uf-save-slot=mvp02c_a
  MVP-02C-A prep   ... -- --uf-02c-mode=prepare
  MVP-02C-A verify ... -- --uf-02c-mode=verify --uf-autoload-save
                   --uf-save-slot=mvp02c_a_restart
  broken x9        ... -- --uf-02c-mode=broken-start --uf-02c-broken=<kind>
                   --uf-autoload-save --uf-save-slot=mvp02c_a_broken
  core             tile_budget_test.tscn; test_chunk_core.gd;
                   test_save_roundtrip.gd --backend=native|vecs;
                   test_ecs_facade.gd --backend=native|vecs

Harness note: the first sweep of this round omitted --uf-save-slot for the
MVP-02B / 02C-A full modes, so the harness asserted slot=default once
(147/148 and 165/166). The suites expect their own slot names (mvp02b_ore,
mvp02c_a). Those runs were discarded, the arguments were corrected, and the
logs in this directory come from the corrected sweep. No product code changed
between the two sweeps.

Counterproof logs live in review/ and are deliberately failing runs from
temporary edits; they are NOT part of the formal results:

  review/counterproof_dynamic_key.log       27/31
  review/counterproof_query_lifecycle.log   29/31
  review/counterproof_diag_side.log         28/31
