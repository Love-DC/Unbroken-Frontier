# Building edits at negative render boundaries

Windows, Godot 4.7.2, Compatibility OpenGL RX 6650 XT, 1280×720, uncapped. Run this revision's building_edit_bench.gd on a7997e9 and on this revision.

    godot --path godot --resolution 1280x720 --disable-vsync --max-fps 0 --script res://scripts/dev/building_edit_bench.gd

The benchmark fills a 32-column grid with completed wood walls except at (-1,7). Alternate insertion/removal of a completed door at that coordinate every frame after a static phase. At 2× zoom the expanding rows extend offscreen. Each phase drops 14 warmup frames then times 120 process_frame intervals, including the mutation and canvas work. This isolates building rendering and edits. It excludes initial load, AI, streaming, terrain, foliage and UI. It does not measure GPU execution time separately or establish gameplay FPS.

|Slots|Idle median before / after (ms)|Editing median before / after (ms)|Editing p95 before / after (ms)|
|---:|---:|---:|---:|
|256|0.191 / 0.177|3.770 / 0.557|5.787 / 0.736|
|1024|0.276 / 0.202|17.430 / 0.780|19.780 / 0.990|
|4096|0.574 / 0.210|75.990 / 0.791|82.613 / 1.158|

Table uses one baseline and the final run. An earlier 4096-slot development run had a 16.137 ms editing p95 and 24.162 ms maximum. Further runs had p95 values of 1.314, 1.124 and 1.338 ms. The cause of the outlier is unknown.

## Implementation and visual checks

Each occupied 8×8 region owns one retained sprite canvas and optionally a station overlay. A building belongs to its origin, including multi-tile sprites. Only completed timber joins propagate to adjacent regions. Live updates come from placement, completion, removal and successful load. A source switch disconnects the old colony and rebuilds the view. Empty regions drop their canvases. All batches are retained while occupied, so memory still scales with the count of occupied regions. Test-only origin and texture arrays now follow batch order.

Run forest_building_test.gd as described in [the fixture](README.md). The three captures matched a7997e9 by SHA-256. The additional GPU checks cover a door at (-1,-1) with four neighbours. Planning redraws one region, completion redraws three, and incremental output matches a full rebuild byte for byte. Removal restores original pixels. A bench at (7,-1) crosses the horizontal batch boundary and its station on the next row remains visible above another wall. Check the result token and absence of script errors.

WorkBuddy should profile first load and p95/worst whole frames in a populated save with sparse distant settlements and heavy blueprint placement. Pan away, switch slots and return. Check retained memory, seams, overlay order, door openings and the known slow-frame risk. Include seed, hardware and screenshots in PR #104.
