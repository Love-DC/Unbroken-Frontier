# Colony view residency and save ordering

Godot 4.7.2, Windows, OpenGL Compatibility on RX 6650 XT. Use the same script on a1491ed and the new revision. Each layout uses the current limit of 4096 wood walls on a 64×64 grid at either 1 or 32 tiles spacing. Camera at origin, 1×. One baseline and one final run. Smaller is better except where memory rises in the dense case.

    godot --path godot --resolution 1280x720 --disable-vsync --script res://scripts/dev/colony_load_bench.gd

|Measurement|Dense before → after|Sparse before → after|
|---|---:|---:|
|Colony serialize, ms|69.31 → 23.61|68.95 → 26.93|
|Colony deserialize, ms|74.74 → 66.97|67.29 → 66.43|
|Bind building and both foliage views, ms|210.54 → 40.79|222.57 → 29.92|
|Bind through first frame_post_draw, ms|234.59 → 63.87|251.41 → 30.27|
|Additional Godot static memory, bytes|4,841,744 → 4,995,996|23,292,596 → 1,889,176|
|Max building children during 32 camera moves|64 → 64|4096 → 6|

Binding is included in first draw. Times exclude disk, JSON, terrain streaming, other gameplay and initial engine startup. Memory is an OS.get_static_memory_usage delta from immediately before binding through the frame after drawing, not total RSS or VRAM. Additional indexing costs about 154 KB in the dense case. The 4096-slot continuous editing benchmark still measured 0.827 ms median and 1.029 ms p95 in a separate run.

The colony maintains insertion order by numeric id and normalizes out-of-order saves once on successful load. The occupancy map uses Vector2i keys internally. Foliage views snapshot its keys. A building retains its region membership and timber connectivity offscreen. Only regions touching the camera plus a one-region margin keep draw nodes. No save format or gameplay cap changes. Simulation records and the view index still scale with total buildings.

The GPU forest_building_test.gd checks reordered ids through 12, occupancy snapshot isolation, remote planning, completion and removal at (-4097,4095), offscreen inactivity, zoom changes, same-instance load and exact pixels on return. Native test_save_roundtrip.gd passed including deliberate version rejection. Building research 201/201, art scene 66/66 and readability 71/71 passed.

WorkBuddy should use populated saves to measure actual disk-to-interactive time, rapid camera jumps when paused and frame stalls during dense construction. Record process RSS after repeated journeys, missing or stale buildings and seam artifacts. Include seed, zoom, resolution, GPU and screenshots. Further work should profile synchronous decode and dense first paint separately.
