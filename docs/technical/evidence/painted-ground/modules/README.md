# Modular walls and sliding doors

[Approved original board](approved.png) · [Closed](door_closed.png) · [Sliding](door_half.png) · [Clear](door_open.png) · [Facilities](timber_gallery.png) · [1×](timber_normal.png) · [Research](built.png)

The approved board guides style and provides stone. Timber uses a single [oak master](oak.png) sampled by the offline oak_atlas.gd generator. [Previous same-camera view](previous.png). Each 512 px sheet has 16 modules in row-major order. Set bits 1, 2, 4 and 8 for west, east, north and south. Sample the middle 96×96 of each 128×128 cell. Wood is live. Stone is an art resource only. No new building types or placement rules. The earlier original workbench and storage artwork uses separate atlases.

Single doors have two sliding leaves. Exactly two neighbouring doors with no other door neighbours share a central opening. Door frames stay fixed. Workers trigger nearby doors by proximity, including when standing beside the passage. A 0.26 simulation second hold precedes closure. This display state never controls navigation or persists in saves.

## Reproduce from the repository root

    godot --headless --path godot --script res://scripts/dev/slice_modules.gd
    godot --headless --editor --path godot --import --quit
    godot --path godot --resolution 1280x720 --script res://scripts/dev/forest_building_test.gd
    godot --path godot --resolution 1280x720 res://scenes/dev/art_scene_test.tscn -- --uf-art-mode=scene --uf-save-slot=art_check

Use a disposable user directory. Set UF_ART_OUTPUT to an existing folder for screenshots. The fixed GPU fixture uses two position probes to test a cross-batch pair and a perpendicular single door, including the open corridor, pause, handoff and exact restoration. It does not simulate colonist AI. Require FOREST_RESULT ok=true without script or shader errors.

Godot 4.7.2, RX 6650 XT, Compatibility. Art scene 58/58, art unit 66/66, building research 201/201 and readability 71/71. The [editing benchmark](../forest/edits.md) at 4096 slots measured 0.801 ms median and 1.140 ms p95 in one run, without AI.

WorkBuddy should walk real workers through single and paired doors at each speed, pause mid-slide, remove one half and switch saves. Check both axes and negative chunk seams at minimum zoom. Record clips and any missing wall, visible seam or door that stays open after workers leave in PR #104.

## Material and joins

The wood generator samples one periodic grain strip. It constructs directional caps, recessed faces, mitres and sliding panels. End posts and jambs share the same construction. Only stone uses board patches and feathered edges. Both materials check 128 neighbour pairs each. Runtime code and tile dimensions are unchanged.

The offline mean RGB probe over x=30..65 and y=10..19 returned (153.11,113.29,76.77) for horizontal timber and (153.20,113.52,77.06) for vertical timber. This compares diffuse caps, not every pixel. Bevels, mitres and shadowed faces intentionally vary. A second bake returned identical SHA-256 values for all three PNG outputs. The 1280×720 GPU fixture passed on Godot 4.7.2. WorkBuddy should check fractional zoom and slow pans over door pairs and negative-coordinate corners in a live save.
