Issue #64 / UX-01 — world inspection and right-click context actions

Branch: fix/ux-01-world-inspection-context-actions
Base: origin/main aac4fc9c20de7555531aed4a97b6e0d6597bacb2

Test HEAD (exact code commit, clean tree at test time):
  4e34d8da72da5b467fb8cbac778684a0daa78afe
  short: 4e34d8d

This directory is a documentation-only commit after 4e34d8d. No Godot file
changed between the tested commit and this evidence commit.

Engine: Godot Engine v4.7.2.stable.official.ed1daf0bf (Windows)
Binary: D:/工具/Godot_v4.7.2-stable_win64_console.exe
Project: E:/Unbroken-Frontier-ux01/godot
Isolated APPDATA: E:/UF-ux01-iso/appdata (and separate subdirectories below)
User's normal saves were never used.

Exact commands (all with APPDATA set to the isolated directory):

  UX-01 headless
    Godot --headless --path <project> res://scenes/dev/ux01_test.tscn \
      -- --uf-ux01-mode=full
    exit=0  [UX01_RESULT] ok=true passed=50/50 mode=full

  UX-01 graphical + screenshots
    Godot --path <project> res://scenes/dev/ux01_test.tscn \
      -- --uf-ux01-mode=full \
      --uf-ux01-shot-prefix=E:/UF-ux01-iso/shots/ux01_
    exit=0  [UX01_RESULT] ok=true passed=57/57 mode=full

  Full MVP-03 acceptance (isolated APPDATA)
    Godot --headless --path <project> res://scenes/dev/acceptance_test.tscn \
      -- --uf-accept-mode=full
    exit=0  [MVP03_ACCEPT_RESULT] ok=true passed=33/33 mode=full
    repeated twice with fresh isolated APPDATA: 33/33, 33/33

  Correct-argument regression subset (isolated APPDATA)
    colony_exploration_test.tscn -- --uf-mvp-auto          31/31, exit=0
    player_hud_test.tscn                                    40/40, exit=0
    build_test.tscn                                         66/66, exit=0
    ore_loop_test.tscn -- --uf-ore-mode=full \
      --uf-save-slot=mvp02b_ore                            150/150, exit=0
    building_research_test.tscn -- --uf-02c-mode=full \
      --uf-save-slot=mvp02c_a                              201/201, exit=0
    persistence_test.tscn                                  178/178, exit=0
    camera_control_test.tscn                                57/57, exit=0
    acceptance_test.tscn -- --uf-accept-mode=full           33/33, exit=0
    ground_items_test.tscn -- --uf-items-mode=unit \
      --uf-head=<base sha>                                  48/51, exit=2
      (same 3 failures on unmodified origin/main; see baseline/)

Full code difference from base: ux01-code.patch (1523 lines).
Assertions, screenshots and limitations: TEST_EVIDENCE.md.
