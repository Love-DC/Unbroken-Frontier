# Forest building visibility and CPU sync

Godot 4.7.2 on Windows, Compatibility OpenGL RX 6650 XT. The fixed seed 1412 GPU fixture uses real game layers, synthetic tile data and controlled visibility at 1280×720 and 4× zoom. This is a rendering test, not a normal playthrough. Set UF_ART_OUTPUT to a writable directory and run from the repository root.

    godot --path godot --resolution 1280x720 --script res://scripts/dev/forest_building_test.gd

Require [FOREST_RESULT] ok=true and no assertion or shader errors. A completed wall connects only to completed timber neighbours. The gap at bottom right remains open. Placing a two-cell research bench hides a tree and plant, completion removes the blueprint, demolition restores the original RGBA bytes exactly. The test also covers successful and rejected loads, fog and disconnection.

[Before and after removal](grove.png) · [Blueprint](plan.png) · [Completed](built.png)

## Isolated CPU benchmark

    godot --headless --path godot --script res://scripts/dev/building_view_bench.gd

Run the same script on b9c0f95 and this revision. Times in microseconds, one run per revision, five warmups and 120 samples per size. Includes building view process and foliage source handoff. Newly placed wall blueprints are cumulative, without resident chunks. No drawing, streaming, pathfinding or AI. The timer floor is approximately one microsecond. These numbers cannot establish gameplay FPS.

|Total|Added|Idle median before / after|Idle p95 before / after|Placement batch before / after|
|---:|---:|---:|---:|---:|
|64|64|1070 / 1|1792 / 1|22847 / 1739|
|256|192|6349 / 1|9228 / 1|282159 / 3606|
|1024|768|23363 / 1|34486 / 1|5260469 / 15239|

Headless scenes in separate disposable user directories passed building_research 201/201 (includes intentional invalid-save and rename failures), tree_loop 73/73 and readability 71/71. The readability fixture now probes (30,30) outside previously explored terrain and checks both rows of the painted worker sheet.

WorkBuddy should measure whole-frame p95 and worst stalls while placing and demolishing walls in a populated forest, switching slots and crossing chunk seams at minimum and maximum zoom. Check dawn/night tint, hidden trees, open gaps, T-junctions and blueprint boundaries. Attach captures, hardware and seed to PR #104. This baseline predates [regional redraws and the continuous editing benchmark](edits.md).
